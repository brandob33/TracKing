// The private report page (hosting/reports) and the case records behind it.
//
// Every safety report gets a case in `safetyCases` when it arrives: what was reported, the
// messages around it, and what TracKing (BurnsDev) did about it. Cases are separate from the
// report documents because coaches can read and close `teams/{team}/reports`; they must never see
// the operator's notes, and a coach dismissing a Minor Safety report must not hide it from the
// operator. No security rule opens `safetyCases`, so only this server reads or writes it.
//
//   safetyCases/{caseID}              status "open" | "followUp" | "closed", outcome, followUpAt...
//   safetyCases/{caseID}/log/{entry}  every step, with the time and who took it; never edited
//
// Nothing here deletes a report, a case, or a message. See SAFETY_OPERATIONS.md > Reports.

const logger = require("firebase-functions/logger");
const {HttpsError} = require("firebase-functions/v2/https");
const {getAuth} = require("firebase-admin/auth");
const {getFirestore, FieldValue, Timestamp} = require("firebase-admin/firestore");
const {getStorage} = require("firebase-admin/storage");

const MINOR_SAFETY = "Minor safety";
// Where the page can be opened. The first always works; the last once its DNS record is in.
const PAGE_ORIGINS = ["https://tracking-1c17a.firebaseapp.com", "https://tracking-1c17a.web.app", "https://reports.trackingreps.com"];
const DAY = 24 * 60 * 60 * 1000;
// Sign in again after this long, whatever the browser remembers.
const MAX_SIGN_IN_AGE = 60 * 60 * 1000;
// The longest a report can be put off before it's back in the morning email.
const MAX_FOLLOW_UP_DAYS = {minorSafety: 3, other: 14};
// What a report can be closed as. "ncmec", "test", and "coaches" are set by their own steps.
const CLOSE_OUTCOMES = ["noViolation", "resolved", "referred", "notEnoughInfo"];

// --- Who can use the page --------------------------------------------------------------------

/** Refuses anyone but the operator: signed in with Google, as the exact address in
 * config/operator, verified by Google, within the last hour. */
function requireOperator(request, operatorEmail) {
  const token = request.auth && request.auth.token;
  if (!token) throw new HttpsError("unauthenticated", "Sign in first.");
  const isOperator = token.email_verified === true &&
    token.firebase && token.firebase.sign_in_provider === "google.com" &&
    typeof token.email === "string" && operatorEmail !== "" &&
    token.email.toLowerCase() === operatorEmail.toLowerCase();
  if (!isOperator) {
    logger.warn("report page: refused", {uid: request.auth.uid});
    throw new HttpsError("permission-denied", "This account can't open reports.");
  }
  if (!token.auth_time || Date.now() - token.auth_time * 1000 > MAX_SIGN_IN_AGE) {
    throw new HttpsError("unauthenticated", "Sign in again.");
  }
}

// --- Cases -----------------------------------------------------------------------------------

/** The case for a report's path: safetyReports/{id} or teams/{team}/reports/{id}. */
function caseIDFor(reportPath) {
  const parts = reportPath.split("/");
  return parts[0] === "safetyReports" ? `safety_${parts[1]}` : `team_${parts[1]}_${parts[3]}`;
}

/** A link to a case. Emails use the address in config/operator.reportPage (like
 * "reports.trackingreps.com") if it's one of ours, so they only switch once it's working. */
function caseLink(caseID, reportPage) {
  const chosen = `https://${reportPage}`;
  const origin = PAGE_ORIGINS.includes(chosen) ? chosen : PAGE_ORIGINS[0];
  return `${origin}/reports/?case=${encodeURIComponent(caseID)}`;
}

function caseRef(caseID) {
  return getFirestore().collection("safetyCases").doc(caseID);
}

function messageSnapshot(doc) {
  const data = doc.data();
  return {
    id: doc.id,
    text: String(data.text || "").slice(0, 4000),
    senderID: data.senderID || "",
    senderName: data.senderName || "",
    sentAt: data.sentAt || null,
    media: data.media || null,
    removedByName: data.removedBy ? (data.removedByName || "a coach") : null,
  };
}

/** The reported message with the 10 before it and 5 after, as they are now, so there's context
 * (and a copy, in chats where people can delete their own messages). */
async function messagesAround(report, teamID) {
  if (!teamID || !report.chatID || !report.messageID) return [];
  const messages = getFirestore().collection("teams").doc(teamID)
      .collection("chats").doc(report.chatID).collection("messages");
  const target = await messages.doc(report.messageID).get();
  if (!target.exists || !target.data().sentAt) return target.exists ? [messageSnapshot(target)] : [];
  const [before, after] = await Promise.all([
    messages.orderBy("sentAt").endBefore(target).limitToLast(10).get(),
    messages.orderBy("sentAt").startAfter(target).limit(5).get(),
  ]);
  return [...before.docs, target, ...after.docs].map(messageSnapshot);
}

/** The report as it was sent. Coaches can edit a team's report documents, so the page never relies
 * on them for who is involved; only `status` is read from the live document. */
function reportSnapshot(report) {
  const copy = {notifyParents: report.notifyParents === true};
  for (const field of ["kind", "reason", "note", "messageText", "messageID", "chatID", "senderID", "senderName",
    "reporterID", "reporterName"]) {
    copy[field] = typeof report[field] === "string" ? report[field].slice(0, 20000) : "";
  }
  return copy;
}

/** Makes the case for a report if it doesn't have one yet. Safe to call twice. */
async function ensureCase(reportPath, report) {
  const id = caseIDFor(reportPath);
  const ref = caseRef(id);
  if ((await ref.get()).exists) return id;
  const fromTeam = reportPath.startsWith("teams/");
  const teamID = fromTeam ? reportPath.split("/")[1] : (typeof report.teamID === "string" ? report.teamID : "");
  let context = [];
  try {
    context = await messagesAround(report, teamID);
  } catch (error) {
    logger.error("report case: no messages saved", {id, error: String(error)});
  }
  try {
    await ref.create({
      reportPath,
      teamID,
      source: fromTeam ? "team" : "safety",
      minorSafety: report.reason === MINOR_SAFETY,
      createdAt: report.createdAt || Timestamp.now(),
      status: "open",
      report: reportSnapshot(report),
      context,
    });
  } catch (error) {
    if (error.code !== 6) throw error; // 6: another run made it first.
  }
  return id;
}

/** Cases the morning email should list: open for over 24 hours, or with a follow-up due. Also
 * makes cases for open reports from before there were any, and closes ordinary team reports the
 * coaches handled. A Minor Safety case only closes on the page. */
async function dueCases() {
  const db = getFirestore();
  const [teamReports, safetyReports] = await Promise.all([
    db.collectionGroup("reports").where("status", "==", "open").get(),
    db.collection("safetyReports").where("status", "==", "open").get(),
  ]);
  for (const doc of [...teamReports.docs, ...safetyReports.docs]) await ensureCase(doc.ref.path, doc.data());

  const cases = await db.collection("safetyCases").where("status", "in", ["open", "followUp"]).get();
  const due = [];
  for (const doc of cases.docs) {
    const data = doc.data();
    const live = (await db.doc(data.reportPath).get()).data() || {};
    if (data.source === "team" && !data.minorSafety && live.status === "resolved") {
      await closeCase(doc.ref, data, "coaches", "Closed by the team's coaches in the app.", "server");
      continue;
    }
    const isDue = data.status === "followUp" ?
      data.followUpAt && data.followUpAt.toMillis() <= Date.now() :
      data.createdAt.toMillis() < Date.now() - DAY;
    if (isDue) due.push({id: doc.id, data, report: data.report});
  }
  return due;
}

/** Saves a change to a case and its log entry together, so neither exists without the other. */
async function record(ref, changes, entry, by) {
  const batch = getFirestore().batch();
  if (changes) batch.update(ref, changes);
  batch.create(ref.collection("log").doc(), {...entry, by, at: FieldValue.serverTimestamp()});
  await batch.commit();
}

async function closeCase(ref, data, outcome, note, by) {
  await record(ref, {
    status: "closed", outcome, closedAt: FieldValue.serverTimestamp(), followUpAt: FieldValue.delete(),
  }, {action: "closed", outcome, note}, by);
  // Only TracKing's own reports: a team's reports are the coaches' to close.
  if (data.source === "safety") {
    await getFirestore().doc(data.reportPath).update({
      status: "resolved", action: outcome, resolvedAt: FieldValue.serverTimestamp(),
    });
  }
}

// --- What the page shows ---------------------------------------------------------------------

function isUnder18(user) {
  if (!user || !user.birthYear || !user.birthMonth || !user.birthDay) return true; // As the rules do.
  return Date.now() < Date.UTC(user.birthYear + 18, user.birthMonth - 1, user.birthDay);
}

/** A person in a report, with what's needed to contact them or to fill in an NCMEC report. */
async function person(uid, teamID, fallbackName) {
  if (!uid || uid.includes("/")) return null;
  const db = getFirestore();
  const [member, user, account] = await Promise.all([
    teamID ? db.doc(`teams/${teamID}/members/${uid}`).get() : null,
    db.doc(`users/${uid}`).get(),
    getAuth().getUser(uid).catch(() => null),
  ]);
  const memberData = (member && member.data()) || {};
  const userData = user.data();
  const role = memberData.role || (userData && userData.role) || "";
  return {
    uid,
    name: memberData.name || fallbackName || "",
    role,
    under18: role === "athlete" ? isUnder18(userData) : false,
    email: (account && account.email) || "",
    phone: (account && account.phoneNumber) || "",
    accountCreated: (account && account.metadata.creationTime) || "",
    lastSignIn: (account && account.metadata.lastSignInTime) || "",
    accountExists: account !== null,
    locked: account ? account.disabled : false,
  };
}

function millis(value) {
  return value && typeof value.toMillis === "function" ? value.toMillis() : null;
}

async function teamInfo(teamID) {
  if (!teamID) return {id: "", name: "", headCoachID: ""};
  const db = getFirestore();
  const team = (await db.doc(`teams/${teamID}`).get()).data();
  const kept = team || (await db.doc(`retainedTeams/${teamID}`).get()).data() || {};
  return {id: teamID, name: kept.name || "", headCoachID: kept.headCoachID || kept.createdBy || ""};
}

async function listCases() {
  const db = getFirestore();
  const [active, closed] = await Promise.all([
    db.collection("safetyCases").where("status", "in", ["open", "followUp"]).get(),
    db.collection("safetyCases").orderBy("closedAt", "desc").limit(50).get(),
  ]);
  const rows = await Promise.all([...active.docs, ...closed.docs.filter((d) => d.data().status === "closed")].map(async (doc) => {
    const data = doc.data();
    return {
      id: doc.id, status: data.status, outcome: data.outcome || "", minorSafety: data.minorSafety,
      reason: data.report.reason, createdAt: millis(data.createdAt), followUpAt: millis(data.followUpAt),
      team: (await teamInfo(data.teamID)).name,
    };
  }));
  return {cases: rows.sort((a, b) => b.createdAt - a.createdAt)};
}

async function openCase(ref, data, by, operatorUID) {
  // Reading someone's messages is recorded too.
  await record(ref, null, {action: "viewed"}, by);
  return caseDetails(ref, data, operatorUID);
}

async function caseDetails(ref, data, operatorUID) {
  const report = data.report;
  const live = (await getFirestore().doc(data.reportPath).get()).data() || {};
  const team = await teamInfo(data.teamID);
  const [reporter, sender, headCoach, log] = await Promise.all([
    person(report.reporterID, data.teamID, report.reporterName),
    person(report.senderID, data.teamID, report.senderName),
    person(team.headCoachID, data.teamID, ""),
    ref.collection("log").orderBy("at").get(),
  ]);
  return {
    id: ref.id,
    status: data.status,
    outcome: data.outcome || "",
    minorSafety: data.minorSafety,
    source: data.source,
    createdAt: millis(data.createdAt),
    followUpAt: millis(data.followUpAt),
    maxFollowUpDays: data.minorSafety ? MAX_FOLLOW_UP_DAYS.minorSafety : MAX_FOLLOW_UP_DAYS.other,
    secured: !!data.securedAt,
    hidden: !!data.hiddenAt,
    ncmecNumber: data.ncmecNumber || "",
    isTest: !!operatorUID && report.reporterID === operatorUID,
    coachesClosedIt: data.source === "team" && live.status === "resolved",
    report: {
      kind: report.kind || "message", reason: report.reason, note: report.note, messageText: report.messageText,
      messageID: report.messageID, chatID: report.chatID, notifyParents: report.notifyParents,
    },
    team: {id: team.id, name: team.name},
    reporter, sender, headCoach,
    context: (data.context || []).map((m) => ({
      id: m.id, text: m.text, senderID: m.senderID, senderName: m.senderName, sentAt: millis(m.sentAt),
      removedByName: m.removedByName, media: m.media ? m.media.kind : "",
      mediaPath: m.media && m.id === report.messageID ? m.media.path : "",
    })),
    log: log.docs.map((entry) => {
      const e = entry.data();
      return {action: e.action, note: e.note || "", outcome: e.outcome || "", at: millis(e.at)};
    }),
  };
}

// --- Steps -----------------------------------------------------------------------------------

function text(value, name, {min = 0, max = 4000} = {}) {
  const clean = typeof value === "string" ? value.trim() : "";
  if (clean.length < min) throw new HttpsError("invalid-argument", `${name} is missing or too short.`);
  if (clean.length > max) throw new HttpsError("invalid-argument", `${name} is too long.`);
  return clean;
}

async function followUp(ref, data, input, by) {
  const note = text(input.note, "What happens next", {min: 5});
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(input.date || ""));
  // 15:00 UTC is 7 or 8 AM Pacific, so it's in that morning's email.
  const at = match ? Date.UTC(+match[1], +match[2] - 1, +match[3], 15) : NaN;
  const limit = data.minorSafety ? MAX_FOLLOW_UP_DAYS.minorSafety : MAX_FOLLOW_UP_DAYS.other;
  if (!(at > Date.now()) || at > Date.now() + (limit + 1) * DAY) {
    throw new HttpsError("invalid-argument", `Pick a day in the next ${limit} days.`);
  }
  await record(ref, {status: "followUp", followUpAt: Timestamp.fromMillis(at)}, {action: "followUp", note}, by);
}

/** Hides the reported message in the chat, the way a coach's removal does. */
async function hideMessage(ref, data, report) {
  const db = getFirestore();
  if (!data.teamID || !report.chatID || !report.messageID) return false;
  const chat = db.doc(`teams/${data.teamID}/chats/${report.chatID}`);
  const message = chat.collection("messages").doc(report.messageID);
  const [current, newest] = await Promise.all([
    message.get(), chat.collection("messages").orderBy("sentAt", "desc").limit(1).get(),
  ]);
  if (!current.exists) return false;
  if (!current.data().removedBy) {
    const batch = db.batch();
    batch.update(message, {removedBy: "tracking", removedByName: "TracKing", removedAt: FieldValue.serverTimestamp()});
    if (newest.docs[0] && newest.docs[0].id === report.messageID && (await chat.get()).exists) {
      batch.update(chat, {lastMessageText: FieldValue.delete(), lastSenderName: FieldValue.delete()});
    }
    await batch.commit();
  }
  await ref.update({hiddenAt: FieldValue.serverTimestamp()});
  return true;
}

/** Turns off an account: no new sign-ins, and phones signed in now stop within the hour. */
async function lockAccount(uid, own) {
  if (!uid) throw new HttpsError("failed-precondition", "This report isn't about one account.");
  if (own.includes(uid)) throw new HttpsError("failed-precondition", "That's your own account.");
  await getAuth().updateUser(uid, {disabled: true});
  await getAuth().revokeRefreshTokens(uid);
}

/** Before an NCMEC report: keeps the evidence (a legal hold on the team, and the photo or video
 * moved where no one in the app can open it), hides the message, and can lock the account. */
async function secure(ref, data, report, input, by, own) {
  const db = getFirestore();
  if (data.teamID) await db.doc(`retainedTeams/${data.teamID}`).set({legalHold: true}, {merge: true});

  const bucket = getStorage().bucket();
  const reported = (data.context || []).find((m) => m.id === report.messageID);
  const media = reported && reported.media;
  const kept = [];
  for (const path of media ? [media.path, media.thumbPath] : []) {
    // Only this team's chat files, whatever the message says.
    if (typeof path !== "string" || !path.startsWith(`teams/${data.teamID}/chats/`)) continue;
    const original = bucket.file(path);
    const copy = bucket.file(`preserved/${ref.id}/${path.split("/").pop()}`);
    const [originalExists] = await original.exists();
    if (originalExists) {
      await original.copy(copy);
      const [[before], [after]] = await Promise.all([original.getMetadata(), copy.getMetadata()]);
      if (before.crc32c !== after.crc32c) throw new HttpsError("internal", "The photo or video didn't copy correctly. Try again.");
    }
    const [copyExists] = await copy.exists();
    if (copyExists) kept.push({from: path, to: copy.name});
  }
  await ref.update({securedAt: FieldValue.serverTimestamp(), preservedMedia: kept});
  const hidden = await hideMessage(ref, data, report);
  // The copy is checked and recorded, so the original can go: that's what ends access to it.
  for (const file of kept) await bucket.file(file.from).delete({ignoreNotFound: true});

  const locked = input.lock === true;
  if (locked) await lockAccount(report.senderID, own);
  await record(ref, null, {
    action: "secured",
    note: ["Records on hold", kept.length ? "photo or video moved out of reach" : "", hidden ? "message hidden" : "", locked ? "account locked" : ""]
        .filter(Boolean).join(", "),
  }, by);
}

async function reportedToNCMEC(ref, data, input, by) {
  if (!data.securedAt) throw new HttpsError("failed-precondition", "Secure the records first.");
  const number = text(input.number, "The CyberTipline report number", {min: 4, max: 60});
  const keepUntil = new Date();
  keepUntil.setFullYear(keepUntil.getFullYear() + 1);
  await ref.update({ncmecNumber: number, ncmecReportedAt: FieldValue.serverTimestamp(), keepUntil: Timestamp.fromDate(keepUntil)});
  await closeCase(ref, data, "ncmec", `CyberTipline report ${number}`, by);
}

/** One call from the page. `request.data` is {action, id, ...}. */
async function handle(request, operator) {
  requireOperator(request, operator.email);
  const input = request.data || {};
  const by = request.auth.uid;
  if (input.action === "list") return listCases();

  const id = typeof input.id === "string" ? input.id : "";
  if (!/^(safety|team)_[^/]{1,1400}$/.test(id)) throw new HttpsError("invalid-argument", "Which report?");
  const ref = caseRef(id);
  const data = (await ref.get()).data();
  if (!data) throw new HttpsError("not-found", "There's no report with that link.");
  if (input.action === "open") return openCase(ref, data, by, operator.uid);

  const report = data.report;
  const own = [by, operator.uid]; // Accounts that can't be locked from here.
  if (data.status === "closed" && !["reopen", "note", "unlock"].includes(input.action)) {
    throw new HttpsError("failed-precondition", "This report is closed. Reopen it first.");
  }
  switch (input.action) {
    case "note":
      await record(ref, null, {action: "note", note: text(input.note, "The note", {min: 2})}, by);
      break;
    case "followUp":
      await followUp(ref, data, input, by);
      break;
    case "hide":
      if (!await hideMessage(ref, data, report)) throw new HttpsError("not-found", "That message isn't in the chat anymore.");
      await record(ref, null, {action: "hidden"}, by);
      break;
    case "lock":
      await lockAccount(report.senderID, own);
      await record(ref, null, {action: "locked", note: text(input.note, "The reason", {min: 5})}, by);
      break;
    case "unlock":
      if (!report.senderID) throw new HttpsError("failed-precondition", "This report isn't about one account.");
      await getAuth().updateUser(report.senderID, {disabled: false});
      await record(ref, null, {action: "unlocked"}, by);
      break;
    case "secure":
      await secure(ref, data, report, input, by, own);
      break;
    case "ncmec":
      await reportedToNCMEC(ref, data, input, by);
      break;
    case "close": {
      if (!CLOSE_OUTCOMES.includes(input.outcome)) throw new HttpsError("invalid-argument", "Pick how it ended.");
      await closeCase(ref, data, input.outcome, text(input.note, "The reason", {min: 10}), by);
      break;
    }
    case "test":
      // Only your own reports, so a real one can't be waved off as a test.
      if (!operator.uid || report.reporterID !== operator.uid) {
        throw new HttpsError("failed-precondition", "Only reports you sent yourself can be marked as a test.");
      }
      await closeCase(ref, data, "test", "Test report", by);
      break;
    case "reopen":
      if (data.status !== "closed") break;
      await record(ref, {status: "open", outcome: FieldValue.delete(), closedAt: FieldValue.delete()}, {action: "reopened"}, by);
      if (data.source === "safety") {
        await getFirestore().doc(data.reportPath).update({
          status: "open", action: FieldValue.delete(), resolvedAt: FieldValue.delete(),
        });
      }
      break;
    default:
      throw new HttpsError("invalid-argument", "Unknown step.");
  }
  return caseDetails(ref, (await ref.get()).data(), operator.uid);
}

module.exports = {handle, ensureCase, dueCases, caseLink, PAGE_ORIGINS};
