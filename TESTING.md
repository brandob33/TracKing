# TracKing: Phone Testing Before Release

Run this on real iPhones with a **TestFlight build** (a release build: App Attest, production push, no demo data). Check each box as it passes; write down anything that fails with the phone, account, and steps.

## Setup

- [ ] `-DemoData YES` is unticked in the scheme, and the TestFlight build was archived after that.
- [ ] App Attest is registered in Firebase console > App Check (otherwise AI import fails in TestFlight).
- [ ] Three phones (or two plus the simulator for a third account):
  - **Phone A: head coach.** A fresh account (Apple sign-in).
  - **Phone B: athlete.** A fresh account (Google sign-in).
  - **Phone C: assistant coach or a second athlete.** A fresh account (email sign-in).
- [ ] A real weekly plan PDF and a warm-up booklet PDF are on Phone A (Files or AirDrop).
- [ ] Notifications allowed on every phone (or note where you said no, to test that path).

## 1. Sign in and accounts

- [ ] Sign in with Apple, Google, and email each work from a fresh install.
- [ ] The sign-in screen's Terms of Use and Privacy Policy links open trackingreps.com.
- [ ] Email: wrong password shows a clear error; Forgot password sends an email.
- [ ] Choosing Coach or Athlete on first sign-in lands on the right tabs.
- [ ] Sign out and back in: the team, plan, and times come back.
- [ ] Profile > Legal & Support: Terms, Privacy, Help & Support open; Report a Problem opens Mail to brandonburnsdev@gmail.com.

## 2. Teams and joining

- [ ] **A** creates a team; the join code shows and can be shared.
- [ ] **B** joins with the code while "Let Athletes Join Automatically" is on: B is on the team right away.
- [ ] Turn approval on (auto-join off). **C** joins as an athlete: C sees only the pending screen. A sees C under pending, approves, and C's tabs appear without restarting.
- [ ] Decline a pending athlete: they're told and can't see anything.
- [ ] Code expiry: set it to expire, regenerate it, and check the old code no longer works.
- [ ] **Coach invite:** A invites C as an assistant with only Time & Log. C sees only Workout (timing), Results, Chat, and Profile.
- [ ] A turns on Edit the Plan for C: C's Library appears without reopening the app.
- [ ] A removes C: C loses the team right away, and C's phone clears the plan, roster, times, and chats.
- [ ] Make Head Coach: hand head coach to another coach and back.

## 3. Plan and Library (coach)

- [ ] Week strip and the full month calendar show the right sessions on the right days.
- [ ] Create a workout: units, sets, reps, distance, rest, surface, intensity, notes, group-only sets.
- [ ] Goals: a single goal, a range (e.g. 17–18), a custom window, and a PR Day set. Times color correctly against each (section 5).
- [ ] Combine groups for a day, and split an athlete off into their own group.
- [ ] Event groups: rename, reorder, assign athletes; the athlete's phone updates.
- [ ] Library: save a workout and a week, put them in folders, Schedule Again (including "52 weeks later"), Schedule Folder.
- [ ] Delete a Library plan: its scheduled sessions disappear from the calendar, except sessions that already have times.
- [ ] Edit a session on **A**: **B** sees the change.

## 4. AI import (coach, TestFlight build)

- [ ] First import shows the "Read PDFs with Google's Gemini?" sheet. **Not Now** reads on the iPhone; the toggle then shows off.
- [ ] Turn the toggle on and import the warm-up booklet: routines come back with drills; review and save.
- [ ] Import the weekly plan: warm-ups link to the booklet's routines, notes land in the right section, odd items come back as questions.
- [ ] Reading guide: add a rule, re-import, and see it followed.
- [ ] Airplane mode during import: a clear error, nothing half-saved.

## 5. Timing (coach, the main event)

Do this outdoors or with people running, if you can.

- [ ] Track Board with 3+ groups at once: GO, Finish taps, Tie, Undo, End Rep on each.
- [ ] Rest starts on its own when a rep ends; the countdown is right; "Send them early" works.
- [ ] Rest beeps: at 10 seconds left and at zero, with the phone on silent and not on silent.
- [ ] Lock the phone mid-rest: the lock-screen Live Activity shows the countdown and stays accurate.
- [ ] **Focus mode:** open a group; swipe left and right on the clock area to change groups (the dots follow); tapping a group in the top strip slides from the right side.
- [ ] Focus: GO sits in the middle of the space, not stuck to the bottom; Finish pad takes taps fast enough for a crowded finish.
- [ ] Name Times: unnamed finishes get matched to the right athletes; times land on the right name, set, and rep.
- [ ] Results grid: on-target times green, off pace (faster or slower) orange, PR-day faster times green. Tap a time to fix it.
- [ ] Share Results produces readable text.
- [ ] Force-quit mid-rep and reopen: running clocks, rests, and unnamed times come back.
- [ ] Screen doesn't sleep on the Track Board or in Focus.
- [ ] Airplane mode for a whole session: time everything, turn the network back on, and B gets every time.

## 6. Athlete experience (Phone B)

- [ ] Opens on the Plan tab; Today shows today's sets with my group's goals only.
- [ ] Self-timing (GO / Finish) and typing a time both save.
- [ ] A time the coach logged can't be changed by the athlete.
- [ ] After the last rep, the check-in sheet appears once; Skip works; it can be changed later from the session.
- [ ] History, training bests (gold crown), and Analytics (Overview, Progress, On Pace) look right.
- [ ] B can't see other athletes' times or check-ins anywhere.
- [ ] Profile: personal records add and edit.

## 7. Coach analytics and check-ins

- [ ] Leaderboard by distance and group; tap through to an athlete's breakdown.
- [ ] B checks in with feel 2 and soreness 8: A sees "1 outside range" on Analytics > Check-Ins, with B at the top and the scores in orange.
- [ ] Range button: change the range, and the list updates; Reset to Default works.
- [ ] Message button (on the check-ins page and the athlete's Analytics page) opens a DM with that athlete in the Chat tab.

## 8. Chat

- [ ] A makes a whole-team chat, a group chat, and a chat with hand-picked athletes: each shows up only for the right athletes. Move B to another group: B's chats update.
- [ ] Announcement chat: B can read but not post.
- [ ] Read receipts: "Seen by" updates when B opens the chat; Info lists who has and hasn't seen it.
- [ ] **Direct messages:** A starts one with B, and B starts one with a coach; both can reply. Starting again opens the same conversation.
- [ ] The head coach sees another coach's DMs under "Staff Direct Messages"; a second athlete can't see them.
- [ ] **Photos and videos:** send a photo, a photo with text, and a 30-second video. Each shows on the other phone; tap opens full screen; video plays.
- [ ] A video over 60 seconds is refused with a clear message.
- [ ] Delete a photo message: it disappears for everyone, and its file is gone in Firebase console > Storage within a minute.
- [ ] Report a message from B: A sees it under Chat > ⋯ > Reports, and can delete the message or dismiss.
- [ ] From B, block a teammate: their messages are hidden for B everywhere; unblocking brings them back.
- [ ] Coach deletion rules: any coach deletes an athlete's message; only the head coach (or a chat coach) deletes another coach's.

## 9. Notifications (TestFlight build)

- [ ] A chat message notifies everyone in the chat except the sender and anyone who blocked them.
- [ ] A DM notifies only the other person, titled with the sender's name.
- [ ] A photo-only message says "📷 Photo"; a video says "🎥 Video".
- [ ] No banner for the chat you're already looking at.
- [ ] Tapping a chat notification opens that chat.
- [ ] A posts the first session of a new week: athletes get one "new week" notification; editing it or adding more sessions doesn't send another. Tapping opens Today.
- [ ] Sign out: that phone stops getting the account's notifications.

## 10. Leaving and deleting

- [ ] B leaves the team: B's phone clears team data; A's roster updates.
- [ ] Delete Account as an athlete: account gone, own times and check-ins gone, coach-logged times stay without a name.
- [ ] Delete Account as the head coach: the whole team, chats, and files are deleted; other members are signed out of the team.
- [ ] Re-signing in with a deleted account starts fresh.

## 11. Polish

- [ ] Dark mode on every tab.
- [ ] Largest text size (Settings > Accessibility > Larger Text): nothing important is cut off on the Track Board, Focus, Results, or Chat.
- [ ] VoiceOver: GO, Finish, Send, and the tab bar are labeled and usable.
- [ ] Smallest iPhone you can find (or the SE simulator): Focus mode and the Track Board fit.
- [ ] Battery and heat during a 90-minute practice with the screen on: acceptable.
- [ ] No crashes in Xcode Organizer or Firebase after the test round.
