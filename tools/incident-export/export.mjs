#!/usr/bin/env node
// TracKing incident export. Pulls everything about a team, or one account, from Firestore,
// Firebase Auth, and Storage into one folder, then writes a fingerprint (SHA-256 of every file,
// and one SHA-256 of that list) so you can show later that nothing was changed.
//
// Read-only, except --hold, which stops the daily purge from deleting the team's kept records.
// Runs on your Mac with your own Google login; nothing on the internet can start it.
// See README.md for setup and what to do with the result.
//
//   node export.mjs --team <teamID>             everything on a team (chats, reports, roster, media)
//   node export.mjs --user <uid>                one account, plus what they sent on their team
//   node export.mjs --team <teamID> --user <uid> one account on a given team
//   options: --out <folder>  (default ./incidents)   --hold  (legal hold on the team's records)
//            --no-media      (skip photos and videos)   --note "why"  (saved in the manifest)

import {createHash} from "node:crypto";
import {mkdir, readFile, writeFile} from "node:fs/promises";
import {hostname, userInfo} from "node:os";
import path from "node:path";
import {initializeApp, applicationDefault} from "firebase-admin/app";
import {getAuth} from "firebase-admin/auth";
import {getFirestore, Timestamp, DocumentReference, GeoPoint, FieldValue} from "firebase-admin/firestore";
import {getStorage} from "firebase-admin/storage";

const PROJECT = "tracking-1c17a";
const BUCKET = `${PROJECT}.firebasestorage.app`;
const TOOL_VERSION = "1";

function parseArgs(argv) {
  const args = {out: "incidents", media: true, hold: false, note: ""};
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    const value = () => {
      const next = argv[++i];
      if (next === undefined || next.startsWith("--")) throw new Error(`${arg} needs a value`);
      return next;
    };
    if (arg === "--team") args.team = value();
    else if (arg === "--user") args.user = value();
    else if (arg === "--out") args.out = value();
    else if (arg === "--note") args.note = value();
    else if (arg === "--bucket") args.bucket = value();
    else if (arg === "--hold") args.hold = true;
    else if (arg === "--no-media") args.media = false;
    else if (arg === "--help" || arg === "-h") args.help = true;
    else throw new Error(`Unknown option ${arg}`);
  }
  for (const id of [args.team, args.user]) {
    if (id !== undefined && (!id || id.includes("/") || id.includes(".."))) throw new Error(`Not an ID: ${id}`);
  }
  return args;
}

/** Firestore values as plain JSON: times as ISO strings, references as paths. */
function plain(value) {
  if (value instanceof Timestamp) return value.toDate().toISOString();
  if (value instanceof DocumentReference) return {ref: value.path};
  if (value instanceof GeoPoint) return {lat: value.latitude, lng: value.longitude};
  if (Buffer.isBuffer(value)) return {bytesBase64: value.toString("base64")};
  if (Array.isArray(value)) return value.map(plain);
  if (value && typeof value === "object") {
    return Object.fromEntries(Object.entries(value).map(([k, v]) => [k, plain(v)]));
  }
  return value;
}

function docJSON(snapshot) {
  return {
    path: snapshot.ref.path,
    id: snapshot.id,
    createTime: snapshot.createTime ? snapshot.createTime.toDate().toISOString() : null,
    updateTime: snapshot.updateTime ? snapshot.updateTime.toDate().toISOString() : null,
    data: plain(snapshot.data()),
  };
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (args.help || (!args.team && !args.user)) {
    console.log("Usage: node export.mjs --team <teamID> | --user <uid> [--team <teamID>] [--out folder] [--hold] [--no-media] [--note \"why\"]");
    process.exit(args.help ? 0 : 1);
  }

  initializeApp({credential: applicationDefault(), projectId: PROJECT, storageBucket: args.bucket || BUCKET});
  const db = getFirestore();
  const started = new Date();
  const stamp = started.toISOString().replace(/[:.]/g, "-");
  const label = [args.team && `team-${args.team}`, args.user && `user-${args.user}`].filter(Boolean).join("_");
  const root = path.resolve(args.out, `incident_${label}_${stamp}`);
  const written = [];

  async function save(relPath, contents) {
    const full = path.join(root, relPath);
    await mkdir(path.dirname(full), {recursive: true});
    const bytes = typeof contents === "string" || Buffer.isBuffer(contents) ? contents : JSON.stringify(contents, null, 2) + "\n";
    await writeFile(full, bytes, {flag: "wx"});
    written.push(relPath);
  }

  const log = (...parts) => console.log(...parts);
  log(`Exporting ${label} from ${PROJECT} to ${root}`);

  // --- The account ---------------------------------------------------------------------------
  let userTeam = null;
  if (args.user) {
    const userDoc = await db.doc(`users/${args.user}`).get();
    await save("account/user.json", userDoc.exists ? docJSON(userDoc) : {path: `users/${args.user}`, missing: true});
    userTeam = userDoc.exists ? userDoc.data().teamID || null : null;
    // Push tokens are left out on purpose: they aren't evidence and they're credentials.
    try {
      const record = await getAuth().getUser(args.user);
      await save("account/auth.json", {
        uid: record.uid,
        email: record.email || null,
        emailVerified: record.emailVerified,
        phone: record.phoneNumber || null,
        phoneNumber: record.phoneNumber || null,
        displayName: record.displayName || null,
        disabled: record.disabled,
        providers: record.providerData.map((p) => ({provider: p.providerId, email: p.email || null, uid: p.uid})),
        created: record.metadata.creationTime,
        lastSignIn: record.metadata.lastSignInTime,
        lastRefresh: record.metadata.lastRefreshTime || null,
      });
    } catch (error) {
      await save("account/auth.json", {uid: args.user, error: error.code || String(error)});
    }
    const [reported, reportedBy] = await Promise.all([
      db.collection("safetyReports").where("senderID", "==", args.user).get(),
      db.collection("safetyReports").where("reporterID", "==", args.user).get(),
    ]);
    await save("account/safetyReports-about.json", reported.docs.map(docJSON));
    await save("account/safetyReports-filed.json", reportedBy.docs.map(docJSON));
    log(`  account: ${userDoc.exists ? "found" : "no users doc"}, ${reported.size} safety reports about, ${reportedBy.size} filed`);
  }

  // --- The team ------------------------------------------------------------------------------
  const teamID = args.team || userTeam;
  let mediaPaths = [];
  if (teamID) {
    const teamRef = db.doc(`teams/${teamID}`);
    const [teamDoc, retainedDoc] = await Promise.all([teamRef.get(), db.doc(`retainedTeams/${teamID}`).get()]);
    await save("team/team.json", teamDoc.exists ? docJSON(teamDoc) : {path: teamRef.path, missing: true, note: "deleted team; see retained.json"});
    if (retainedDoc.exists) await save("team/retained.json", docJSON(retainedDoc));

    const onlyUser = args.user && !args.team ? args.user : null;
    for (const name of ["members", "contactPrefs", "coachInvites", "parentInvites", "reports"]) {
      const snap = await teamRef.collection(name).get();
      let docs = snap.docs;
      if (onlyUser && name === "reports") {
        docs = docs.filter((d) => d.data().senderID === onlyUser || d.data().reporterID === onlyUser);
      }
      await save(`team/${name}.json`, docs.map(docJSON));
    }
    const teamSafety = await db.collection("safetyReports").where("teamID", "==", teamID).get();
    await save("team/safetyReports.json", teamSafety.docs
        .filter((d) => !onlyUser || d.data().senderID === onlyUser || d.data().reporterID === onlyUser)
        .map(docJSON));

    // Every chat, archived ones too, with every message (removed ones keep their text).
    const chats = await teamRef.collection("chats").get();
    let messageCount = 0;
    for (const chat of chats.docs) {
      const [messages, scheduled, reads] = await Promise.all([
        chat.ref.collection("messages").get(),
        chat.ref.collection("scheduled").get(),
        chat.ref.collection("reads").get(),
      ]);
      const sentAt = (m) => (m.data().sentAt instanceof Timestamp ? m.data().sentAt.toMillis() : 0);
      let kept = [...messages.docs].sort((a, b) => sentAt(a) - sentAt(b));
      if (onlyUser) kept = kept.filter((m) => m.data().senderID === onlyUser);
      if (onlyUser && kept.length === 0 && !(chat.data().memberIDs || []).includes(onlyUser) &&
          chat.data().coachesAthleteID !== onlyUser && chat.data().directAthleteID !== onlyUser &&
          chat.data().directCoachID !== onlyUser) {
        continue;
      }
      messageCount += kept.length;
      await save(`team/chats/${chat.id}/chat.json`, docJSON(chat));
      await save(`team/chats/${chat.id}/messages.json`, kept.map(docJSON));
      await save(`team/chats/${chat.id}/scheduled.json`, scheduled.docs.map(docJSON));
      await save(`team/chats/${chat.id}/reads.json`, reads.docs.map(docJSON));
      for (const m of kept) {
        const media = m.data().media;
        if (media && typeof media.path === "string") mediaPaths.push(media.path);
        if (media && typeof media.thumbPath === "string") mediaPaths.push(media.thumbPath);
      }
    }
    log(`  team ${teamID}: ${chats.size} chats, ${messageCount} messages exported`);

    // Photos and videos: the files messages point at, and (for a whole team) anything else
    // still under the team's folder, e.g. from messages that were deleted.
    if (args.media) {
      const bucket = getStorage().bucket();
      if (!onlyUser) {
        const [files] = await bucket.getFiles({prefix: `teams/${teamID}/`});
        mediaPaths = [...new Set([...mediaPaths, ...files.map((f) => f.name)])];
      }
      mediaPaths = [...new Set(mediaPaths)].filter((p) => p.startsWith(`teams/${teamID}/`) && !p.includes(".."));
      const mediaIndex = [];
      for (const filePath of mediaPaths) {
        const file = bucket.file(filePath);
        try {
          const [[contents], [metadata]] = await Promise.all([file.download(), file.getMetadata()]);
          await save(`media/${filePath}`, contents);
          mediaIndex.push({path: filePath, contentType: metadata.contentType, created: metadata.timeCreated, bytes: Number(metadata.size)});
        } catch (error) {
          mediaIndex.push({path: filePath, error: error.code || String(error)});
        }
      }
      await save("media/index.json", mediaIndex);
      log(`  media: ${mediaIndex.filter((m) => !m.error).length} of ${mediaIndex.length} files downloaded`);
    }

    if (args.hold) {
      // Stops purgeRetainedTeams from deleting the team's kept records. retainDeletedTeam
      // merges into this document, so a hold set before the team is deleted stays on.
      await db.doc(`retainedTeams/${teamID}`).set(
          {legalHold: true, legalHoldSetAt: FieldValue.serverTimestamp(), legalHoldNote: args.note || ""}, {merge: true});
      log(`  legal hold ON for team ${teamID} (retainedTeams/${teamID}.legalHold = true)`);
    }
  } else if (args.user) {
    log("  this account isn't on a team; only the account was exported");
  }

  // --- Fingerprint ---------------------------------------------------------------------------
  const files = [];
  for (const rel of written.sort()) {
    const contents = await readFile(path.join(root, rel));
    files.push({path: rel, bytes: contents.length, sha256: createHash("sha256").update(contents).digest("hex")});
  }
  const manifest = {
    tool: "TracKing incident export", toolVersion: TOOL_VERSION, project: PROJECT,
    team: teamID || null, user: args.user || null, legalHold: args.hold, note: args.note,
    startedAt: started.toISOString(), finishedAt: new Date().toISOString(),
    exportedBy: `${userInfo().username}@${hostname()}`,
    files,
  };
  const manifestText = JSON.stringify(manifest, null, 2) + "\n";
  await writeFile(path.join(root, "MANIFEST.json"), manifestText, {flag: "wx"});
  const fingerprint = createHash("sha256").update(manifestText).digest("hex");
  await writeFile(path.join(root, "FINGERPRINT.txt"),
      `SHA-256 of MANIFEST.json: ${fingerprint}\nExported ${manifest.finishedAt} by ${manifest.exportedBy}\n` +
      "Check later with: node verify.mjs <this folder>\n", {flag: "wx"});

  log("");
  log(`Done: ${files.length} files in ${root}`);
  log(`Fingerprint: ${fingerprint}`);
  log("Email this fingerprint to yourself now so there's a dated record of it (see README.md).");
}

main().catch((error) => {
  console.error(`Export failed: ${error.message || error}`);
  if (String(error).includes("credential") || String(error).includes("Could not load the default credentials")) {
    console.error("Sign in first: gcloud auth application-default login (see README.md).");
  }
  process.exit(1);
});
