// Cloud Functions for TracKing.
//
// notifyOnJoinRequest: tells coaches when an athlete asks to join, and the athlete once approved.
//
// notifyOnWeekPosted: when a coach puts the first session of a week on the calendar, tell the
// team's athletes once ("Your coach posted the plan for the week of Mar 1"). Later sessions that
// week and edits to existing ones don't notify. Coaches don't get it.
//
// Youth safety (bottom of the file): mirrorCheckInScores, sendScheduledMessages,
// retainDeletedTeam, purgeRetainedTeams.
//
// notifyOnChatMessage: when someone posts in a team chat, push it to everyone else in that
// chat. Who's in a chat matches the app (ChatStore / Chat.includes): every coach, plus athletes
// on the team who match the chat's audience (whole team, a group, or picked by name). People who
// blocked the sender don't get it. Tokens live in users/{uid}/private/push, written by the app.
// Modeled on CommunicAI's notifyOnNewMessage.

const {setGlobalOptions} = require("firebase-functions");
const {onDocumentCreated, onDocumentDeleted, onDocumentUpdated, onDocumentWritten} = require("firebase-functions/v2/firestore");
const {onCall, onRequest, HttpsError} = require("firebase-functions/v2/https");
const {onSchedule} = require("firebase-functions/v2/scheduler");
const fs = require("fs");
const path = require("path");
const logger = require("firebase-functions/logger");
const {initializeApp} = require("firebase-admin/app");
const {getFirestore, FieldValue, Timestamp} = require("firebase-admin/firestore");
const {getMessaging} = require("firebase-admin/messaging");
const {getStorage} = require("firebase-admin/storage");
const {defineSecret} = require("firebase-functions/params");
const reports = require("./reports");

setGlobalOptions({maxInstances: 10});
initializeApp();

/** Whether a team member is in a chat, the same way the app decides. A direct message is just
 * its coach and athlete. A coaches chat is one athlete and every coach, plus that athlete's
 * parents when the chat includes them. Parents only get announcements for their athletes'
 * groups, and their athletes' coaches chats. `members` maps every member ID to its data, to
 * look up a parent's athletes (siblings too). */
function isInChat(member, uid, chat, members = {}) {
  if (chat.isArchived === true) return false;
  if (chat.kind === "direct") {
    return uid === chat.directCoachID || uid === chat.directAthleteID;
  }
  const parentOf = member.role === "parent" ?
    (member.athleteIDs || (member.athleteID ? [member.athleteID] : [])) : [];
  if (chat.kind === "coaches") {
    if (member.role === "coach") return true;
    if (member.role === "parent") {
      return chat.includeParents === true && parentOf.includes(chat.coachesAthleteID);
    }
    return uid === chat.coachesAthleteID;
  }
  if (member.role === "coach") return true;
  if (member.status === "pending") return false;
  const groupIDs = chat.groupIDs || [];
  if (member.role === "parent") {
    if (chat.isAnnouncement !== true) return false;
    return chat.isWholeTeam === true || parentOf.some((athleteID) => {
      const athlete = members[athleteID];
      return athlete && (groupIDs.includes(athlete.eventGroupID) || groupIDs.includes(athlete.genderGroupID) ||
        (chat.memberIDs || []).includes(athleteID));
    });
  }
  return chat.isWholeTeam === true ||
    (chat.memberIDs || []).includes(uid) ||
    groupIDs.includes(member.eventGroupID) ||
    groupIDs.includes(member.genderGroupID);
}

/** Sends to every phone a person is signed in on, removing tokens that no longer work. */
async function pushToUser(uid, notification, data, threadID) {
  const pushRef = getFirestore().doc(`users/${uid}/private/push`);
  const pushDoc = await pushRef.get();
  const tokens = [...new Set((pushDoc.exists && pushDoc.data().fcmTokens) || [])];
  if (tokens.length === 0) return;

  const response = await getMessaging().sendEachForMulticast({
    tokens,
    notification,
    data,
    apns: {payload: {aps: {"sound": "default", "thread-id": threadID}}},
  });

  const invalid = [];
  response.responses.forEach((result, index) => {
    const code = result.error && result.error.code;
    if (code === "messaging/registration-token-not-registered" ||
        code === "messaging/invalid-registration-token") {
      invalid.push(tokens[index]);
    } else if (!result.success) {
      logger.warn("push failed", {uid, code, error: result.error && result.error.message});
    }
  });
  if (invalid.length > 0) {
    await pushRef.set({fcmTokens: FieldValue.arrayRemove(...invalid)}, {merge: true});
  }
}

exports.notifyOnChatMessage = onDocumentCreated(
    "teams/{teamID}/chats/{chatID}/messages/{messageID}",
    async (event) => {
      const message = event.data && event.data.data();
      if (!message) return;
      const {teamID, chatID} = event.params;
      const db = getFirestore();

      const chatDoc = await db.doc(`teams/${teamID}/chats/${chatID}`).get();
      if (!chatDoc.exists) return;
      const chat = chatDoc.data();

      const members = await db.collection(`teams/${teamID}/members`).get();
      const byID = Object.fromEntries(members.docs.map((doc) => [doc.id, doc.data()]));
      const recipients = members.docs
          .filter((doc) => doc.id !== message.senderID && isInChat(doc.data(), doc.id, chat, byID))
          .map((doc) => doc.id);
      if (recipients.length === 0) return;

      // Skip anyone who blocked the sender.
      const accounts = await db.getAll(...recipients.map((uid) => db.doc(`users/${uid}`)));
      const notBlocking = recipients.filter((uid, index) => {
        const account = accounts[index];
        const blocked = (account.exists && account.data().blockedIDs) || [];
        return !blocked.includes(message.senderID);
      });

      const mediaKind = message.media && message.media.kind;
      const mediaText = mediaKind === "video" ? "🎥 Video" : mediaKind === "image" ? "📷 Photo" : "";
      const text = String(message.text || mediaText || "New message");
      const sender = message.senderName || "Someone";
      const urgent = message.urgent === true ? "Urgent: " : "";
      const notification = {
        // A direct message is titled with who sent it, like a text.
        title: chat.kind === "direct" ? sender :
          chat.kind === "coaches" ? (chat.name || "Coaches") : (chat.name || "Team chat"),
        body: urgent + (chat.kind === "direct" ?
          (text.length > 180 ? text.slice(0, 177) + "..." : text) :
          `${sender}: ${text.length > 180 ? text.slice(0, 177) + "..." : text}`),
      };
      const data = {chatID, teamID};

      logger.info("chat push", {teamID, chatID, recipients: notBlocking.length});
      await Promise.all(notBlocking.map((uid) => pushToUser(uid, notification, data, chatID)));
    },
);

/** The Monday (UTC date) of the week a session is in, as YYYY-MM-DD. Sessions are saved at noon
 * local time, so the UTC date is the same day for teams in the Americas and Europe. */
function mondayOf(date) {
  const day = new Date(Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate()));
  day.setUTCDate(day.getUTCDate() - ((day.getUTCDay() + 6) % 7));
  return day;
}

exports.notifyOnWeekPosted = onDocumentCreated(
    "teams/{teamID}/workouts/{workoutID}",
    async (event) => {
      const workout = event.data && event.data.data();
      if (!workout || !workout.date) return;
      const {teamID} = event.params;
      const db = getFirestore();

      const date = workout.date.toDate ? workout.date.toDate() : new Date(workout.date);
      const monday = mondayOf(date);
      const sunday = new Date(monday);
      sunday.setUTCDate(sunday.getUTCDate() + 7);
      // A week that's already over (e.g. an old plan imported) isn't news.
      if (sunday < new Date()) return;

      // Only the first session of the week notifies. A week plan writes seven at once; the
      // marker is created by whichever arrives first, and the rest find it there.
      const weekKey = monday.toISOString().slice(0, 10);
      const marker = db.doc(`teams/${teamID}/notices/week-${weekKey}`);
      try {
        await marker.create({type: "week", weekOf: weekKey, workoutID: event.params.workoutID, createdAt: FieldValue.serverTimestamp()});
      } catch (error) {
        if (error.code === 6 || String(error.message).includes("ALREADY_EXISTS")) return;
        throw error;
      }

      const [teamDoc, members] = await Promise.all([
        db.doc(`teams/${teamID}`).get(),
        db.collection(`teams/${teamID}/members`).get(),
      ]);
      const athletes = members.docs
          .filter((doc) => doc.data().role === "athlete" && doc.data().status !== "pending")
          .map((doc) => doc.id);
      if (athletes.length === 0) return;

      const weekLabel = monday.toLocaleDateString("en-US", {month: "short", day: "numeric", timeZone: "UTC"});
      const notification = {
        title: (teamDoc.exists && teamDoc.data().name) || "New training week",
        body: `Your coach posted the plan for the week of ${weekLabel}.`,
      };
      logger.info("week push", {teamID, weekKey, athletes: athletes.length});
      await Promise.all(athletes.map((uid) => pushToUser(uid, notification, {type: "week", weekOf: weekKey, teamID}, `week-${teamID}`)));
    },
);

// notifyOnJoinRequest: when an athlete asks to join a team that approves athletes, tell the
// coaches who can approve them (the head coach and coaches with roster permission). When a coach
// approves them, tell the athlete they're in.
exports.notifyOnJoinRequest = onDocumentWritten(
    "teams/{teamID}/members/{uid}",
    async (event) => {
      const before = event.data.before.exists ? event.data.before.data() : null;
      const after = event.data.after.exists ? event.data.after.data() : null;
      if (!after || after.role !== "athlete") return;
      const {teamID, uid} = event.params;
      const db = getFirestore();
      const teamDoc = await db.doc(`teams/${teamID}`).get();
      if (!teamDoc.exists) return;
      const team = teamDoc.data();
      const teamName = team.name || "your team";
      const name = after.name || "An athlete";

      const isNewRequest = after.status === "pending" && (!before || before.status !== "pending");
      const wasApproved = before && before.status === "pending" && after.status !== "pending";

      if (isNewRequest) {
        const headCoach = team.headCoachID || team.createdBy;
        const members = await db.collection(`teams/${teamID}/members`).where("role", "==", "coach").get();
        const coaches = members.docs
            .filter((doc) => doc.id === headCoach || (doc.data().permissions || []).includes("roster"))
            .map((doc) => doc.id);
        logger.info("join request push", {teamID, coaches: coaches.length});
        await Promise.all(coaches.map((coachID) => pushToUser(coachID, {
          title: "Join request",
          body: `${name} wants to join ${teamName}. Approve them on the Team tab.`,
        }, {type: "joinRequest", teamID}, `join-${teamID}`)));
      } else if (wasApproved) {
        await pushToUser(uid, {
          title: teamName,
          body: "Your coach approved you. You're on the team.",
        }, {type: "joinApproved", teamID}, `join-${teamID}`);
      }
    },
);

// cleanUpChatMedia: when a message with a photo or video is deleted (by its sender, a coach,
// or with its whole chat or team), delete its files from Storage too.
exports.cleanUpChatMedia = onDocumentDeleted(
    "teams/{teamID}/chats/{chatID}/messages/{messageID}",
    async (event) => {
      const message = event.data && event.data.data();
      const media = message && message.media;
      if (!media) return;
      const bucket = getStorage().bucket();
      const paths = [media.path, media.thumbPath].filter((path) => typeof path === "string");
      await Promise.all(paths.map((path) => bucket.file(path).delete({ignoreNotFound: true})));
      logger.info("chat media removed", {paths});
    },
);

// --- TracKing Team subscriptions ---
//
// The head coach subscribes in the app (StoreKit 2), and the whole team gets the Team plan:
// unlimited athletes, assistant coaches, and team chat. The app sends Apple's signed transaction
// to verifyTeamSubscription, which checks Apple's signature and writes `planExpiresAt` on the
// team. Only this server writes it; the security rules read it. App Store Server Notifications
// (appStoreNotifications) keep it current on renewals, expirations, and refunds.
// Modeled on CommunicAI's verifySubscription and appStoreNotifications.

const BUNDLE_ID = "BurnsDev.TracKing";
// The app's Apple ID from App Store Connect (App Information > Apple ID). Needed only to verify
// App Store (production) purchases; TestFlight and sandbox purchases work without it.
const APP_APPLE_ID = 6846575714;
const TEAM_PRODUCT_IDS = new Set(["BurnsDev.TracKing.team.monthly", "BurnsDev.TracKing.team.yearly"]);

/** Loaded on first use, so other functions' cold starts don't pay for it. */
function appleLib() {
  return require("@apple/app-store-server-library");
}

let verifiers;
/** Checks Apple's signatures against Apple's root certificates in ./certs. */
function getVerifier(environment) {
  const {SignedDataVerifier, Environment} = appleLib();
  if (!verifiers) {
    const certDir = path.join(__dirname, "certs");
    const roots = fs.readdirSync(certDir)
        .filter((file) => file.endsWith(".cer"))
        .map((file) => fs.readFileSync(path.join(certDir, file)));
    verifiers = {
      sandbox: new SignedDataVerifier(roots, true, Environment.SANDBOX, BUNDLE_ID),
      production: APP_APPLE_ID ?
        new SignedDataVerifier(roots, true, Environment.PRODUCTION, BUNDLE_ID, APP_APPLE_ID) :
        null,
    };
  }
  return environment === Environment.PRODUCTION ? verifiers.production : verifiers.sandbox;
}

/** The environment a signed payload claims, to pick the verifier; the verifier then checks it. */
function peekEnvironment(jws) {
  try {
    const payload = JSON.parse(Buffer.from(jws.split(".")[1], "base64url").toString("utf8"));
    return payload.environment || (payload.data && payload.data.environment);
  } catch (err) {
    return undefined;
  }
}

/** Sets the team's plan from a verified transaction. Never shortens it, except for a refund. */
async function applyToTeam(db, teamID, tx, revoked, extra) {
  const teamRef = db.doc(`teams/${teamID}`);
  const expiresMillis = revoked ? 0 : (tx.expiresDate || 0);
  return db.runTransaction(async (txn) => {
    const team = await txn.get(teamRef);
    if (!team.exists) return 0;
    const current = team.data().planExpiresAt;
    const currentMillis = current && current.toMillis ? current.toMillis() : 0;
    const newMillis = revoked ? 0 : Math.max(currentMillis, expiresMillis);
    txn.update(teamRef, {
      planExpiresAt: Timestamp.fromMillis(newMillis),
      plan: {
        productId: tx.productId,
        originalTransactionId: tx.originalTransactionId,
        updatedAt: FieldValue.serverTimestamp(),
        ...extra,
      },
    });
    return newMillis;
  });
}

// Callable: the head coach's phone sends Apple's signed transaction for the Team plan.
exports.verifyTeamSubscription = onCall({enforceAppCheck: true}, async (request) => {
  if (!request.auth) throw new HttpsError("unauthenticated", "Sign in first.");
  const uid = request.auth.uid;
  const jws = typeof request.data.signedTransaction === "string" ? request.data.signedTransaction : "";
  const teamID = typeof request.data.teamID === "string" ? request.data.teamID : "";
  if (!jws || jws.length > 20000 || !teamID || teamID.includes("/")) {
    throw new HttpsError("invalid-argument", "Missing transaction or team.");
  }

  const db = getFirestore();
  const team = await db.doc(`teams/${teamID}`).get();
  if (!team.exists) throw new HttpsError("not-found", "No such team.");
  const headCoach = team.data().headCoachID || team.data().createdBy;
  if (headCoach !== uid) {
    throw new HttpsError("permission-denied", "Only the head coach can subscribe for the team.");
  }

  const {Environment} = appleLib();
  const environment = peekEnvironment(jws);
  if (environment !== Environment.SANDBOX && environment !== Environment.PRODUCTION) {
    // Purchases in Xcode's StoreKit testing are signed on the Mac, not by Apple.
    throw new HttpsError("failed-precondition", "Only App Store, TestFlight, or sandbox purchases can be verified.");
  }
  const verifier = getVerifier(environment);
  if (!verifier) {
    logger.error("Production purchase received but APP_APPLE_ID is unset");
    throw new HttpsError("failed-precondition", "Purchase verification isn't set up yet.");
  }

  let tx;
  try {
    tx = await verifier.verifyAndDecodeTransaction(jws);
  } catch (err) {
    logger.warn("verifyTeamSubscription: invalid transaction", {uid, err});
    throw new HttpsError("permission-denied", "Couldn't verify the purchase.");
  }
  if (!TEAM_PRODUCT_IDS.has(tx.productId) || !tx.originalTransactionId) {
    throw new HttpsError("invalid-argument", "Unknown product.");
  }

  // One Apple subscription pays for one team.
  const claimRef = db.doc(`subscriptionClaims/${tx.originalTransactionId}`);
  await db.runTransaction(async (txn) => {
    const claim = await txn.get(claimRef);
    const owner = claim.exists ? claim.data().teamID : null;
    if (owner && owner !== teamID) {
      throw new HttpsError("already-exists", "This subscription already pays for another team.");
    }
    txn.set(claimRef, {
      teamID, uid, productId: tx.productId, environment,
      expiresAt: Timestamp.fromMillis(tx.expiresDate || 0),
      updatedAt: FieldValue.serverTimestamp(),
    }, {merge: true});
  });

  // Offer codes (founding teams, free codes for coaches) arrive as the same products; keep which
  // offer was used.
  const offer = tx.offerIdentifier ? {offerType: tx.offerType || null, offerIdentifier: tx.offerIdentifier} : {};
  const expires = await applyToTeam(db, teamID, tx, !!tx.revocationDate, {environment, purchasedBy: uid, ...offer});
  logger.info("team plan verified", {teamID, environment, expires});
  return {active: expires > Date.now(), expiresAt: expires};
});

// App Store Server Notifications V2: renewals, expirations, and refunds, even if the coach never
// opens the app. Set this function's URL in App Store Connect > App Information > App Store
// Server Notifications, for Production and Sandbox.
exports.appStoreNotifications = onRequest(async (req, res) => {
  if (req.method !== "POST") {
    res.status(405).send("Method Not Allowed");
    return;
  }
  const signedPayload = req.body && req.body.signedPayload;
  if (typeof signedPayload !== "string") {
    res.status(400).send("Missing signedPayload");
    return;
  }
  const verifier = getVerifier(peekEnvironment(signedPayload));
  if (!verifier) {
    res.status(400).send("Unsupported environment");
    return;
  }

  let notification;
  let tx;
  try {
    notification = await verifier.verifyAndDecodeNotification(signedPayload);
    const signedTx = notification.data && notification.data.signedTransactionInfo;
    if (!signedTx) {
      res.status(200).send("OK");
      return;
    }
    tx = await verifier.verifyAndDecodeTransaction(signedTx);
  } catch (err) {
    logger.warn("App Store notification failed verification", {err});
    res.status(400).send("Invalid signature");
    return;
  }
  if (!TEAM_PRODUCT_IDS.has(tx.productId) || !tx.originalTransactionId) {
    res.status(200).send("OK");
    return;
  }

  const db = getFirestore();
  const claim = await db.doc(`subscriptionClaims/${tx.originalTransactionId}`).get();
  if (!claim.exists) {
    // Bought, but the app hasn't verified it yet; it will on next launch.
    res.status(200).send("OK");
    return;
  }
  const type = notification.notificationType;
  const revoked = !!tx.revocationDate || type === "REFUND" || type === "REVOKE";
  await applyToTeam(db, claim.data().teamID, tx, revoked, {lastNotification: type});
  logger.info("App Store notification applied", {type, teamID: claim.data().teamID});
  res.status(200).send("OK");
});

// countAthletes: keeps `athleteCount` on the team (athletes on it or waiting for approval), so
// the security rules can hold Free teams to 5 athletes. It also keeps `coachCount`, which the
// rules use to require at least two coaches in every chat that protects a minor.
/** When an athlete claims a name their coach added (teams/{team}/roster/{id}), or a roster coach
 * links it to them, move everything filed under that name to their account: logged times,
 * attendance, and day groups. Their member document gets the name's group (over one they picked
 * themselves) and the roster ID, so they can't claim a second name. What moved is kept in
 * teams/{team}/rosterLinks/{uid}, so unlinkRosterSpot can put it back. Then the name comes off
 * the roster, since the athlete is on it themselves now. */
exports.claimRosterSpot = onDocumentUpdated("teams/{teamID}/roster/{rosterID}", async (event) => {
  const before = event.data.before.data() || {};
  const after = event.data.after.data() || {};
  const uid = after.claimedBy;
  if (!uid || before.claimedBy) return;
  const {teamID, rosterID} = event.params;
  const db = getFirestore();
  const teamRef = db.collection("teams").doc(teamID);

  const member = await teamRef.collection("members").doc(uid).get();
  if (!member.exists || member.data().role !== "athlete" || member.data().rosterID) {
    // Not an athlete on the team, or already linked: undo the claim.
    await event.data.after.ref.update({claimedBy: null, claimedAt: FieldValue.delete()});
    return;
  }

  // Times: one document per athlete per rep, with the athlete's ID at the end of its ID.
  const results = await teamRef.collection("results").where("athleteID", "==", rosterID).get();
  let batch = db.batch();
  let writes = 0;
  const flush = async () => {
    if (writes > 0) await batch.commit();
    batch = db.batch();
    writes = 0;
  };
  const resultIDs = [];
  for (const doc of results.docs) {
    const data = doc.data();
    const newID = `${data.workoutID}_${data.setID}_${data.repNumber}_${uid}`;
    batch.set(teamRef.collection("results").doc(newID), {...data, athleteID: uid});
    batch.delete(doc.ref);
    resultIDs.push(newID);
    writes += 2;
    if (writes >= 400) await flush();
  }
  await flush();

  // Sessions that mark them absent or time them in a day group.
  const workouts = await teamRef.collection("workouts").get();
  const workoutIDs = [];
  for (const doc of workouts.docs) {
    const data = doc.data();
    const absent = data.absentAthleteIDs || [];
    const dayGroups = data.dayGroups || [];
    const inDayGroup = dayGroups.some((group) => (group.athleteIDs || []).includes(rosterID));
    if (!absent.includes(rosterID) && !inDayGroup) continue;
    batch.update(doc.ref, swapAthlete(data, rosterID, uid));
    workoutIDs.push(doc.id);
    writes += 1;
    if (writes >= 400) await flush();
  }

  const memberData = member.data();
  const fields = {rosterID, rosterName: after.name || ""};
  // The coach's group for the name wins over one the athlete picked for themselves.
  if (after.eventGroupID && (!memberData.eventGroupID || memberData.choseOwnGroup === true)) {
    fields.eventGroupID = after.eventGroupID;
  }
  if (!memberData.genderGroupID && after.genderGroupID) fields.genderGroupID = after.genderGroupID;
  batch.update(member.ref, fields);
  batch.set(teamRef.collection("rosterLinks").doc(uid), {
    rosterID,
    name: after.name || "",
    eventGroupID: after.eventGroupID || "",
    genderGroupID: after.genderGroupID || "",
    createdBy: after.createdBy || "",
    linkedAt: FieldValue.serverTimestamp(),
    resultIDs,
    workoutIDs,
  });
  batch.delete(event.data.after.ref);
  writes += 3;
  await flush();
  logger.info("Roster name claimed", {teamID, rosterID, uid, times: results.size});
});

/** A session's attendance and day groups with one athlete ID swapped for another. */
function swapAthlete(workout, fromID, toID) {
  const swap = (ids) => ids.map((id) => (id === fromID ? toID : id));
  return {
    absentAthleteIDs: swap(workout.absentAthleteIDs || []),
    dayGroups: (workout.dayGroups || []).map((group) => ({...group, athleteIDs: swap(group.athleteIDs || [])})),
  };
}

// Callable: a roster coach undoes a link between a name they added and an athlete's account,
// e.g. when an athlete claimed the wrong name. The name goes back on the roster with the times
// and attendance that moved when it was linked; anything logged since stays with the athlete.
exports.unlinkRosterSpot = onCall({enforceAppCheck: true}, async (request) => {
  if (!request.auth) throw new HttpsError("unauthenticated", "Sign in first.");
  const teamID = typeof request.data.teamID === "string" ? request.data.teamID : "";
  const uid = typeof request.data.athleteID === "string" ? request.data.athleteID : "";
  if (!teamID || !uid || teamID.includes("/") || uid.includes("/")) {
    throw new HttpsError("invalid-argument", "Missing team or athlete.");
  }

  const db = getFirestore();
  const teamRef = db.collection("teams").doc(teamID);
  const [team, coach] = await Promise.all([teamRef.get(), teamRef.collection("members").doc(request.auth.uid).get()]);
  if (!team.exists) throw new HttpsError("not-found", "No such team.");
  const isHead = (team.data().headCoachID || team.data().createdBy) === request.auth.uid;
  const coachData = coach.exists ? coach.data() : {};
  const canRoster = coachData.role === "coach" && coachData.status !== "pending" &&
      (isHead || (coachData.permissions || []).includes("roster"));
  if (!canRoster) throw new HttpsError("permission-denied", "Only coaches who manage the roster can unlink a name.");

  const linkRef = teamRef.collection("rosterLinks").doc(uid);
  const [link, member] = await Promise.all([linkRef.get(), teamRef.collection("members").doc(uid).get()]);
  if (!link.exists || !member.exists) throw new HttpsError("not-found", "This athlete isn't linked to a roster name.");
  const {rosterID, name, eventGroupID, genderGroupID, createdBy} = link.data();
  const resultIDs = link.data().resultIDs || [];
  const workoutIDs = link.data().workoutIDs || [];

  let batch = db.batch();
  let writes = 0;
  const flush = async () => {
    if (writes > 0) await batch.commit();
    batch = db.batch();
    writes = 0;
  };

  for (const id of resultIDs) {
    const doc = await teamRef.collection("results").doc(id).get();
    if (!doc.exists || doc.data().athleteID !== uid) continue;
    const data = doc.data();
    const oldID = `${data.workoutID}_${data.setID}_${data.repNumber}_${rosterID}`;
    batch.set(teamRef.collection("results").doc(oldID), {...data, athleteID: rosterID});
    batch.delete(doc.ref);
    writes += 2;
    if (writes >= 400) await flush();
  }
  for (const id of workoutIDs) {
    const doc = await teamRef.collection("workouts").doc(id).get();
    if (!doc.exists) continue;
    batch.update(doc.ref, swapAthlete(doc.data(), uid, rosterID));
    writes += 1;
    if (writes >= 400) await flush();
  }

  batch.set(teamRef.collection("roster").doc(rosterID), {
    name: name || "Athlete",
    eventGroupID: eventGroupID || "",
    genderGroupID: genderGroupID || "",
    createdBy: createdBy || request.auth.uid,
    createdAt: FieldValue.serverTimestamp(),
    claimedBy: null,
  });
  batch.update(member.ref, {rosterID: FieldValue.delete(), rosterName: FieldValue.delete()});
  batch.delete(linkRef);
  writes += 3;
  await flush();
  logger.info("Roster name unlinked", {teamID, rosterID, uid, by: request.auth.uid, times: resultIDs.length});
  return {ok: true};
});

// forgetRosterLink: an athlete who leaves the team, is removed, or deletes their account can't
// be unlinked anymore, so their record of what moved goes too.
exports.forgetRosterLink = onDocumentDeleted("teams/{teamID}/members/{uid}", async (event) => {
  const {teamID, uid} = event.params;
  await getFirestore().doc(`teams/${teamID}/rosterLinks/${uid}`).delete();
});

exports.countAthletes = onDocumentWritten("teams/{teamID}/members/{uid}", async (event) => {
  const before = event.data.before.exists ? event.data.before.data() : null;
  const after = event.data.after.exists ? event.data.after.data() : null;
  const counted = ["athlete", "coach"];
  if (!counted.includes(before && before.role) && !counted.includes(after && after.role)) return;

  const db = getFirestore();
  const teamRef = db.doc(`teams/${event.params.teamID}`);
  const team = await teamRef.get();
  if (!team.exists) return; // The team is being deleted.
  const members = teamRef.collection("members");
  const [athletes, coaches] = await Promise.all([
    members.where("role", "==", "athlete").count().get(),
    members.where("role", "==", "coach").count().get(),
  ]);
  await teamRef.update({
    athleteCount: athletes.data().count,
    coachCount: coaches.data().count,
  });
});

// --- Youth safety ---

// mirrorCheckInScores: parents see their athlete's check-in scores but not the note to the
// coach. Firestore rules can't hide one field, so the scores are copied to `checkInScores`.
exports.mirrorCheckInScores = onDocumentWritten("teams/{teamID}/checkIns/{checkInID}", async (event) => {
  const {teamID, checkInID} = event.params;
  const ref = getFirestore().doc(`teams/${teamID}/checkInScores/${checkInID}`);
  const after = event.data.after.exists ? event.data.after.data() : null;
  if (!after) {
    await ref.delete();
    return;
  }
  await ref.set({
    workoutID: after.workoutID,
    day: after.day,
    athleteID: after.athleteID,
    feel: after.feel,
    soreness: after.soreness,
    note: "",
    updatedAt: after.updatedAt,
  });
});

/** The chat rules the app and security rules apply, checked again when a waiting message goes
 * out. Returns why it can't be sent, or null. */
async function scheduledMessageProblem(db, teamID, chat, senderID) {
  const team = await db.doc(`teams/${teamID}`).get();
  if (!team.exists) return "team deleted";
  const teamData = team.data();
  const premium = teamData.planExpiresAt && teamData.planExpiresAt.toMillis() > Date.now();
  if (!premium) return "team plan ended";
  if (chat.isArchived === true) return "chat archived";
  const sender = await db.doc(`teams/${teamID}/members/${senderID}`).get();
  if (!sender.exists || sender.data().role === "parent" || sender.data().status === "pending") return "sender not on team";
  const isCoach = sender.data().role === "coach";
  if (chat.isAnnouncement === true && !isCoach) return "announcements are coach-only";

  const athleteID = chat.kind === "coaches" ? chat.coachesAthleteID : chat.kind === "direct" ? chat.directAthleteID : "";
  const protectsEveryone = (teamData.level || "highSchool") === "highSchool";
  let athleteIsMinor = false;
  if (athleteID) {
    const athlete = await db.doc(`teams/${teamID}/members/${athleteID}`).get();
    const adultOn = athlete.exists ? athlete.data().adultOn : null;
    athleteIsMinor = !adultOn || new Date().toISOString().slice(0, 10) < adultOn;
  }
  if (chat.kind === "direct" && (protectsEveryone || athleteIsMinor)) return "no one-on-one chats with this athlete";
  if (chat.isAnnouncement !== true && (protectsEveryone || athleteIsMinor) && (teamData.coachCount || 0) < 2) {
    return "needs two coaches";
  }
  if (chat.kind === "coaches" && isCoach) {
    const prefs = await db.doc(`teams/${teamID}/contactPrefs/${athleteID}`).get();
    if (prefs.exists && prefs.data().noCoachMessages === true) return "parent turned off coach messages";
  }
  return null;
}

// sendScheduledMessages: messages sent during quiet hours (9 PM to 5 AM) wait in
// chats/{chat}/scheduled until 5 AM on the sender's phone. Every 5 minutes, this posts the ones
// that are due, after checking the chat's rules again, as if they were sent then.
exports.sendScheduledMessages = onSchedule("every 5 minutes", async () => {
  const db = getFirestore();
  const due = await db.collectionGroup("scheduled")
      .where("sendAt", "<=", Timestamp.now())
      .limit(200)
      .get();
  for (const doc of due.docs) {
    const chatRef = doc.ref.parent.parent;
    const teamID = chatRef.parent.parent.id;
    const waiting = doc.data();
    const chatDoc = await chatRef.get();
    const problem = chatDoc.exists ?
      await scheduledMessageProblem(db, teamID, chatDoc.data(), waiting.senderID) :
      "chat deleted";
    if (problem) {
      logger.info("scheduled message dropped", {teamID, chatID: chatRef.id, problem});
      await doc.ref.delete();
      continue;
    }
    const message = {
      text: waiting.text || "",
      senderID: waiting.senderID,
      senderName: waiting.senderName || "",
      sentAt: FieldValue.serverTimestamp(),
    };
    if (waiting.media) message.media = waiting.media;
    if (waiting.workout) message.workout = waiting.workout;
    const preview = message.text ||
      (waiting.media ? (waiting.media.kind === "video" ? "🎥 Video" : "📷 Photo") :
        waiting.workout ? `About ${waiting.workout.title}` : "");
    const batch = db.batch();
    batch.set(chatRef.collection("messages").doc(), message);
    batch.update(chatRef, {
      lastMessageText: String(preview).slice(0, 200),
      lastSenderName: message.senderName,
      lastSenderID: message.senderID,
      lastMessageAt: FieldValue.serverTimestamp(),
    });
    batch.delete(doc.ref);
    await batch.commit();
  }
  if (due.size > 0) logger.info("scheduled messages sent", {count: due.size});
});

// How long chats, messages, reports, and photos kept on record stay after a team is deleted,
// so they can be pulled in case of an incident. See SAFETY_OPERATIONS.md.
const RETENTION_YEARS = 1;

// retainDeletedTeam: the app deletes a team's plan and times, but chats kept on record and
// reports stay (the security rules refuse deleting them). No one on the team can read them once
// the team is gone. This notes when to purge them.
exports.retainDeletedTeam = onDocumentDeleted("teams/{teamID}", async (event) => {
  const team = event.data && event.data.data();
  const retainUntil = new Date();
  retainUntil.setFullYear(retainUntil.getFullYear() + RETENTION_YEARS);
  await getFirestore().doc(`retainedTeams/${event.params.teamID}`).set({
    name: (team && team.name) || "",
    level: (team && team.level) || "highSchool",
    headCoachID: (team && (team.headCoachID || team.createdBy)) || "",
    deletedAt: FieldValue.serverTimestamp(),
    retainUntil: Timestamp.fromDate(retainUntil),
  }, {merge: true}); // Merge: a legal hold set before the team was deleted stays on.
  logger.info("deleted team's records retained", {teamID: event.params.teamID});
});

// purgeRetainedTeams: once a deleted team's retention period is over, delete what was kept:
// everything left under teams/{team} in Firestore and its chat photos and videos in Storage.
// A team under a legal hold (retainedTeams/{team}.legalHold == true) is skipped.
exports.purgeRetainedTeams = onSchedule("every day 03:00", async () => {
  const db = getFirestore();
  const expired = await db.collection("retainedTeams")
      .where("retainUntil", "<=", Timestamp.now())
      .limit(20)
      .get();
  for (const doc of expired.docs) {
    if (doc.data().legalHold === true) continue;
    const teamID = doc.id;
    const teamRef = db.doc(`teams/${teamID}`);
    if ((await teamRef.get()).exists) {
      // The ID came back into use; nothing to purge.
      await doc.ref.delete();
      continue;
    }
    await db.recursiveDelete(teamRef);
    await getStorage().bucket().deleteFiles({prefix: `teams/${teamID}/`});
    await doc.ref.delete();
    logger.info("retained team purged", {teamID});
  }
});

// ---------------------------------------------------------------------------------------------
// Report alerts for TracKing (BurnsDev). See SAFETY_OPERATIONS.md.
//
// alertOnTeamReport: a report coaches see (teams/{team}/reports). TracKing gets an email for
// every one; Minor Safety reports are marked URGENT and also push to the operator's phone.
// alertOnSafetyReport: a report only TracKing sees (safetyReports): a coach's message, or
// Profile > Contact TracKing Safety. Always emailed; Minor Safety is urgent as above.
// Both tell the reporter's parents (a push, without what the report says) when an athlete asks.
// reportDigest: each morning, one email listing reports that need TracKing that day.
// operatorReports: the private report page (hosting/reports, reports.js).
//
// Email goes out through Resend (resend.com), from alerts@trackingreps.com, with replies going
// to OPERATOR_EMAIL. The API key lives in Secret Manager as RESEND_API_KEY
// (`firebase functions:secrets:set RESEND_API_KEY`), and trackingreps.com must be verified in
// Resend (its DNS records added at GoDaddy). Every email is also logged in `emailLog` (server
// only), so there's a record even if sending fails.
//
// Who the operator is: config/operator {uid, email} in Firestore, set in the console. `uid` is
// the account whose phones get urgent pushes; `email` defaults to OPERATOR_EMAIL; `reportPage` is
// the address emails link to (reports.js, caseLink).

const OPERATOR_EMAIL = "brandonburnsdev@gmail.com";
const MINOR_SAFETY = "Minor safety";
const CONSOLE = "https://console.firebase.google.com/project/tracking-1c17a/firestore/data";
// Who emails come from, and the Resend API key (Secret Manager).
const SENDER = "TracKing Safety <alerts@trackingreps.com>";
const RESEND_API_KEY = defineSecret("RESEND_API_KEY");

/** Sends a plain-text email through Resend and logs it in `emailLog`. Never throws: a failed
 * email is logged, so the push and the rest of the alert still happen. Functions that call it
 * list RESEND_API_KEY in their `secrets`. `key` (e.g. the event ID) stops a retried function
 * from sending the same email twice. */
async function sendEmail({to, subject, text, html, key}) {
  const log = {to, subject, text, from: SENDER, createdAt: FieldValue.serverTimestamp()};
  try {
    const headers = {"Authorization": `Bearer ${RESEND_API_KEY.value()}`, "Content-Type": "application/json"};
    if (key) headers["Idempotency-Key"] = String(key).slice(0, 256);
    const response = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers,
      body: JSON.stringify({from: SENDER, to: [to], reply_to: OPERATOR_EMAIL, subject, text, ...(html ? {html} : {})}),
    });
    const body = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(`Resend ${response.status}: ${body.message || JSON.stringify(body)}`);
    log.status = "sent";
    log.resendID = body.id || "";
  } catch (error) {
    log.status = "failed";
    log.error = String((error && error.message) || error).slice(0, 500);
    logger.error("email failed", {subject, error: log.error});
  }
  await getFirestore().collection("emailLog").add(log);
}

async function operatorConfig() {
  const doc = await getFirestore().doc("config/operator").get();
  const data = (doc.exists && doc.data()) || {};
  return {
    uid: typeof data.uid === "string" ? data.uid : "",
    email: data.email || OPERATOR_EMAIL,
    reportPage: typeof data.reportPage === "string" ? data.reportPage.trim() : "",
  };
}

/** An email's HTML: its text, with a button to the report page. What people wrote is escaped. */
function emailHTML(text, button, link) {
  const escape = (value) => String(value).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
  return `<div style="font:15px/1.5 -apple-system,Segoe UI,Arial,sans-serif;color:#16233b;max-width:600px">` +
    `<p><a href="${escape(link)}" style="display:inline-block;background:#0b3d91;color:#fff;text-decoration:none;` +
    `font-weight:600;padding:12px 22px;border-radius:8px">${escape(button)}</a></p>` +
    `<div style="white-space:pre-wrap;overflow-wrap:anywhere">${escape(text)}</div></div>`;
}

/** A console link to a document, from its path. */
function consoleLink(docPath) {
  return `${CONSOLE}/~2F${docPath.split("/").map(encodeURIComponent).join("~2F")}`;
}

async function teamName(teamID) {
  if (!teamID) return "";
  const db = getFirestore();
  const team = await db.doc(`teams/${teamID}`).get();
  if (team.exists) return team.data().name || "";
  const retained = await db.doc(`retainedTeams/${teamID}`).get();
  return retained.exists ? `${retained.data().name || ""} (deleted team)` : "";
}

/** Emails TracKing about a new report, and pushes the urgent ones. */
async function alertOperator(report, docPath, teamID, onlyTracKing, eventID) {
  const urgent = report.reason === MINOR_SAFETY;
  const operator = await operatorConfig();
  const name = await teamName(teamID);
  // The case is what the report page opens. If making it fails, the email still goes out; the
  // morning email tries again.
  let link = "";
  try {
    link = reports.caseLink(await reports.ensureCase(docPath, report), operator.reportPage);
  } catch (error) {
    logger.error("report case not made", {docPath, error: String(error)});
  }
  const what = report.kind === "contact" ? "Safety contact" : "Report";
  const subject = `${urgent ? "URGENT: " : ""}TracKing ${what.toLowerCase()}: ${report.reason || "no reason"}` +
    (name ? ` (${name})` : "");
  const lines = [
    urgent ? "URGENT: Minor Safety. Handle today. If it's apparent child sexual abuse material, sex trafficking, " +
      "or enticement of a minor, follow the NCMEC steps in SAFETY_OPERATIONS.md (file a CyberTipline report, " +
      "preserve, don't tell the account holder). If a child is in immediate danger, call 911." : "",
    `${what}${onlyTracKing ? " (only TracKing can see this; the team's coaches can't)" : " (the team's chat coaches can see this too)"}`,
    "",
    `Reason: ${report.reason || ""}`,
    `Team: ${name || "(none)"} ${teamID ? `[${teamID}]` : ""}`,
    `From: ${report.reporterName || "(no name)"} [${report.reporterID || ""}]${report.reporterRole ? `, ${report.reporterRole}` : ""}`,
  ];
  if (report.kind !== "contact") {
    lines.push(
        `About a message from: ${report.senderName || "(no name)"} [${report.senderID || ""}]`,
        `Chat: ${report.chatID || ""}  Message: ${report.messageID || ""}`,
        `Message text: ${report.messageText || "(photo or video, no text)"}`,
    );
  }
  lines.push(
      `Note: ${report.note || "(none)"}`,
      `Asked to tell their parent: ${report.notifyParents === true ? "yes" : "no"}`,
      "",
      `Open in the Firebase console: ${consoleLink(docPath)}`,
      "To pull everything for an incident, run tools/incident-export on your Mac (see its README).",
  );
  const text = lines.filter((line, i) => line !== "" || i > 0).join("\n");
  await sendEmail({
    to: operator.email,
    subject,
    text: link ? `Review this report: ${link}\n\n${text}` : text,
    html: link ? emailHTML(text, "Review report", link) : undefined,
    key: eventID,
  });
  if (urgent && operator.uid) {
    await pushToUser(operator.uid,
        {title: "URGENT: Minor Safety report", body: `${name || "TracKing"}: check your email now.`},
        {type: "safety"}, "tracking-safety");
  }
}

/** Tells an athlete's parents that they sent a report, without what it says. */
async function notifyReporterParents(report, teamID) {
  if (report.notifyParents !== true || !teamID || !report.reporterID) return;
  const members = getFirestore().collection(`teams/${teamID}/members`);
  const reporter = await members.doc(report.reporterID).get();
  if (!reporter.exists || reporter.data().role !== "athlete") return;
  const [byList, bySingle] = await Promise.all([
    members.where("athleteIDs", "array-contains", report.reporterID).get(),
    members.where("athleteID", "==", report.reporterID).get(),
  ]);
  const parentIDs = new Set();
  for (const doc of [...byList.docs, ...bySingle.docs]) {
    if (doc.data().role === "parent" && doc.data().status !== "removed") parentIDs.add(doc.id);
  }
  const athleteName = reporter.data().name || "Your athlete";
  await Promise.all([...parentIDs].map((uid) => pushToUser(uid,
      {title: "Safety report sent", body: `${athleteName} sent a safety report to TracKing and asked us to let you know.`},
      {type: "safety"}, "tracking-safety")));
}

exports.alertOnTeamReport = onDocumentCreated({document: "teams/{teamID}/reports/{reportID}", secrets: [RESEND_API_KEY]}, async (event) => {
  const report = event.data && event.data.data();
  if (!report) return;
  const {teamID} = event.params;
  await Promise.all([
    alertOperator(report, event.data.ref.path, teamID, false, event.id),
    notifyReporterParents(report, teamID),
  ]);
});

exports.alertOnSafetyReport = onDocumentCreated({document: "safetyReports/{reportID}", secrets: [RESEND_API_KEY]}, async (event) => {
  const report = event.data && event.data.data();
  if (!report) return;
  const teamID = typeof report.teamID === "string" ? report.teamID : "";
  await Promise.all([
    alertOperator(report, event.data.ref.path, teamID, true, event.id),
    notifyReporterParents(report, teamID),
  ]);
});

// reportDigest: every morning (Pacific), one email listing reports that need TracKing: open for
// more than 24 hours, or with a follow-up due that day. Close them on the report page.
exports.reportDigest = onSchedule({schedule: "every day 08:00", timeZone: "America/Los_Angeles", secrets: [RESEND_API_KEY]}, async () => {
  const due = await reports.dueCases();
  if (due.length === 0) return;
  const operator = await operatorConfig();
  const count = `${due.length} report${due.length === 1 ? "" : "s"}`;
  const lines = [`${count} to look at today:`, ""];
  for (const {id, data, report} of due) {
    const days = Math.floor((Date.now() - data.createdAt.toMillis()) / 86400000);
    lines.push(`- ${data.minorSafety ? "URGENT " : ""}${report.reason || "no reason"}, ` +
      `${data.status === "followUp" ? "follow-up due" : "no action yet"}, ` +
      `${days} day${days === 1 ? "" : "s"} old: ${reports.caseLink(id, operator.reportPage)}`);
  }
  await sendEmail({
    to: operator.email,
    subject: `TracKing: ${count} to look at today`,
    text: lines.join("\n"),
    key: `digest-${new Date().toISOString().slice(0, 10)}`,
  });
});

// operatorReports: everything the private report page does (hosting/reports). reports.js refuses
// anyone but the operator before it reads anything.
exports.operatorReports = onCall({cors: reports.PAGE_ORIGINS, maxInstances: 2}, async (request) =>
  reports.handle(request, await operatorConfig()));
