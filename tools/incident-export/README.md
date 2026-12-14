# Incident export

Pulls everything about a team, or one account, into one folder on your Mac, with a fingerprint that shows later that nothing was changed. Use it when a report turns serious: police, a school, a lawyer, or NCMEC asks for records, or you need to preserve them before anything else happens.

It only reads, except `--hold`, which turns on a legal hold so the daily purge never deletes that team's kept records.

## One-time setup

1. Install Node.js 20 or newer (`node -v` to check).
2. Install the Google Cloud CLI: https://cloud.google.com/sdk/docs/install
3. Sign in with the Google account that owns the Firebase project:

   ```
   gcloud auth application-default login
   ```

   This saves a login on your Mac only. Don't download a service account key unless you have to; if you do, keep it out of the repo (`.gitignore` already skips `service-account*.json`).
4. In this folder: `npm install`

## Run it

```
cd tools/incident-export
node export.mjs --team <teamID> --hold --note "Report from 12/14, case #1"
node export.mjs --user <uid>
node export.mjs --team <teamID> --user <uid>
```

- `--team`: the whole team: team info, roster (members), parent invites and contact settings, every chat (archived too) with every message, including removed ones, read receipts, overnight messages still waiting, the team's reports, the safety reports about the team, and every photo and video under the team's folder in Storage.
- `--user`: one account: their profile, their sign-in record (email, sign-in methods, created, last sign-in, disabled or not), safety reports they filed or that are about them, and the messages they sent and chats they're in on their team.
- `--hold`: sets `legalHold: true` on `retainedTeams/<teamID>`. Kept records are never purged while it's on. Turn it off in the console when the matter is closed.
- `--no-media`: skip photos and videos (faster).
- `--out <folder>`: where to save (default `./incidents`, which git ignores).

Find IDs in the alert email, or in the Firebase console (Firestore > `teams`, or Authentication > Users).

## What you get

```
incident_team-<id>_<time>/
  team/            team.json, members.json, reports.json, safetyReports.json, chats/<chat>/messages.json ...
  account/         user.json, auth.json, safetyReports-*.json        (with --user)
  media/           the photos and videos, plus media/index.json
  MANIFEST.json    every file with its size and SHA-256
  FINGERPRINT.txt  the SHA-256 of MANIFEST.json
```

Times are in UTC (ISO 8601). Push tokens are left out on purpose.

## The fingerprint

Right after an export, email the fingerprint line to yourself (and keep the folder somewhere safe, like an encrypted drive). The dated email shows the export existed in that exact form on that date. To check a copy later:

```
node verify.mjs <export folder>
```

It recomputes every file's SHA-256 and says whether anything changed, was added, or is missing.

## Child sexual abuse material

If the export holds apparent CSAM, it's evidence: don't open, copy, or share the files more than you must. Follow the NCMEC steps in `SAFETY_OPERATIONS.md`, keep the export only as long as the law requires (1 year after a CyberTipline report, unless law enforcement asks for longer), and store it encrypted.
