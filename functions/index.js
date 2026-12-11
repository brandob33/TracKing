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
const {onDocumentCreated, onDocumentDeleted} = require("firebase-functions/v2/firestore");
const logger = require("firebase-functions/logger");
const {initializeApp} = require("firebase-admin/app");
const {getFirestore, FieldValue} = require("firebase-admin/firestore");
const {getMessaging} = require("firebase-admin/messaging");
const {getStorage} = require("firebase-admin/storage");

setGlobalOptions({maxInstances: 10});
initializeApp();

/** Whether a team member is in a chat, the same way the app decides. A direct message is just
 * its coach and athlete. */
function isInChat(member, uid, chat) {
  if (chat.kind === "direct") {
    return uid === chat.directCoachID || uid === chat.directAthleteID;
  }
  if (member.role === "coach") return true;
  if (member.status === "pending") return false;
  const groupIDs = chat.groupIDs || [];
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
        title: chat.kind === "direct" ? sender : (chat.name || "Team chat"),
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
