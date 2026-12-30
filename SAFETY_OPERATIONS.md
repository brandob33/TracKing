# Safety Operations

How TracKing handles youth safety behind the scenes: what the app does, and what Brandon (as the operator) does. Written 2026-12-12. Not legal advice: have an attorney review this before the App Store launch.

## What the app enforces

| Protection | Who it covers | Where it's enforced |
| --- | --- | --- |
| No one-on-one chats with a coach. Athletes message a "coaches chat" that every coach can read. | Every athlete on a High school team, and any athlete under 18 (by birth year) on any team | App and Firestore rules |
| At least two coaches on the team before any chat with these athletes opens. Announcements are allowed with one coach (one way, everyone sees them). | Same | App and rules (`coachCount`, kept by the `countAthletes` function) |
| Messages only go out from 5 AM to 9 PM, on the sender's phone clock. Messages sent at night wait (`chats/{chat}/scheduled`) and the server posts them at 5 AM after re-checking the chat's rules. Coaches can send a message marked Urgent at night; it's labeled for everyone and kept on record. | Same | App, plus `sendScheduledMessages`. Rules have no time zone, so a modified app could still post at night. |
| Messages kept on record. Removing a message hides it but keeps the text, who removed it, and when. Deleting a chat archives it. No one can delete these from the app, not even the head coach; deleting the team leaves them for the retention period. Reports are never deleted from the app. | Same | Rules, plus `retainDeletedTeam` and `purgeRetainedTeams` |
| Parent accounts: view only, following up to 4 athletes on one team (siblings). Parents see their athletes' workouts, times, check-in scores (not the note to the coach, via `mirrorCheckInScores`), analytics, announcements, and the coaches chat if it includes parents. They never see group chats and never post. | Any team | App and rules |
| Parent "Turn Off Coach Messages": coaches can't post in that athlete's coaches chat. Announcements still reach the athlete. | Any team | App and rules (`contactPrefs`) |
| Full birthday at sign-up. Days that would make someone under 13 (athletes) or under 18 (coaches, parents) are grayed out. It can't be changed once set. Youth protections end on the athlete's 18th birthday. | Everyone | App and rules (rules work out the age from the birthday in UTC) |
| Report, block, and coach removal of messages. | Everyone | App and rules |
| Head coach can export any chat's transcript, including removed messages. | Head coach | App |

## Reports

Where a report goes depends on who sent the message:

| Report | Who sees it | Where it lives |
| --- | --- | --- |
| A message from an athlete or parent | The team's coaches with chat permission, and TracKing (email) | `teams/{team}/reports` |
| A message from a coach | Only TracKing, so a coach never sees a report about themselves | `safetyReports` (top level) |
| Profile > Contact TracKing Safety (no one message) | Only TracKing | `safetyReports`, `kind: "contact"` |

No one can read `safetyReports` in the app. Open every report on the private report page (below).

**Alerts** (functions `alertOnTeamReport`, `alertOnSafetyReport`, `reportDigest`):

- Every report emails TracKing (`config/operator.email`, default brandonburnsdev@gmail.com) with the reason, team, reporter, the message, and a Review report button that opens the report page.
- **Minor safety** reports (sexual content involving a minor, grooming, someone in danger) are marked URGENT in the subject and also push to the operator's phone (`config/operator.uid`).
- Each morning at 8 AM Pacific, one email lists reports with no action after 24 hours, and reports whose follow-up is due that day. No email if there are none. A coach dismissing a Minor safety report doesn't take it off this list; only closing it on the page does.
- When an athlete ticks "Also tell my parent", their linked parents get a push saying they sent a report, not what it says.

Email goes out through Resend from alerts@trackingreps.com (replies go to brandonburnsdev@gmail.com), and every email is logged in `emailLog`, with `status: failed` if it didn't send. See BEFORE_RELEASE.md 3c for setup.

**The report page** (https://reports.trackingreps.com once it's connected, and always `https://tracking-1c17a.firebaseapp.com/reports/`; code in `hosting/reports` and `functions/reports.js`):

- Only the Google account in `config/operator.email` can use it. The server checks that on every request, asks for a new sign-in after an hour, and the page signs out after 15 minutes idle or when the tab closes. Keep 2-Step Verification on for that Google account: it's the key to this page and to the Firebase console.
- Each report has a case in `safetyCases` with a copy of the report, the messages around it, and a log of every step (including each time it was opened). Coaches can't read it.
- **Follow up**: what you did and a day to check again (up to 3 days for Minor safety, 14 for the rest). Emails about it stop until then.
- **Close**: how it ended, and a written reason. **Mark as Test** only shows on reports you sent from the account in `config/operator.uid`.
- **Report to NCMEC**: first secures the records (legal hold, message hidden, photo or video moved to `preserved/{case}` in Storage, sender's account locked if ticked), then saves the CyberTipline number.
- Nothing is deleted. Closed cases aren't purged automatically yet.

**Bullying, harassment, and other reports that aren't child exploitation:** these don't go to NCMEC. A threat to hurt someone goes to 911. Otherwise hide the message if it needs it, ask the head coach to handle it under the school's or club's policy without saying who reported it, and follow up in 3 days. Close it when it has stopped; if it goes on, lock the account and ask the coach to bring in the school or club. A report about a coach never goes to that team's coaches: contact the athletic director or club director instead.

Check open reports at least once a day during the beta. Anything involving a minor and sexual content, threats, or grooming: handle the same day.

## Pulling records for an incident

Run `tools/incident-export` on your Mac (see its README). It saves the team's or account's chats (removed messages included), reports, roster, sign-in record, and photos and videos into one folder, with a SHA-256 fingerprint; `--hold` turns on a legal hold. Email yourself the fingerprint right after, and keep the folder encrypted.

## Child sexual abuse material (CSAM): required reporting

Under 18 U.S.C. 2258A, an online service that learns of apparent CSAM on its service must report it to NCMEC's CyberTipline.

1. Before the beta, register as an electronic service provider with NCMEC (see "Electronic Service Providers" on missingkids.org) so reports can be filed through the ESP portal.
2. When it happens, use Report to NCMEC on the report page, which does the preserving in step 4. Don't download, copy, forward, or open the file more than needed. Note the team, chat, message ID, sender's account ID, and time.
3. File a CyberTipline report (https://report.cybertip.org) as soon as possible.
4. Preserve the report contents and the related account data for 1 year (the REPORT Act extended this from 90 days). The report page does this: it hides the message, moves the file out of the app's reach, and locks the sender's account.
5. Don't tell the account holder that a report was filed.
6. If a child is in immediate danger, call 911 first.

## TAKE IT DOWN Act removal requests

Platforms that host user images must remove reported non-consensual intimate images (including AI-made ones) within 48 hours of a valid request, and remove known copies. Compliance date: May 19, 2026.

- The request form is at https://trackingreps.com/report/ (also linked from the app's support page). It asks for the requester's name and contact, a description or link that identifies the image, a statement that it was shared without consent, and a signature (typed name). Each request gets a request number.
- Within 48 hours: find the message (team, chat), soft-remove it, delete the file from Storage, and check for copies the same account sent elsewhere. Reply to the requester with the request number and what was done.
- If the image shows a minor, it's also CSAM: follow the NCMEC steps above (and keep a preserved copy as required there, out of public reach).
- Keep a log of each request: number, date received, date handled, what was removed.

## Data retention

- Messages in chats kept on record: kept while the team exists, and for 1 year after the team is deleted (`RETENTION_YEARS` in functions/index.js). `retainedTeams/{team}` shows when each will be purged.
- To pull records after an incident: run `tools/incident-export` (above). By hand: Firebase console > Firestore, `teams/{teamID}/chats` (the team document itself may be gone; the chats are still there), or `retainedTeams` to find a deleted team by name. Set `legalHold: true` on `retainedTeams/{teamID}` (or run the export with `--hold`) to stop the purge while a case is open; a hold set before the team is deleted stays on.
- Only the owner (BurnsDev) can open retained records, through the Firebase console. No coach, athlete or parent can read them in the app.
- School or district deletion requests: if a school or district asks for its students' records to be deleted, delete them within 30 days (delete the team's chats and Storage files, or set `retainUntil` to now so the daily purge takes them). Exceptions: an open report, a `legalHold`, or anything reported to NCMEC. Reply in writing with what was deleted and what was kept and why.
- Removed messages: kept with the chat, visible only in the head coach's export.
- Reports: kept 1 year after they're closed.
- Anything reported to NCMEC: 1 year, as above.
- Deleted accounts: account data goes right away; messages stay in the team's record under the old name.
- California AB 1159 (starting 2027-01-01) and similar laws may ask for a written retention schedule: this section is the start of one. Put the final version in the privacy policy.

## Open items

- Quiet hours rely on the app. A modified app could still post at night; a server check would need each team's time zone.
- Apple's Declared Age Range API (iOS 26): ask the system for the user's age range alongside the birth year. Texas's app store age law requires app stores to share age and parental consent with apps; Utah and Louisiana have similar laws coming.
- Parental consent for athletes under 18 is covered by the terms ("with a parent's or guardian's permission"), not checked in the app.
- District mode (an athletic director who can view every chat): later.
- Kentucky (SB 181): high schools there may only use district-approved, parent-reviewable systems. TracKing's parent access and records help, but a Kentucky school would still need district approval.
