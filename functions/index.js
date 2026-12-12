// Cloud Functions for TracKing.
//
// notifyOnWeekPosted: when a coach puts the first session of a week on the calendar, tell the
// team's athletes once ("Your coach posted the plan for the week of Mar 1"). Later sessions that
// week and edits to existing ones don't notify. Coaches don't get it.
//
// notifyOnChatMessage: when someone posts in a team chat, push it to everyone else in that
// chat. Who's in a chat matches the app (ChatStore / Chat.includes): every coach, plus athletes
// on the team who match the chat's audience (whole team, a group, or picked by name). People who
// blocked the sender don't get it. Tokens live in users/{uid}/private/push, written by the app.
// Modeled on CommunicAI's notifyOnNewMessage.

const {setGlobalOptions} = require("firebase-functions");
const {onDocumentCreated, onDocumentDeleted, onDocumentWritten} = require("firebase-functions/v2/firestore");
const {onCall, onRequest, HttpsError} = require("firebase-functions/v2/https");
const fs = require("fs");
const path = require("path");
const logger = require("firebase-functions/logger");
const {initializeApp} = require("firebase-admin/app");
const {getFirestore, FieldValue, Timestamp} = require("firebase-admin/firestore");
const {getMessaging} = require("firebase-admin/messaging");
const {getStorage} = require("firebase-admin/storage");

setGlobalOptions({maxInstances: 10});
initializeApp();

/** Whether a team member is in a chat, the same way the app decides. A direct message is just
 * its coach and athlete. A coaches chat is one athlete and every coach, plus that athlete's
 * parents when the chat includes them. Parents only see announcements for their athlete's groups
 * and their athlete's coaches chat. */
function isInChat(member, uid, chat) {
  if (chat.isArchived === true) return false;
  if (chat.kind === "direct") {
    return uid === chat.directCoachID || uid === chat.directAthleteID;
  }
  if (chat.kind === "coaches") {
    if (member.role === "coach") return true;
    if (member.role === "parent") {
      return chat.includeParents === true && member.athleteID === chat.coachesAthleteID;
    }
    return uid === chat.coachesAthleteID;
  }
  if (member.role === "coach") return true;
  if (member.status === "pending") return false;
  const groupIDs = chat.groupIDs || [];
  if (member.role === "parent") {
    if (chat.isAnnouncement !== true) return false;
    return chat.isWholeTeam === true ||
      groupIDs.includes(member.eventGroupID) ||
      groupIDs.includes(member.genderGroupID);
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
      const recipients = members.docs
          .filter((doc) => doc.id !== message.senderID && isInChat(doc.data(), doc.id, chat))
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
      const notification = {
        // A direct message is titled with who sent it, like a text.
        title: chat.kind === "direct" ? sender :
          chat.kind === "coaches" ? (chat.name || "Coaches") : (chat.name || "Team chat"),
        body: chat.kind === "direct" ?
          (text.length > 180 ? text.slice(0, 177) + "..." : text) :
          `${sender}: ${text.length > 180 ? text.slice(0, 177) + "..." : text}`,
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
const APP_APPLE_ID = undefined;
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

  const expires = await applyToTeam(db, teamID, tx, !!tx.revocationDate, {environment, purchasedBy: uid});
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
