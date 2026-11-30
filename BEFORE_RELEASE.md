# Before Release

Things to finish before TracKing goes to TestFlight or the App Store.

## Privacy: PDF import sends documents to Google

Import from PDF sends the coach's PDF (page images and text) to Google's Gemini through Firebase AI Logic. Coach plans often include names, phone numbers, emails, and athletes' names, so this counts as sharing personal data with a third-party AI.

- [ ] **Ask before sending.** App Review Guideline 5.1.2(i) requires telling people when personal data goes to a third-party AI and getting their permission first. Show a one-time sheet before the first import ("Your PDF is sent to Google's Gemini to read it...") with Allow / Not Now, and remember the answer. If they say no, read on the iPhone only.
- [ ] **Privacy policy.** Say that imported documents are sent to Google (Gemini via Firebase) to be read, what's in them, and that they aren't kept by TracKing.
- [ ] **App Store privacy details ("nutrition label").** Under data collected, include what an imported PDF can contain (name, email, phone, other user content), marked as used for App Functionality.
- [ ] **Switch Gemini to a paid backend.** The app uses the Gemini Developer API (`.googleAI()` in `PlanImporter.respondWithGemini`) because it works on Firebase's free plan. On the free tier, Google's terms allow using prompts and responses to improve its products. Before launch, move to the Blaze plan and either the paid Developer API tier or the Vertex AI / Agent Platform backend (`.agentPlatform()`), which doesn't use the data for training. Confirm in Google's current terms: https://ai.google.dev/gemini-api/terms
- [ ] **App Check for release builds.** Debug builds use App Check's debug provider (a token registered in the Firebase console). Release builds use App Attest (`MyApp.init`), which needs: the App Attest capability in Xcode (Signing & Capabilities, environment `production`), and App Attest registered for the iOS app in Firebase console > App Check > Apps (needs the Apple Team ID). Without it, Gemini import fails in TestFlight/App Store builds. Then set a budget alert in Google Cloud.

## Account, data, and rules

- [ ] **Deploy the Firestore rules for chat.** Last deployed 2026-11-26, before chat was added; chat won't load on real phones until they're deployed. Redeploy after any change to `firestore.rules`: `firebase deploy --only firestore:rules`.
- [x] **Rules tests** pass (26/26). Rerun after rule changes: `cd firestore-tests && PATH=/opt/homebrew/opt/openjdk/bin:$PATH npm test`.
- [ ] **Test team sync on two phones** (demo mode off): a session the coach adds shows up for the athlete; times the coach logs show in the athlete's History; times the athlete logs show in the coach's Results; it all catches up after airplane mode. Known limit: one coach phone per team; if two phones edit the same session, the last save wins.
- [ ] **Test Delete Account** with throwaway Apple, Google, and email accounts, as both a coach and an athlete.
- [ ] **Privacy policy:** fill in `docs/PRIVACY_POLICY.md`, host it, and add the URL in App Store Connect. App Privacy answers should match `TracKing/PrivacyInfo.xcprivacy`: name, email, user ID, fitness (workout times), other user content (imported PDFs); all linked to the account, used for app functionality, no tracking.
- [ ] **Age:** if athletes under 13 will use TracKing (e.g. middle school), COPPA requires parental consent. Otherwise, set the App Store age rating and say 13+ in the policy.

## Chat

- [ ] **Push notifications for new messages.** Not built yet; chat only shows unread dots and a tab badge while the app is open. Needs the Push Notifications capability, an APNs key uploaded to Firebase (Project settings > Cloud Messaging), Firebase Cloud Messaging in the app to save each phone's token, and a Cloud Function (Blaze plan) that sends a notification to everyone in the chat when a message is added. Skip the sender, and don't notify people who have the chat open.
- [ ] **Reporting and blocking (App Review 1.2).** Apps with user-to-user chat need a way to report offensive messages, block someone, and act on reports quickly, plus terms that say abuse isn't allowed. Coaches can already delete any message; add Report on a message (sends it to the coach and to you) and a support contact.
- [ ] **Test chat on two phones:** a chat the coach makes for a group shows up only for athletes in it; moving an athlete to another group adds or removes them; athletes can't post in announcement chats; Seen by updates when the other phone opens the chat.
- [ ] **Privacy:** add chat messages (other user content) to the privacy policy and App Privacy answers. When an athlete deletes their account, their old messages stay in chats under their name; say so in the policy, or delete them on account deletion.

## Demo data

- [x] Demo data only loads in debug builds run with `-DemoData YES` (on in the shared TracKing scheme). TestFlight and App Store builds never load it, and team sync is paused while it's on.
- [ ] Before testing sync on real phones, untick `-DemoData YES` in Edit Scheme > Run > Arguments and delete the app once, so the sample plan is gone.

## Other

- [ ] Volume-button timing is off by default (App Review 2.5.9 risk). Keep it that way unless it's been checked again.
