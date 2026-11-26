# Launch checklist (must-fix items)

What the `claude/launch-must-fixes` branch does, and what's left that only you can do.

## In this branch

1. **Team sync** (`TracKing/Sync/TeamSync.swift`). Workouts, weeks, event groups, the series library, and logged times now sync through Firestore under `teams/{teamID}`, using the collections the rules already allowed. The coach's phone sends the plan; every phone sends the times it logs (athletes only their own); every phone listens and updates SwiftData. The roster now comes from the team's members, and the coach's group assignments reach each athlete's phone.
   - On a coach's first sync, the plan already on their phone is uploaded to the team.
   - On an athlete's first sync, their phone switches to the team's plan.
   - Workouts, units, and sets got a `syncID`. Rows from before the update are given unique IDs at launch.
   - Known limit: built for one coach phone per team. If two phones edit the same session, the last save wins.
2. **No sample team on real installs.** New installs start with only the default event groups. Debug builds can still load the sample team with the launch argument `-SampleData YES`. Because coaches can no longer start from the sample plan, the Workout tab now has **Add Session** on empty days.
3. **Delete Account** on the Team tab (coaches) and the Profile tab (athletes). Apple and Google users confirm their sign-in first, and Sign in with Apple's token is revoked. A coach who made the team deletes the whole team. An athlete deletes their own self-logged times and membership; coach-logged times stay with the team without a name. `firestore.rules` now allows deleting your own user document, and the team's creator deleting the team.
4. **Volume buttons:** already off by default in the code, so no change.
5. **Rules tests** in `firestore-tests/` (17 tests, all passing against the Firestore emulator). Run with `cd firestore-tests && npm install && npm test` (needs Java).
6. **Privacy manifest** at `TracKing/PrivacyInfo.xcprivacy`, and a draft privacy policy at `docs/PRIVACY_POLICY.md`.

## What needs you

- [ ] **Build in Xcode.** This branch was written without Xcode, so it hasn't been compiled. Fix anything the compiler flags (send me the errors if you like).
- [ ] **Test on two phones:** coach and athlete accounts on the same team. Check that a session the coach adds shows up for the athlete, that times the coach logs appear in the athlete's History, that times the athlete logs appear in the coach's Results, and that it all catches up after airplane mode.
- [ ] **Test Delete Account** with a throwaway Apple account and a throwaway Google account, as both an athlete and a coach.
- [ ] **Deploy the rules** once you're happy: `firebase deploy --only firestore:rules`. The app's account deletion needs the new rules.
- [ ] **Firebase key GitHub flagged.** In the Google Cloud console for the TracKing Firebase project, open APIs & Services > Credentials, edit the iOS key, restrict it to iOS apps with bundle ID `BurnsDev.TracKing`, and limit it to the APIs Firebase uses (Identity Toolkit, Token Service, Cloud Firestore, Firebase Installations). Consider turning on App Check. Then close the alert on GitHub as "used in tests" or "false positive" with a note that Firebase iOS keys are meant to ship in the app. Rotating it isn't needed unless you see misuse.
- [ ] **Firebase SDK patch.** Firebase's Nov 3 notice about the compromised certificate authority asks Apple apps using Firestore to update to a patched SDK. TracKing pins firebase-ios-sdk 13.2.0; check that's at or above the patched version (File > Packages > Update to Latest Package Versions if not). CommunicAI needs the same update and a new build.
- [ ] **Privacy policy:** fill in the draft, host it (your site works), and add the URL and App Privacy answers (name, email, user ID, fitness data; all linked to the account, used for app functionality, no tracking) in App Store Connect.
