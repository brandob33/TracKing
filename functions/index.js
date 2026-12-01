// Cloud Functions for TracKing.
//
// notifyOnChatMessage: when someone posts in a team chat, push it to everyone else in that
// chat. Who's in a chat matches the app (ChatStore / Chat.includes): every coach, plus athletes
// on the team who match the chat's audience (whole team, a group, or picked by name). People who
// blocked the sender don't get it. Tokens live in users/{uid}/private/push, written by the app.
// Modeled on CommunicAI's notifyOnNewMessage.

const {setGlobalOptions} = require("firebase-functions");
const {onDocumentCreated} = require("firebase-functions/v2/firestore");
const logger = require("firebase-functions/logger");
const {initializeApp} = require("firebase-admin/app");
const {getFirestore, FieldValue} = require("firebase-admin/firestore");
const {getMessaging} = require("firebase-admin/messaging");

setGlobalOptions({maxInstances: 10});
initializeApp();

/** Whether a team member is in a chat, the same way the app decides. */
function isInChat(member, uid, chat) {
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

      const text = String(message.text || "New message");
      const sender = message.senderName || "Someone";
      const notification = {
        title: chat.name || "Team chat",
        body: `${sender}: ${text.length > 180 ? text.slice(0, 177) + "..." : text}`,
      };
      const data = {chatID, teamID};

      logger.info("chat push", {teamID, chatID, recipients: notBlocking.length});
      await Promise.all(notBlocking.map((uid) => pushToUser(uid, notification, data, chatID)));
    },
);
