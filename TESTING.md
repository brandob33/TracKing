# TracKing: Phone Testing Before Release

Run this on real iPhones with a **TestFlight build** (a release build: App Attest, production push, no demo data). TestFlight purchases are free (sandbox), so test the Team plan for real. Check each box as it passes. For anything that fails, write down the phone, the account, the steps, and what you expected.

**Legend:** ⚠️ = an edge case that's easy to skip but likely to break.

## 0. Setup

- [ ] `-DemoData YES` is unticked in the scheme, and the TestFlight build was archived after that.
- [ ] The Team plan products exist in App Store Connect (`BurnsDev.TracKing.team.monthly` and `.yearly`, in one subscription group).
- [ ] Rules, Storage rules, and functions are deployed (`firebase deploy --only firestore:rules,storage,functions`).
- [ ] Accounts (fresh, never used):
  - **HC:** head coach (Sign in with Apple, with "Hide My Email").
  - **AC:** assistant coach (email sign-in).
  - **A1:** athlete (Google sign-in).
  - **A2:** athlete (email sign-in).
  - **A3–A6:** four more athletes for the Free limit (the simulator works, signing out and in).
- [ ] Phones: at least two real iPhones; the simulator for extra accounts.
- [ ] Files on HC's phone: a real weekly plan PDF, a warm-up booklet PDF, a scanned (image-only) PDF, a 40+ page PDF, and a PDF that isn't a plan (e.g. a receipt).
- [ ] On A1's phone: a photo, a 20-second video, and a 70-second video.

## 1. Sign in and accounts

- [ ] Sign in with Apple, Google, email, and phone each work from a fresh install.
- [ ] ⚠️ Apple with "Hide My Email": the account works and shows the relay address.
- [ ] ⚠️ Cancel each sign-in sheet halfway: back on the sign-in screen, no error, no half-made account.
- [ ] Email: wrong password, unknown email, weak password, and badly formed email each show a clear message.
- [ ] Forgot password sends an email, and the new password works.
- [ ] Create an account with email: each password rule (8 characters, capital, number, special character) turns green as it's met, and Create Account stays off until all four are. iPhone's suggested password passes.
- [ ] ⚠️ An older account whose password is shorter than the new rules (including the App Review login) still signs in.
- [ ] After picking an account type with a new email account, Verify Your Email shows and the email arrives. Opening the link and coming back moves on by itself. Do This Later also moves on, and Profile then shows Verify Your Email until it's done.
- [ ] Apple, Google, and phone accounts are never asked to verify an email.
- [ ] Profile > Change Password (coach, athlete, and parent): a wrong current password is refused; a good change works, and the old password stops working. Apple, Google, and phone accounts don't show it.
- [ ] Continue with Phone: the code arrives and fills in from Messages. A new number goes to account setup, a known one straight to its tabs. A wrong code and a badly formed number each show a clear message. The "not a robot" page doesn't normally show (Firebase can still use it now and then).
- [ ] ⚠️ Continue with Phone with notifications turned off for TracKing: the code still arrives.
- [ ] ⚠️ New phone or email account, athlete birthday under 13, then Sign Out: it's turned away, and the sign-in is gone from Firebase console > Authentication > Users.
- [ ] ⚠️ Same email used with Google on one phone and Apple on another: decide what should happen and check it does.
- [ ] Choosing Coach or Athlete on first sign-in lands on the right tabs; the choice can't be changed later.
- [ ] ⚠️ Kill the app on the Coach/Athlete choice and reopen: it asks again, nothing broken.
- [ ] Sign out and back in: team, plan, times, and chats come back.
- [ ] ⚠️ Sign out of HC and into A1 on the same phone: none of HC's data shows, and HC's notifications stop arriving there.
- [ ] Terms of Use and Privacy Policy links on the sign-in screen open trackingreps.com.
- [ ] Profile > Legal & Support: Terms, Privacy, Help & Support open; Report a Problem opens Mail to brandonburnsdev@gmail.com with a subject.
- [ ] Rename yourself in Profile: the new name shows in new chat messages, the coach's roster, and Results.

## 2. Join codes (athletes)

- [ ] HC creates a team; the join code shows and Share Invite Link sends the link and the code.
- [ ] New teams start with approval on (Profile > Team Level & Joining: "Let Athletes Join Automatically" is off).
- [ ] **Invite link, app installed:** A1 taps the link in Messages: TracKing opens. Signed in with no team, the join screen opens with the code filled in; Join Team sends the request.
- [ ] **Invite link, signed out:** tap the link, then sign up as an athlete: the team step has the code filled in.
- [ ] **Invite link, no app:** on a phone without TracKing, the link opens trackingreps.com/join showing the code and Get TracKing.
- [ ] ⚠️ An athlete taps a coach invite link (or a coach taps a team link): told the link is for someone else, nothing joined.
- [ ] ⚠️ Someone already on a team taps a link: "You're Already on a Team".
- [ ] Coach and parent invite links open the app the same way, with the invite filled in.
- [ ] Before the website change is live, test with trackingreps://join/?code=ABC123 in Safari.
- [ ] **Approve:** HC gets a "Join request" push. Team tab shows Join Requests; Approve All lets everyone in at once; the athletes get a "You're on the team" push.
- [ ] A1 joins with the code (auto-join on): on the team right away.
- [ ] ⚠️ The code typed in lowercase, with spaces around it, or pasted with a line break still works.
- [ ] Wrong code: "No team uses that code."
- [ ] ⚠️ A1 tries to join a second team while on one: decide what should happen (blocked, or leave first) and check.
- [ ] **Approval:** turn off auto-join. A2 joins: sees only the pending screen, nothing about the team but its name.
- [ ] HC sees A2 under pending and approves: A2's tabs appear without restarting.
- [ ] Decline A3: A3 is told and sees nothing of the team.
- [ ] ⚠️ A2 cancels their own pending request: they can join again later.
- [ ] ⚠️ HC approves A2 while A2's app is closed: A2 opens to the team, not the pending screen.
- [ ] **Code expiry:** set the code to expire soon and wait. Joining after it expires shows "That code has expired."
- [ ] **New code:** regenerate it. The old code stops working; the new one works; athletes already on the team are unaffected.
- [ ] ⚠️ Regenerate the code while A3 is pending: A3 stays pending and can still be approved.

## 3. Coach invites (assistant coaches)

- [ ] On Free: Coaches > Invites shows "Assistant coaches are part of the Team plan" with See Plans; no invite can be made.
- [ ] On the Team plan: HC invites AC with only Time & Log and shares the invite code.
- [ ] AC (a coach account) joins with it: AC sees only Workout (timing), Results, Chat, and Profile.
- [ ] ⚠️ The same invite code a second time (another coach account): "That invite has already been used."
- [ ] ⚠️ An athlete account tries the coach invite: refused.
- [ ] ⚠️ An invite older than 7 days: "That invite has expired."
- [ ] ⚠️ HC revokes an unused invite: it stops working right away.
- [ ] HC turns on Edit the Plan for AC: Library appears on AC's phone without reopening.
- [ ] HC turns each permission on and off (timing, plan, roster, chats, results); AC's tabs and buttons follow.
- [ ] ⚠️ AC without Results permission can't see times through Analytics, Check-Ins, or Share Results.
- [ ] Make Head Coach: HC hands head coach to AC; AC now manages coaches; hand it back.
- [ ] ⚠️ The Team plan stays on when head coach changes hands (billing stays with whoever bought it).
- [ ] HC removes AC: AC loses the team right away, and AC's phone clears the plan, roster, times, and chats.

## 4. The Team plan (subscriptions)

TestFlight purchases are free, and sandbox subscriptions renew on a sped-up schedule, so expiry can be tested in a day.

- [ ] Free team: Chat, Analytics, and Import from PDF show the Team plan prompt; Profile > TracKing Team shows "Free · N of 5 athletes".
- [ ] AC and athletes see "Your head coach can upgrade", with no purchase buttons.
- [ ] HC opens Plans: monthly and yearly load with prices; the renewal terms and the Terms, Privacy, and Apple EULA links are there.
- [ ] Buy monthly: within seconds the whole team (AC, A1, A2 on their phones) has Chat, Analytics, invites, and PDF import, without reopening.
- [ ] ⚠️ Cancel the purchase sheet: nothing changes, no error.
- [ ] Profile shows "Team plan"; Plans shows "through [date]" and Manage Subscription.
- [ ] Switch monthly to yearly in Manage Subscription: the plan stays on.
- [ ] ⚠️ Delete and reinstall on HC's phone, then Restore Purchases: the plan is still on.
- [ ] ⚠️ Restore Purchases with an Apple ID that has no subscription: "No Team subscription found".
- [ ] ⚠️ A different team's head coach, on the same Apple ID, buys: "This Apple ID's subscription already pays for another team."
- [ ] Cancel in Manage Subscription and let it lapse:
  - [ ] Chats stay readable but nobody can post; the Chat tab shows the Team plan prompt.
  - [ ] No new coach invites; existing assistant coaches stay.
  - [ ] Analytics and Import from PDF lock again; all the team's data is still there.
  - [ ] A team over 5 athletes keeps them, but a new athlete can't join.
- [ ] Resubscribe: everything comes back.
- [ ] ⚠️ Refund the purchase (sandbox): the plan turns off.
- [ ] **Free athlete limit:** on Free, A1–A5 join (5, counting pending). A6 gets "Couldn't join. The team may be full." After upgrading, A6 can join.
- [ ] ⚠️ An athlete leaves a full Free team: a new athlete can then join.

## 5. Plan and Library (coach)

- [ ] Week strip and the full month calendar show the right sessions on the right days; today is marked.
- [ ] A workout with every kind of unit: warm-up, running, drills, mobility, strength, recovery, notes.
- [ ] Sets: reps, set count, distance, rest, set rest, surface, intensity, notes, and a set for one group only.
- [ ] Goals: a single goal, a range (17–18), a custom window, a pace per 100m, and a PR Day set.
- [ ] ⚠️ A set with only an intensity % has no goal time and no colors.
- [ ] Combine groups for a day; split one athlete off into their own lane.
- [ ] Event groups: add, rename, reorder, delete; assign athletes; athletes' phones update their sets and goals.
- [ ] ⚠️ Delete an event group that has athletes and sessions: decide what should happen, and check nothing crashes.
- [ ] Library: save a workout and a week; folders; move between folders; Schedule Again (including 52 weeks later); Schedule Folder.
- [ ] Delete a Library plan: its scheduled sessions disappear, except sessions with times.
- [ ] Select several Library plans and delete them, with the confirm step.
- [ ] Edit a session on HC: A1 sees it within seconds; editing doesn't send a new-week notification.
- [ ] ⚠️ HC and AC (with plan permission) edit the same session at the same moment: the last save wins; nothing duplicates or disappears.
- [ ] ⚠️ A session on a daylight saving weekend lands on the right day.

## 6. AI import (coach, Team plan)

- [ ] On Free, Import from PDF shows the Team plan prompt.
- [ ] First import shows the "Read PDFs with Google's Gemini?" sheet. Not Now reads on the iPhone; the toggle shows off afterward.
- [ ] Toggle on, import the warm-up booklet: routines come back with drills; review and save.
- [ ] Import the weekly plan: warm-ups link to the booklet's routines, notes land in the right section, odd items come back as questions.
- [ ] Answer the questions: the answers show up in the editor.
- [ ] Reading guide: add a rule, re-import, and see it followed.
- [ ] ⚠️ The scanned PDF, the 40+ page PDF, and the non-plan PDF each give a sensible result or a clear message.
- [ ] ⚠️ Airplane mode during import: a clear error, nothing half-saved.
- [ ] ⚠️ Leave the app mid-import and come back: it finishes or fails clearly.

## 7. Timing (coach, the main event)

Do this outdoors with people running, if you can.

**Times reach athletes (test this first):** HC times a rep for A1 (joined) and for a name added by hand. On A1's phone, the time shows on Today and in History within a few seconds, marked as the coach's. The hand-added athlete joins, claims the name, and sees the earlier time. A1 can't change the coach's time.

- [ ] Track Board with 3+ groups at once: GO, Finish taps, Tie, Undo, End Rep on each.
- [ ] Rest starts on its own when a rep ends; the countdown is right; Send them early works.
- [ ] Rest buttons read Skip, Pause, +30s from left to right. ⚠️ Double-tapping Skip doesn't press the GO that appears on the right.
- [ ] Pause and resume rest; +30s; Restart Rest from the menu.
- [ ] Rest beeps at 10 seconds and at zero, with the phone on silent and not, and with headphones in.
- [ ] Lock the phone mid-rest: the lock-screen Live Activity counts down accurately and ends when rest ends.
- [ ] **Focus mode:** swipe left and right on the clock area to change groups (dots follow); tap a group in the top strip; send another group with its strip GO.
- [ ] Focus: GO sits in the middle of the space. ⚠️ After the last finisher, GO is faded and reads "Ready in 3, 2, 1"; extra Finish taps in that time do nothing.
- [ ] ⚠️ 8 athletes finishing within 2 seconds all get recorded, in order.
- [ ] ⚠️ More Finish taps than athletes: extra times wait to be named, not given to the wrong person.
- [ ] Name Times: unnamed finishes get matched to the right athletes; times land on the right name, set, and rep.
- [ ] Results grid: on target green, off pace (faster or slower) orange, PR-day faster times green. Tap a time to fix or clear it.
- [ ] Share Results produces readable text.
- [ ] ⚠️ Force-quit mid-rep and mid-rest: clocks, rests, and unnamed times come back.
- [ ] ⚠️ A phone call or Siri mid-rep: the clock keeps the right time.
- [ ] The screen doesn't sleep on the Track Board or in Focus; it sleeps normally after leaving.
- [ ] ⚠️ Airplane mode for the whole session: time everything, reconnect, and A1 gets every time.
- [ ] ⚠️ HC and AC time different groups of the same session at once: both sets of times arrive.
- [ ] ⚠️ Low Power Mode: clocks and beeps still work.

### 7b. Attendance, summary, weather, and weekly chores

- [ ] Track Board top bar reads "All N here". Tap it, mark two athletes Out: they leave their group's card right away, and the bar reads "N here · 2 out". All Here brings them back.
- [ ] Mark a whole group out: its card disappears, and the bar is still there to undo it.
- [ ] A second coach's phone (with plan access) sees the same attendance.
- [ ] Time the last rep of the last group: a success buzz, the "Practice done" banner, and the summary opens by itself.
- [ ] Summary: each group's sets with every athlete's times colored against the goal, the best bolded, the average on the right, and who was out. Summary button in the top bar opens it any time once a time is logged.
- [ ] Share Image gives a clean light picture (logo at the bottom). Share Text pastes readable text. Post to Chat lists only team or group chats you can post in, and the message shows up with the workout attached.
- [ ] First Track Board visit asks for location once ("approximate" is fine). The weather chip shows on the coach's Workout header and the athlete's Today header, only for today. Tap it: next hours, wind, rain, and the Apple Weather mark with a working Data sources link.
- [ ] Deny location: no chip, no crash, and timing works the same.
- [ ] Timed reps carry the weather: in Analytics > On Pace, a windy (15+ mph) or cold (45°F or below) session shows a gold badge, and its reps show a small wind or snowflake icon. Typed times have none.
- [ ] Team > Roster > Move Athletes: select a few (or Select All in a section), Move to Group, then Men / Women. Their phones pick up the new group.
- [ ] Team > Add Athletes by Name: paste 3 names. They show with a "Not joined" tag, on the Track Board, and in Move Athletes. Time a rep for one of them.
- [ ] Rename a not-joined athlete and change their group: a second coach's phone shows it. Swipe to remove one.
- [ ] New athlete joins with the code: Today shows "Is your name on the roster?" Find My Name, pick it, confirm. Within a few seconds their History shows the rep the coach timed, the coach's roster shows them once (no "Not joined"), and their group carried over.
- [ ] A second athlete can't claim the same name, and the first can't claim another. "Not on It" hides the card.
- [ ] **Undo after a rep ends:** tap the last Finish by mistake: "Rep ended · Undo" shows for 5 seconds with a draining bar. Undo puts the clock back running from the original start, minus that last tap, and cancels the rest. Same after End Rep (all taps kept), for a solo athlete (their saved time is removed), and in Focus.
- [ ] **Five coach tabs:** Today, Library, Team, Chat, Profile, with no More tab. Today has Timing | Plan | Results (Share Results in the corner on Results). Team has Roster | Analytics at the top. An assistant with only timing sees Today with Timing | Plan | Results; one with only results sees Today (Plan | Results) and Team (Analytics only, no switch).
- [ ] Today tab > ••• > Copy Last Week Here: last week's sessions land on the same weekdays, without times. Run it again: nothing is copied twice.

## 8. Athlete experience

- [ ] Opens on the Plan tab; Today shows today's sets with only my group's goals and notes.
- [ ] ⚠️ An athlete with no group yet sees a sensible message, not an empty or broken screen.
- [ ] Self-timing (GO / Finish) and typing a time both save; 1:05.3 and 65.3 mean the same.
- [ ] A time the coach logged can't be changed or deleted by the athlete.
- [ ] ⚠️ The athlete self-times a rep, then the coach times the same rep: the coach's time wins.
- [ ] After the last rep, the check-in sheet appears once; Skip works; it can be changed later from the session.
- [ ] ⚠️ A day with nothing to time: the athlete can still check in from the session.
- [ ] History, training bests (gold crown), and, on the Team plan, Analytics (Overview, Progress, On Pace).
- [ ] A1 can't see A2's times or check-ins anywhere.
- [ ] Profile: personal records add, edit, delete.
- [ ] ⚠️ Moved to a different group by the coach: sets, goals, and chats update without reopening.

## 9. Coach analytics and check-ins (Team plan)

- [ ] Leaderboard by distance and group; tap through to an athlete's breakdown.
- [ ] A1 checks in with feel 2 and soreness 8: HC sees "1 outside range" on Analytics, with A1 at the top and the scores in orange.
- [ ] ⚠️ Feel exactly 3 and soreness exactly 7 count as outside the default range; 4 and 6 don't.
- [ ] Range: change it and the list updates; Reset to Default works; the range is kept after reopening.
- [ ] Athletes with no check-in this week show under "No Check-In This Week".
- [ ] The Message button (check-ins page and an athlete's Analytics page) opens a DM with that athlete in the Chat tab.

## 10. Chat (Team plan)

- [ ] HC makes a whole-team chat, a group chat, and a chat with hand-picked athletes: each shows up only for the right athletes.
- [ ] ⚠️ Move A1 to another group: A1's chats change without reopening.
- [ ] ⚠️ Rename a chat and change who's in it: everyone's list updates; removed athletes lose it.
- [ ] Announcement chat: A1 can read but not post.
- [ ] Read receipts: "Seen by" updates when A1 opens the chat; Info lists who has and hasn't seen it.
- [ ] Unread dots and the tab badge clear when a chat is opened.
- [ ] **Direct messages (College or Personal training team, adult athletes only):** HC starts one with A1; A1 starts one with AC; both sides reply. Starting again opens the same conversation.
- [ ] HC sees AC's DMs under "Staff Direct Messages"; A2 can't see them; AC doesn't see HC's DMs listed.
- [ ] **Photos and videos:** a photo, a photo with text, and the 20-second video show on the other phone; tap opens full screen; the video plays.
- [ ] ⚠️ The 70-second video is refused with a clear message.
- [ ] ⚠️ A photo sent with weak signal: the composer shows "Sending…", and the message appears only once the photo is up.
- [ ] Delete a photo message: gone for everyone; the file is gone in Firebase console > Storage within a minute.
- [ ] Report a message from A1: HC sees it under Chat > ⋯ > Reports and can delete it or dismiss it.
- [ ] From A1, block A2: A2's messages are hidden for A1 everywhere; unblocking brings them back.
- [ ] Deleting: any coach deletes an athlete's message; only the head coach or a chat coach deletes another coach's; athletes delete only their own.
- [ ] ⚠️ A message at the 2,000-character limit sends; longer can't.
- [ ] ⚠️ Emoji, links, and line breaks show correctly.

## 10b. Youth safety and parents (Team plan)

Use a High school team for most of these. A1 is 16 (birth year), A2 is 19.

- [ ] Sign-up: pick a role, then a birthday. Athletes can pick any date; a date under 13 shows "TracKing Isn't Available" after Continue, and Go Back lets them change it (nothing is saved). Coaches and parents can't pick one less than 18 years ago. Switching from athlete to coach clears a birthday that's now too recent.
- [ ] Sign-up as an athlete under 18: the "Some features aren't available under 18" note shows, and its info button lists the protections.
- [ ] An existing account without a full birthday is asked for it once, then not again. An athlete account whose real birthday is under 13 can't get past it.
- [ ] An athlete who turns 18 today (on a College team): one-on-one chats open for them today, not before.
- [ ] Creating a team asks for the level (High school, College, Personal training); HC can change it in Profile > Team Level & Joining.
- [ ] High school: A1 taps the compose button and gets "Message Your Coaches", not a list of coaches. The chat says every coach can read it.
- [ ] High school with only HC on the team: group chats and coaches chats say chats need at least two coaches; announcements still post.
- [ ] Add AC: the same chats open up without reopening the app.
- [ ] HC taps "Message an Athlete" on A1: it opens "A1 & Coaches", not a private chat.
- [ ] College team: A2 (19) still gets a one-on-one chat with a coach; A1 (16) gets the coaches chat.
- [ ] Quiet hours: after 9:00 PM the composer says messages go out at 5:00 AM. Send one: it shows as a dashed "Sends at 5:00 AM" bubble only on your phone; press and hold > Don't Send takes it back. One left in place arrives for everyone by about 5:05 AM, with a notification.
- [ ] Quiet hours as a coach: turn on Urgent and send: it goes now, with a red "Urgent" label and "Urgent:" in the notification. Athletes have no Urgent button.
- [ ] A message waiting overnight in a chat that gets archived, or after a parent turns off coach messages, is dropped instead of sent.
- [ ] Remove a message on a High school team: it shows "Message removed by …" for everyone; the text is kept in Firebase console. Deleting a chat archives it (Archived section), and nobody can post in it.
- [ ] Delete a High school test team: in Firebase console, its chats, messages, and reports are still under teams/{id}, and retainedTeams/{id} shows a retainUntil 1 year out. No member can open them.
- [ ] Head coach: Export Chat shares a transcript that includes removed messages.
- [ ] Attach a workout to a message (the workout button in the composer): the bubble shows the workout. From the athlete's workout screen, "Ask Coaches About This" opens the coaches chat with the workout attached.
- [ ] Chat tab as HC with 7+ chats: search, the filter menu (Unread, Groups, Athletes, Announcements), sections, and pinning all work.
- [ ] Plans > Redeem Offer Code opens Apple's sheet; a TestFlight offer code turns on the Team plan for the head coach's team.
- [ ] **Parents:** A1 opens Profile > Invite a Parent and shares the code; a new account picks "I'm a parent", enters it, and lands on A1's Today, History, Analytics, and Chat.
- [ ] The parent can't edit times, check in, start timing, or post anywhere. They see announcements for A1's groups only, no group chats.
- [ ] A1 checks in with a note: the parent sees the feel and soreness scores within a few seconds, but not the note.
- [ ] Siblings: A2 makes a parent invite; the parent taps Profile > Add Another Athlete and enters it. Both names show under Your Athletes; tapping one switches Today, History, Analytics, and Chat to that athlete. An invite from another team is refused.
- [ ] A1 (or a coach) taps Add Parents in A1's coaches chat: the parent can now read it, still can't post. Remove Parents hides it again.
- [ ] Parent turns on "Turn Off Coach Messages": coaches can't post in A1's coaches chat (A1 still can, and gets announcements). Turning it off reopens it.
- [ ] A used or 7-day-old parent invite is refused.
- [ ] HC invites a parent from the roster (athlete > Invite a Parent).

## 11. Notifications

- [ ] A chat message notifies everyone in the chat except the sender and anyone who blocked them.
- [ ] A DM notifies only the other person, titled with the sender's name.
- [ ] A photo-only message says "📷 Photo"; a video says "🎥 Video".
- [ ] No banner for the chat you're already looking at.
- [ ] Tapping a chat notification opens that chat, from a closed app and from the background.
- [ ] HC posts the first session of a new week: athletes get one "new week" notification; editing it or adding more that week doesn't send another. Tapping opens Today.
- [ ] ⚠️ Notifications turned off in Settings: the app still works and doesn't nag.
- [ ] ⚠️ Signed out: that phone stops getting the account's notifications.

## 12. Leaving and deleting

- [ ] A1 leaves the team: A1's phone clears team data; HC's roster and athlete count update.
- [ ] Delete Account as an athlete: account gone, own times and check-ins gone, coach-logged times stay without a name, chat messages stay under the old name.
- [ ] Delete Account as AC: AC is off the team; their DMs stay readable for the head coach.
- [ ] Delete Account as HC: the whole team, chats, and files are deleted; other members' phones clear the team.
- [ ] ⚠️ HC deletes their account while subscribed: check whether billing continues (it does unless canceled with Apple; the Terms say so).
- [ ] ⚠️ Delete Account with each sign-in type (Apple and Google ask you to sign in again first, email asks for the password, and phone texts a code).
- [ ] Delete Account shows a full screen, "Are you sure you want to delete your account?", with what's deleted and what stays, for a head coach, an assistant coach, an athlete, and a parent. Keep My Account and Cancel delete nothing.
- [ ] ⚠️ Tapping the texted code above the keyboard fills it in, both signing in with a phone and deleting a phone account.
- [ ] Signing in again with a deleted account starts fresh.

## 13. Polish

- [ ] Dark mode on every screen.
- [ ] Largest text size: nothing important is cut off on the Track Board, Focus, Results, Chat, Plans, or Check-Ins.
- [ ] VoiceOver: GO, Finish, Send, Skip, the tab bar, and the plan buttons are labeled and usable.
- [ ] Smallest iPhone (or the SE simulator): Focus mode and the Track Board fit.
- [ ] Battery and heat during a 90-minute practice with the screen on: acceptable.
- [ ] No crashes in Xcode Organizer after the test round.
