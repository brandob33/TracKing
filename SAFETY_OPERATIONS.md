# Safety Operations

How TracKing handles youth safety behind the scenes: what the app does, and what Brandon (as the operator) does. Written 2026-12-12. Not legal advice: have an attorney review this before the App Store launch.

## What the app enforces

| Protection | Who it covers | Where it's enforced |
| --- | --- | --- |
| No one-on-one chats with a coach. Athletes message a "coaches chat" that every coach can read. | Every athlete on a High school team, and any athlete under 18 (by birth year) on any team | App and Firestore rules |
| At least two coaches on the team before any chat with these athletes opens. Announcements are allowed with one coach (one way, everyone sees them). | Same | App and rules (`coachCount`, kept by the `countAthletes` function) |
| Messages only from 5 AM to 9 PM, on the phone's clock. | Same | App only. Rules have no time zone, so a modified app could post at night. See "Open items". |
| Messages kept on record. Removing a message hides it but keeps the text, who removed it, and when. Deleting a chat archives it. | Same | App and rules. Only the head coach can hard-delete, which happens when the whole team is deleted. |
| Parent accounts: view only, linked to one athlete. Parents see their athlete's workouts, times, check-ins, analytics, announcements, and the coaches chat if it includes parents. They never see group chats and never post. | Any team | App and rules |
| Parent "Turn Off Coach Messages": coaches can't post in that athlete's coaches chat. Announcements still reach the athlete. | Any team | App and rules (`contactPrefs`) |
| Birth year at sign-up. Under 13 can't make an account. Coach and parent accounts must be 18+. Birth year can't be changed once set. | Everyone | App, and rules for the "can't change" part |
| Report, block, and coach removal of messages. | Everyone | App and rules |
| Head coach can export any chat's transcript, including removed messages. | Head coach | App |

## Reports

Reports land in `teams/{team}/reports` with `status: "open"`. Coaches with chat permission see their own team's reports in the app. To see every open report across all teams, in Firebase console > Firestore > Query: collection group `reports`, where `status == open`. (Add a collection-group index if the console asks.)

Check open reports at least once a day during the beta. Anything involving a minor and sexual content, threats, or grooming: handle the same day.

## Child sexual abuse material (CSAM): required reporting

Under 18 U.S.C. 2258A, an online service that learns of apparent CSAM on its service must report it to NCMEC's CyberTipline.

1. Before the beta, register as an electronic service provider with NCMEC (see "Electronic Service Providers" on missingkids.org) so reports can be filed through the ESP portal.
2. When it happens: don't download, copy, forward, or open the file more than needed. Note the team, chat, message ID, sender's account ID, and time.
3. File a CyberTipline report (https://report.cybertip.org) as soon as possible.
4. Preserve the report contents and the related account data for 1 year (the REPORT Act extended this from 90 days). Keep the Storage file and message in place but remove access: hide the message (soft remove) and lock the sender's account (disable it in Firebase Authentication).
5. Don't tell the account holder that a report was filed.
6. If a child is in immediate danger, call 911 first.

## TAKE IT DOWN Act removal requests

Platforms that host user images must remove reported non-consensual intimate images (including AI-made ones) within 48 hours of a valid request, and remove known copies. Compliance date: May 19, 2026.

- The request form is at https://trackingreps.com/report/ (also linked from the app's support page). It asks for the requester's name and contact, a description or link that identifies the image, a statement that it was shared without consent, and a signature (typed name). Each request gets a request number.
- Within 48 hours: find the message (team, chat), soft-remove it, delete the file from Storage, and check for copies the same account sent elsewhere. Reply to the requester with the request number and what was done.
- If the image shows a minor, it's also CSAM: follow the NCMEC steps above (and keep a preserved copy as required there, out of public reach).
- Keep a log of each request: number, date received, date handled, what was removed.

## Data retention

- Messages in chats kept on record: kept while the team exists. Deleted when the head coach deletes the team, or 2 years after the team's last activity (to build: a scheduled cleanup function).
- Removed messages: kept with the chat, visible only in the head coach's export.
- Reports: kept 1 year after they're closed.
- Anything reported to NCMEC: 1 year, as above.
- Deleted accounts: account data goes right away; messages stay in the team's record under the old name.
- California AB 1159 (starting 2027-01-01) and similar laws may ask for a written retention schedule: this section is the start of one. Put the final version in the privacy policy.

## Open items

- Quiet hours are only enforced in the app. A server check would need each team's time zone (a `timeZone` field on the team, then a rule or function check).
- Apple's Declared Age Range API (iOS 26): ask the system for the user's age range alongside the birth year. Texas's app store age law requires app stores to share age and parental consent with apps; Utah and Louisiana have similar laws coming.
- Parental consent for athletes under 18 is covered by the terms ("with a parent's or guardian's permission"), not checked in the app.
- District mode (an athletic director who can view every chat): later.
- Kentucky (SB 181): high schools there may only use district-approved, parent-reviewable systems. TracKing's parent access and records help, but a Kentucky school would still need district approval.
