# Before Release

Things to finish before TracKing goes to TestFlight or the App Store.

## Where things stand (updated 2026-12-12)

Built: coach-only times, Analytics with check-in flags, athlete view, team chat (group chats, announcements, direct messages, photos and videos, read receipts, reporting, blocking, coach moderation), push notifications, head and assistant coaches with permissions, coach invites, join approval and code expiry, AI PDF import with a consent sheet, Library folders with Schedule Again, Focus mode with swiping and a GO delay, legal pages at trackingreps.com, and the Team plan (StoreKit subscriptions, checked by the server). Youth safety and parent accounts (built 2026-12-12; compiles, deployed 2026-12-13): team level, birth year (13+), coaches chats instead of one-on-one chats for minors, two coaches per chat, quiet hours 5 AM to 9 PM, messages kept on record, workout-linked messages, parent accounts (view only) with a no-contact switch, and chat search, filters, and pins. 71/71 rules tests pass.

**Next, in order** (details in the sections below):

1. ~~AI consent sheet~~, ~~terms and support email in the app~~, ~~legal pages live at trackingreps.com~~: done.
2. ~~Deploy the Team plan~~ deployed 2026-12-12. It turned on the Free limits for every team, including the test team (chat, analytics, PDF import, and coach invites need the Team plan; Free teams take 5 athletes).
3. **App Store Connect, for the Team plan** (set up 2026-12-12):
   - ~~App record~~: "TracKing for Track & Field" (Apple ID 6846575714, bundle ID `BurnsDev.TracKing`, SKU TRACKING001). "TracKing" alone was taken. Listing text is filled in (subtitle, description, keywords, URLs, review notes); copy lives in project files `app-store/LISTING.md`.
   - ~~Subscriptions~~: group "TracKing Team" with `BurnsDev.TracKing.team.monthly` ($11.99, 1 month) and `BurnsDev.TracKing.team.yearly` ($99.99, 1 year), all 175 countries, display names, descriptions, review notes, and a free 1-month introductory offer on both. Still needed: a **review screenshot** for each plan (the Plans screen).
   - ~~App Store Server Notifications~~: Production and Sandbox URLs set to `https://us-central1-tracking-1c17a.cloudfunctions.net/appStoreNotifications`.
   - ~~`APP_APPLE_ID`~~ set in `functions/index.js`. Redeploy functions: `firebase deploy --only functions`.
   - ~~Agreements, Tax, and Banking~~: Paid Apps agreement, bank, and W-9 are active.
   - **Offer codes** (on the yearly plan, new subscribers, auto-renew, all countries; created, no codes generated yet):
     - "Founding 10": Pay Up Front, 1 year at $79.99. Generate 10 one-time-use codes (offer page > Create One-Time Use Codes) when you're ready to send them. After the first year they renew at the yearly price they're locked into. To keep $79.99 for life instead, it has to be its own product or a renewing custom-code offer; decide before sending codes.
     - "Coach gift": Free, 1 year. Generate one-time-use codes for the coaches you pick. They renew at the normal price after the year unless they cancel, so tell them.
     - Intro offer stacks: code redeemers who haven't had the free month also get it.
     - Offer codes only work in App Store builds and TestFlight (sandbox); they can't be tested in Xcode's StoreKit file.
   - Later, after one year: raise prices to $19.99/month and $179.99/year with "Keep current price for existing subscribers" (Subscription Prices > Planned Price Changes).
   - **Still yours to fill in:** Content Rights, Age Ratings questionnaire (rate 13+), App Privacy answers and privacy URL, App Review contact (name, phone, email) and a demo coach login, screenshots, and the first build. The first subscriptions go to review with version 1.0.
3b. ~~Deploy the youth safety build~~ deployed 2026-12-13 (`firestore:rules,firestore:indexes,storage,functions`), including `sendScheduledMessages` and `purgeRetainedTeams` on Cloud Scheduler. `coachCount` was backfilled on the one existing team (UCI: 1 coach), so its group chats stay closed for posting until a second coach joins or its level is set to one that allows it.
3c. **Report alerts and safety reports** (built 2026-12-13; compiles after the iOS 26 import fix; rules, index, and functions deployed 2026-12-13; see `SAFETY_OPERATIONS.md` > Reports):
   - ~~Deploy~~ done (new: `safetyReports` rules, a collection-group index on `reports.status`, and `alertOnTeamReport`, `alertOnSafetyReport`, `reportDigest`).
   - **Email through Resend** (replaces the Trigger Email extension; nothing to install in Firebase):
     1. Sign up at resend.com (free: 3,000 emails a month, 100 a day).
     2. Domains > Add Domain > `trackingreps.com`. Add the DNS records it shows (a DKIM TXT record, plus an MX and an SPF TXT record on the `send` subdomain) in GoDaddy > DNS. They don't touch the site's records or the root domain's email. Wait for Verified.
     3. API Keys > Create API Key (Sending access, trackingreps.com only). Then: `firebase functions:secrets:set RESEND_API_KEY` and paste it.
     4. `firebase deploy --only functions`.
     Alerts come from `alerts@trackingreps.com`; replying goes to brandonburnsdev@gmail.com. Every email (sent or failed) is logged in Firestore `emailLog`.
   - In Firestore, create `config/operator` with `uid` (your TracKing account's ID, from Authentication > Users) and `email` (`brandonburnsdev@gmail.com`). Urgent pushes go to that account's phones.
   - Test: report an athlete's message as Minor safety, report a coach's message, and send Contact TracKing Safety from an athlete with "Also tell my parent" on. Expect three emails from alerts@trackingreps.com (two URGENT), a push on your phone, and a push on the parent's phone.
   - Incident export: set up `tools/incident-export` on your Mac once (its README) and try it on the test team.
   - **Report page** (built 2026-12-29, not deployed or tested yet):
     1. Firebase console > Project settings > General > Your apps > Add app > Web. Name it "Report page". Skip the code it shows.
     2. `firebase deploy --only functions,hosting`
     3. Check that `config/operator.email` is the Google account you'll sign in with, and that it has 2-Step Verification on.
     4. Open https://tracking-1c17a.firebaseapp.com/reports/ and sign in.
   - **Its own address, reports.trackingreps.com** (optional; the address above keeps working):
     1. Firebase console > Hosting > Add custom domain > `reports.trackingreps.com`. Leave the redirect option off.
     2. GoDaddy > trackingreps.com > DNS > Add New Record: copy the type and value Firebase shows, with `reports` as the name. Don't change the other records. Back in Firebase, press Verify and wait for Connected.
     3. Firebase console > Authentication > Settings > Authorized domains > Add domain > `reports.trackingreps.com`.
     4. Open it and sign in. Once that works, add a string field `reportPage` = `reports.trackingreps.com` to `config/operator` in Firestore, so emails link there.
3d. **Passwords, email verification, and phone sign-in** (built 2026-12-24). In Firebase console > Authentication, before a build with this goes out:
   - **Turn on Phone:** Sign-in method > Add new provider > Phone > Enable. Until then Continue with Phone shows an error.
   - **Allow US texts only:** Settings > SMS region policy > Allow > United States. New projects allow no regions, and limiting it to the US stops text-message fraud from abroad. US texts cost $0.01 each after the first 10 a day.
   - **APNs key:** Project settings > Cloud Messaging should already have it, since chat notifications use it. Phone sign-in uses it for a silent check.
   - **Password policy:** Settings > Password policy: minimum 8, uppercase, numeric, and non-alphanumeric, set to Require. Leave "Force upgrade on sign-in" **off**, or accounts with older passwords (including the App Review login) can't sign in. Without the policy, only the app checks new passwords; the Forgot password web page still takes 6 characters.
   - **App Privacy** in App Store Connect: add Phone Number (linked to the person, App Functionality, not tracking).
4. **App Check:** App Attest looks registered in Firebase console > App Check; confirm the iOS app shows App Attest there before TestFlight.
5. **Age:** rate the app 13+ in App Store Connect (the terms and sign-in say 13+, with a parent's or guardian's permission under 18). Adopt Apple's Declared Age Range API (iOS 26) alongside the birth year; Texas's app store age law is in effect. See `SAFETY_OPERATIONS.md`.
5b. **Safety operations:** read `SAFETY_OPERATIONS.md` and set up the report inbox, the removal request form, and the NCMEC registration before beta. Have an attorney review the youth safety design before the App Store launch.
6. **TestFlight round on real phones:** everything in `TESTING.md`, including the Team plan (TestFlight purchases are free).
7. **App Store listing:** privacy URL `https://trackingreps.com/privacy/`, support URL `https://trackingreps.com/support/`, App Privacy answers (see Account, data, and rules), and screenshots.

**Cleanup:**

- [ ] Delete the App Check debug tokens (see Chat below).
- [ ] Delete the stray local `empty-base` git branch (`git branch -D empty-base`). It's an empty orphan branch made by accident; `main` has everything.

**Later or optional** (not needed for the first release):

- AI uploads through a Cloud Function, like CommunicAI (see Import), so the Team plan limit on AI import is enforced on the server too. Today the app checks the plan before importing, but the Gemini call itself comes from the phone.
- Excel (.xlsx) import (see Import).
- **Tappable invite links** (planned next): now possible with trackingreps.com. Links like `https://trackingreps.com/join/ABC234` (athletes) and `https://trackingreps.com/invite/XYZ789` (coaches) open the app and fill in the code, or show the App Store page if it isn't installed. Needs an `apple-app-site-association` file on the site, the Associated Domains capability (`applinks:trackingreps.com`), and the app handling the link. Athlete links follow the team code (they stop when the code expires or is replaced); coach links stay single-use and expire in 7 days.
- Safer editing when two coaches change the same session at once (see Coaches and joining).
- Group-limited coaches, e.g. a hurdles coach who only sees hurdlers (see Coaches and joining).
- The offline (on-device) import using the reading guide and questions (see Import).

## Privacy: PDF import sends documents to Google

Import from PDF sends the coach's PDF (page images and text) to Google's Gemini through Firebase AI Logic. Coach plans often include names, phone numbers, emails, and athletes' names, so this counts as sharing personal data with a third-party AI.

- [x] **Ask before sending.** `AIConsentSheet` asks before the first import (Allow / Not Now, saved per phone); the import screen has a Read with Google's Gemini toggle after that. Not Now reads on the iPhone.
- [x] **Privacy policy.** trackingreps.com/privacy/ says imported documents go to Google (Gemini via Firebase) to be read, what's in them, and that TracKing doesn't keep them.
- [ ] **App Store privacy details ("nutrition label").** Under data collected, include what an imported PDF can contain (name, email, phone, other user content), marked as used for App Functionality.
- [x] **Gemini on a paid backend.** Import uses Firebase AI Logic's Vertex AI backend (`.agentPlatform()` in `PlanImporter.respondWithGemini`), billed pay-as-you-go through Google Cloud on the Blaze plan, like CommunicAI. Vertex AI doesn't use prompts or documents to train Google's models. Needs Vertex AI turned on in Firebase console > AI Logic. Set a budget alert in Google Cloud Billing.
- [ ] **App Check for release builds.** Debug builds use App Check's debug provider (a token registered in the Firebase console). Release builds use App Attest (`MyApp.init`), which needs: the App Attest capability (added 2026-12-07 in `TracKing.entitlements`, environment `production`), and App Attest registered for the iOS app in Firebase console > App Check > Apps (needs the Apple Team ID). Without it, Gemini import fails in TestFlight/App Store builds. Then set a budget alert in Google Cloud.

## Account, data, and rules

- [x] **Firestore rules deployed** (2026-11-29 with chat; 2026-12-07 with check-ins). Redeploy after any change to `firestore.rules`: `firebase deploy --only firestore:rules`.
- [x] **Rules tests** pass (48/48). Rerun after rule changes: `cd firestore-tests && PATH=/opt/homebrew/opt/openjdk/bin:$PATH npm test`.
- [ ] **Test team sync on two phones** (demo mode off): a session the coach adds shows up for the athlete; times the coach logs show in the athlete's History; times the athlete logs show in the coach's Results; it all catches up after airplane mode. Known limit: one coach phone per team; if two phones edit the same session, the last save wins.
- [ ] **Test Delete Account** with throwaway Apple, Google, and email accounts, as both a coach and an athlete.
- [x] **Privacy policy:** live at trackingreps.com/privacy/ (edit it in the TracKing-site repo). App Privacy answers should match `TracKing/PrivacyInfo.xcprivacy`: name, email, user ID, fitness (workout times), health (check-in feel and soreness), photos or videos (sent in chat), purchases (the Team plan), other user content (imported PDFs, chat messages); all linked to the account, used for app functionality, no tracking.
- [ ] **Age:** if athletes under 13 will use TracKing (e.g. middle school), COPPA requires parental consent. Otherwise, set the App Store age rating and say 13+ in the policy.

## Import

- [ ] **AI for premium uploads: move reading to a Cloud Function, like CommunicAI's `softenMessage`.** Today the app calls Gemini directly, so anyone with the app can use AI imports. Instead: a callable function (`enforceAppCheck: true`) that checks the coach's premium status (App Store subscription, verified on the server like CommunicAI's `verifySubscription` and `appStoreNotifications`), enforces monthly limits from a Firestore config doc (like `config/aiLimits`), then calls Gemini on Vertex AI with the PDF pages, the reading guide, and the instructions, which stay on the server. The app keeps the review and questions steps. Non-premium coaches keep the on-device reader. See `~/Documents/CommunicAI/functions/index.js`.

- [x] **Rules for the reading guide deployed** (2026-11-30).
- [ ] **Try real sheets:** a warm-up booklet first, then two or three weekly plans in different formats. Check that warm-ups link to the booklet, notes land in the right section, and odd items come back as questions. Tune the instructions in `PlanImporter.geminiInstructions` from what goes wrong.
- [ ] **Later: Excel (.xlsx) import.** Read the cells directly and send them through the same reading guide, questions, and review steps as PDFs.
- [ ] **The on-device fallback** (no internet) doesn't use the reading guide or ask questions yet; it fits only a short prompt.

## Coaches and joining

- [x] **Rules for coach roles and approvals deployed** (2026-11-29). Rules tests pass (40/40).
- [ ] **Join links.** Today coaches share codes as text. A tappable link (e.g. `https://<domain>/join/ABC234`) needs a website domain, an `apple-app-site-association` file, and the Associated Domains capability (Firebase Dynamic Links shut down in 2025). When added: athlete links follow the team code (they stop working when the code expires or is replaced); coach links stay single-use and expire in 7 days like coach invites. Consider single-use or limited-use athlete links too (e.g. 30 uses).
- [ ] **Privacy and safety review of joining.** Anyone with the team code can join while "Let Athletes Join Automatically" is on, and see the plan, teammates' names, and team chats. Recommend approval on for teams with minors, and say so in onboarding. Check: codes shared in public places, removed athletes (they lose access right away), what a pending athlete can see (only their own request and the team name), and that coach invites can't be reused or used by athlete accounts.
- [ ] **Two coaches editing at once.** Sync saves a whole session at a time, so if two coaches change the same session at the same moment, the last save wins. Fine for timing different groups; before teams rely on several plan coaches, sync session changes at a finer level (per unit or set) or warn when someone else is editing.
- [ ] **Test with two coach phones:** invite an assistant with only Time & Log; they see only Workout (timing), Results, Chat, and Profile; turn on Edit the Plan and their Library appears without reopening the app; remove them and they lose the team.
- [x] **Removed members' phones are cleared.** Leaving or being removed from a team, or signing out of a team account, stops sync and clears the plan, Library, roster, routines, times, timing board, and chat read state from the phone (LocalTeamData). Signing back in or rejoining brings it back from Firestore.
- [ ] **Later: group-limited coaches**, e.g. a hurdles coach who only sees and times hurdlers.

## Chat

- [x] **Push notifications for chat (code).** FirebaseMessaging + Push Notifications capability in the app; the `notifyOnChatMessage` Cloud Function (functions/index.js, deployed 2026-11-30) pushes each message to everyone in the chat except the sender and anyone who blocked them. Image cleanup policy set (1 day).
- [x] **"New week" notification for athletes.** The `notifyOnWeekPosted` Cloud Function (deployed 2026-12-02) tells a team's approved athletes once per week, when the first session of a week that isn't over yet goes on the calendar. Edits and later sessions that week don't notify. Markers live in `teams/{team}/notices`.
- [ ] **Delete App Check debug tokens** when testing is done (Firebase console > App Check > Apps > Manage debug tokens): `2002FF5A-…` and `D3005F59-…`, plus any made since.
- [x] **APNs key for push** uploaded (2026-11-30).
- [ ] **Release builds:** the app's push entitlement is `development`; Xcode switches it to production when archiving for the App Store. Check that TestFlight builds get notifications.
- [x] **Reporting and blocking in the app (App Review 1.2).** Long-press a message to Report (reason + note) or Block. Blocked people's messages are hidden everywhere for the blocker. Chat coaches see open reports (Chat tab > ⋯ > Reports) and can delete the message or dismiss. Rules tests 43/43.
- [ ] **Rest of App Review 1.2:** terms (done, linked at sign-in) and a support email in the app (done, Profile > Legal & Support). Still to do: the support URL on the App Store page, and a way for you to see reports too (e.g. a Firestore console query on `reports` where status == open, or a Cloud Function that emails you) so you can act within 24 hours if a team's coaches don't.
- [ ] **Test chat on two phones:** a chat the coach makes for a group shows up only for athletes in it; moving an athlete to another group adds or removes them; athletes can't post in announcement chats; Seen by updates when the other phone opens the chat.
- [x] **Privacy:** the policy covers chat messages, and says a deleted account's old messages stay in chats under their name (they can delete their own first).

## Analytics (later)

- [ ] **Later: splits within a rep.** Let the coach (or athlete) tap splits during a rep, e.g. 100m marks in a 300m, so Analytics can show where the time went. Not needed for the first analytics release.
- [ ] **Later: meet PRs in Analytics.** TracKing is practice-centered, so meet results stay out of the first analytics release. Talk through how (and whether) meet PRs should show before adding them.

## Demo data

- [x] Demo data only loads in debug builds run with `-DemoData YES` (on in the shared TracKing scheme). It includes four past weeks of practice times and check-ins for the sample roster, so Analytics and Results have something to show. TestFlight and App Store builds never load it, and team sync is paused while it's on.
- [x] Before testing sync on real phones, untick `-DemoData YES` in Edit Scheme > Run > Arguments and delete the app once, so the sample plan is gone.

## Weather (WeatherKit)

- [ ] In the Apple Developer portal, Identifiers > the TracKing App ID: tick **WeatherKit** under both Capabilities and App Services, then save. It can take about 30 minutes to start working. Xcode then picks up the `com.apple.developer.weatherkit` entitlement already in `TracKing.entitlements`.
- [ ] 500,000 weather calls a month are free with the developer membership. TracKing fetches at most every 15 minutes per open phone, so a few hundred teams stay far below it.
- [ ] App Store Connect App Privacy: location is used to fetch the weather and isn't collected (it never reaches our servers). Reps store only temperature and wind. Add a line to the privacy policy that the app uses approximate location for the forecast and doesn't save it.
- [ ] Apple requires the Weather mark and a link to its data sources wherever WeatherKit data shows. They're in the weather sheet (tap the chip); keep them if the design changes.

## Other

- [ ] Volume-button timing is off by default (App Review 2.5.9 risk). Keep it that way unless it's been checked again.
