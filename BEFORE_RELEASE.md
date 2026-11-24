# Before Release

Things to finish before TracKing goes to TestFlight or the App Store.

## Privacy: PDF import sends documents to Google

Import from PDF sends the coach's PDF (page images and text) to Google's Gemini through Firebase AI Logic. Coach plans often include names, phone numbers, emails, and athletes' names, so this counts as sharing personal data with a third-party AI.

- [ ] **Ask before sending.** App Review Guideline 5.1.2(i) requires telling people when personal data goes to a third-party AI and getting their permission first. Show a one-time sheet before the first import ("Your PDF is sent to Google's Gemini to read it...") with Allow / Not Now, and remember the answer. If they say no, read on the iPhone only.
- [ ] **Privacy policy.** Say that imported documents are sent to Google (Gemini via Firebase) to be read, what's in them, and that they aren't kept by TracKing.
- [ ] **App Store privacy details ("nutrition label").** Under data collected, include what an imported PDF can contain (name, email, phone, other user content), marked as used for App Functionality.
- [ ] **Switch Gemini to a paid backend.** The app uses the Gemini Developer API (`.googleAI()` in `PlanImporter.respondWithGemini`) because it works on Firebase's free plan. On the free tier, Google's terms allow using prompts and responses to improve its products. Before launch, move to the Blaze plan and either the paid Developer API tier or the Vertex AI / Agent Platform backend (`.agentPlatform()`), which doesn't use the data for training. Confirm in Google's current terms: https://ai.google.dev/gemini-api/terms
- [ ] **App Check for release builds.** Debug builds use App Check's debug provider (a token registered in the Firebase console). Release builds use App Attest (`MyApp.init`), which needs: the App Attest capability in Xcode (Signing & Capabilities, environment `production`), and App Attest registered for the iOS app in Firebase console > App Check > Apps (needs the Apple Team ID). Without it, Gemini import fails in TestFlight/App Store builds. Then set a budget alert in Google Cloud.

## Demo data

- [ ] Remove the test roster, the sample week of workouts, and the series library from `SampleData.seedIfNeeded`. Real rosters come from athletes joining with the team code.

## Other

- [ ] Volume-button timing is off by default (App Review 2.5.9 risk). Keep it that way unless it's been checked again.
