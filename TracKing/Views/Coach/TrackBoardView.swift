import SwiftUI
import SwiftData
import UIKit

/// The coach's timing screen: a card for every group practicing today, each with its own
/// clock and one big button that always does the next thing (GO, Finish, then rest by itself).
struct TrackBoardView: View {
    let workout: Workout
    let sessions: [GroupSession]

    @Environment(TrackBoardModel.self) private var board
    @Environment(\.eventGroupNames) private var eventGroupNames
    @Query(sort: \Athlete.name) private var athletes: [Athlete]
    @State private var focusedID: FocusTarget?
    @State private var naming: NamingTarget?
    @State private var splittingSession: GroupSession?
    @State private var showsAttendance = false
    @State private var summary: PracticeSummary?

    /// Every group has run every rep and nothing is waiting on names.
    private var isPracticeDone: Bool {
        let timed = sessions.filter { !$0.repSequence.isEmpty }
        return !timed.isEmpty
            && timed.contains { $0.loggedRepCount > 0 }
            && timed.allSatisfy { session in
                let lane = board.lane(session.id)
                return board.currentRep(for: session) == nil && lane.pending.isEmpty && !lane.isRunning
            }
    }

    private var hasTimes: Bool {
        sessions.contains { $0.loggedRepCount > 0 }
    }

    private func showSummary() {
        summary = PracticeSummary(workout: workout, sessions: sessions, athletes: athletes, eventGroupNames: eventGroupNames)
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Space.s2) {
                BoardTopBar(
                    workout: workout,
                    athletes: athletes,
                    canShowSummary: hasTimes,
                    onAttendance: { showsAttendance = true },
                    onSummary: showSummary
                )

                if isPracticeDone {
                    PracticeDoneBanner(onSummary: showSummary)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if sessions.isEmpty {
                    ContentUnavailableView(
                        "No Groups",
                        systemImage: "person.3",
                        description: Text("No athletes are running in this session.")
                    )
                }
                ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                    LaneCard(
                        session: session,
                        colorIndex: session.colorIndex,
                        onFocus: { focusedID = FocusTarget(id: session.id) },
                        onName: { naming = NamingTarget(sessionID: session.id, captured: $0) },
                        onSplitOff: { splittingSession = session }
                    )
                    .scrollEntrance()
                }
            }
            .padding(.horizontal, Space.screen)
            .padding(.top, Space.s1)
            .padding(.bottom, Space.s4)
            .animation(Motion.state, value: isPracticeDone)
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .keepsScreenAwake()
        .onAppear {
            board.timingScreenAppeared(sessions, eventGroupNames: eventGroupNames)
            PracticeWeather.shared.refreshIfNeeded()
        }
        .onChange(of: isPracticeDone) { wasDone, isDone in
            // The last rep just went in: celebrate and show how it went.
            guard isDone, !wasDone else { return }
            Haptics.success()
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                showSummary()
            }
        }
        .onChange(of: sessions.map(\.id)) { board.timingScreenAppeared(sessions, eventGroupNames: eventGroupNames) }
        .onDisappear { board.timingScreenDisappeared() }
        .fullScreenCover(item: $focusedID) { target in
            FocusTimingView(workout: workout, initialID: target.id)
        }
        .sheet(item: $naming) { target in
            NameTimesSheet(captured: target.captured, sessionID: target.sessionID)
        }
        .sheet(item: $splittingSession) { session in
            SplitOffSheet(session: session)
        }
        .sheet(isPresented: $showsAttendance) {
            AttendanceSheet(workout: workout)
        }
        .sheet(item: $summary) { summary in
            PracticeSummaryView(summary: summary, workout: workout)
        }
    }
}

/// Shown at the top of the board once every group is done.
private struct PracticeDoneBanner: View {
    let onSummary: () -> Void

    var body: some View {
        Button(action: onSummary) {
            HStack(spacing: Space.s2) {
                Image(systemName: "flag.checkered")
                    .font(.title2)
                    .foregroundStyle(Theme.accent)
                    .symbolEffect(.bounce, options: .nonRepeating)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Practice done")
                        .font(.cardTitle)
                    Text("See the summary and share it with the team.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(Space.card)
            .cardSurface()
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
    }
}

struct FocusTarget: Identifiable {
    let id: String
}

struct NamingTarget: Identifiable {
    let sessionID: String
    let captured: CapturedRep

    var id: UUID { captured.id }
}

extension GroupSession {
    func label(colorIndex: Int, eventGroupNames: [String: String]) -> LaneLabel {
        LaneLabel(title: title(eventGroupNames: eventGroupNames), colorIndex: colorIndex)
    }
}

// MARK: - Card

/// One group on the board. What it shows follows the group's state: ready, running, resting, or done.
struct LaneCard: View {
    let session: GroupSession
    let colorIndex: Int
    let onFocus: () -> Void
    let onName: (CapturedRep) -> Void
    let onSplitOff: () -> Void

    @Environment(TrackBoardModel.self) private var board
    @Environment(\.eventGroupNames) private var eventGroupNames

    private var label: LaneLabel {
        session.label(colorIndex: colorIndex, eventGroupNames: eventGroupNames)
    }

    var body: some View {
        let lane = board.lane(session.id)
        let rep = board.currentRep(for: session)

        VStack(alignment: .leading, spacing: Space.s2) {
            LaneHeader(session: session, colorIndex: colorIndex, rep: rep, lane: lane, onFocus: onFocus, onSplitOff: onSplitOff)

            if let rep {
                if lane.isRunning {
                    runningBody(lane: lane, rep: rep)
                        .transition(.settle)
                } else if let rest = lane.rest {
                    RestBody(session: session, rest: rest)
                        .transition(.settle)
                } else {
                    readyBody(lane: lane, rep: rep)
                        .transition(.settle)
                }
            } else {
                Label("All reps timed", systemImage: "checkmark.circle.fill")
                    .font(.cardTitle)
                    .foregroundStyle(Theme.accent)
                    .symbolEffect(.bounce, options: .nonRepeating)
                    .transition(.settle)
            }

            if let offer = board.undoOffers[session.id] {
                UndoFinishBar(offer: offer) { board.undoFinish(session) }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            PendingNames(pending: lane.pending, onName: onName)
        }
        .padding(Space.card)
        .laneCardSurface(color: LaneColor.color(colorIndex), isCalled: lane.isCalled && !lane.isRunning && rep != nil)
        .animation(Motion.state, value: lane.isRunning)
        .animation(Motion.state, value: lane.rest)
        .animation(Motion.state, value: lane.isCalled)
        .animation(Motion.state, value: board.undoOffers[session.id])
    }

    private func readyBody(lane: LaneState, rep: RepRef) -> some View {
        let runners = session.athletes(for: rep.set).count
        return HStack(alignment: .center, spacing: Space.s2) {
            VStack(alignment: .leading, spacing: Space.s1) {
                VStack(alignment: .leading, spacing: Space.half) {
                    Text(lane.isCalled ? "On the line" : "Ready")
                        .font(.screenTitle)
                        .foregroundStyle(lane.isCalled ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
                        .contentTransition(.opacity)
                    Text(session.isPersonal ? "Just you" : runners == 1 ? "1 athlete" : "\(runners) athletes")
                        .capsLabel()
                }
                if let goal = session.goalText(for: rep.set) {
                    Text(goal)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                if rep.restSeconds > 0 {
                    Button {
                        board.restWithoutTiming(session, label: label)
                    } label: {
                        Label("Rest \(TimeFormatting.rest(rep.restSeconds))", systemImage: "timer")
                    }
                    .buttonStyle(QuietButtonStyle())
                    .fixedSize()
                    .accessibilityHint("Starts the rest without timing this rep")
                }
            }
            Spacer(minLength: 0)
            TouchDownButton(title: "GO", color: Theme.goFill, minHeight: 88) {
                board.go(session, label: label)
            }
            .frame(width: 136)
        }
    }

    private func runningBody(lane: LaneState, rep: RepRef) -> some View {
        let runners = session.athletes(for: rep.set).count
        return VStack(alignment: .leading, spacing: Space.s2) {
            HStack(alignment: .center, spacing: Space.s2) {
                VStack(alignment: .leading, spacing: Space.half) {
                    RunningClock(startDate: lane.startDate ?? .now, size: 52)
                    Text("\(lane.splits.count) of \(runners) in")
                        .keyLabel()
                        .contentTransition(.numericText())
                    if let goal = session.goalText(for: rep.set) {
                        Text(goal)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                TouchDownButton(
                    title: "Finish",
                    subtitle: ordinal(lane.splits.count + 1) + " across",
                    color: Theme.finishFill,
                    textColor: Theme.onInk,
                    minHeight: 96
                ) {
                    board.split(session)
                }
                .frame(width: 136)
            }
            SplitList(splits: lane.splits, goal: session.sharedGoal(for: rep.set))
            // Quiet buttons, so GO and Finish stay the loud ones, but still full-size targets:
            // Undo gets tapped in a hurry right after a mis-tap.
            HStack(spacing: Space.s1) {
                Button("Undo", systemImage: "arrow.uturn.backward") { board.undoSplit(session) }
                    .disabled(lane.splits.isEmpty)
                Button("Tie", systemImage: "equal") { board.tie(session) }
                    .disabled(lane.splits.isEmpty)
                Button("End Rep") { board.finish(session) }
            }
            .buttonStyle(QuietButtonStyle())
        }
    }
}

/// Lane number, group name, the rep up next, status, and the card's menu.
private struct LaneHeader: View {
    let session: GroupSession
    let colorIndex: Int
    let rep: RepRef?
    let lane: LaneState
    let onFocus: () -> Void
    let onSplitOff: () -> Void

    @Environment(TrackBoardModel.self) private var board
    @Environment(\.eventGroupNames) private var eventGroupNames

    var body: some View {
        HStack(spacing: Space.s1) {
            // Tapping the group's name opens it full screen.
            Button(action: onFocus) {
                HStack(spacing: Space.s1 + Space.half) {
                    LaneBadge(colorIndex: colorIndex)
                    VStack(alignment: .leading, spacing: Space.half / 2) {
                        HStack(spacing: Space.s1) {
                            Text(session.title(eventGroupNames: eventGroupNames))
                                .font(.cardTitle)
                                .lineLimit(1)
                            if session.dayGroup != nil {
                                Chip(text: "Today only")
                            }
                            if !session.isPersonal {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                        }
                        Text(subtitle)
                            .keyLabel()
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(.rect)
            }
            .buttonStyle(PressableStyle())
            // Not `.disabled`, which would dim the name. Someone timing themselves has no
            // other groups to focus between.
            .allowsHitTesting(!session.isPersonal)
            .accessibilityHint(session.isPersonal ? "" : "Opens this group full screen")
            StatusPill(lane: lane, isDone: rep == nil)
            menu
        }
    }

    private var subtitle: String {
        let sequence = session.repSequence
        guard let rep, let index = sequence.firstIndex(of: rep) else {
            return sequence.isEmpty ? "No timed reps" : "\(sequence.count) reps"
        }
        var parts = ["Rep \(index + 1) of \(sequence.count)", rep.set.repName]
        if rep.set.setCount > 1 {
            parts.append("Set \(rep.set.setNumber(forRep: rep.repNumber))")
        }
        return parts.joined(separator: " · ")
    }

    private var menu: some View {
        Menu {
            // Focus switches between the coach's groups, so it doesn't apply to someone timing themselves.
            if !session.isPersonal {
                Button("Focus", systemImage: "arrow.up.left.and.arrow.down.right", action: onFocus)
            }
            let sequence = session.repSequence
            if !sequence.isEmpty && !lane.isRunning {
                Menu("Go to Rep", systemImage: "list.number") {
                    ForEach(Array(sequence.enumerated()), id: \.offset) { index, item in
                        Button {
                            board.choose(item, for: session)
                        } label: {
                            Label(
                                "Rep \(index + 1) · \(item.set.repName)",
                                systemImage: session.isTimed(item) ? "checkmark.circle" : "circle"
                            )
                        }
                    }
                }
            }
            Divider()
            if let dayGroup = session.dayGroup {
                Button("Return to Group", systemImage: "arrow.uturn.backward") {
                    session.workout.returnToGroups(dayGroup.id)
                }
            } else if !session.isPersonal && session.athletes.count > 1 {
                Button("Time Athletes Separately", systemImage: "person.badge.clock", action: onSplitOff)
            }
            if session.dayGroup == nil && session.groupIDs.count > 1 {
                Button("Separate Groups", systemImage: "rectangle.split.2x1") {
                    session.workout.separate(session.groupIDs)
                }
            }
            if lane.rest != nil {
                Divider()
                Button("Restart Rest", systemImage: "arrow.counterclockwise") {
                    board.resetRest(session)
                }
            }
            if lane.isRunning {
                Divider()
                Button("Cancel Rep", systemImage: "xmark", role: .destructive) {
                    board.cancelRep(session)
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 36, height: 36)
                .contentShape(.rect)
        }
        .accessibilityLabel("More for \(session.title(eventGroupNames: eventGroupNames))")
    }
}

struct LaneBadge: View {
    let colorIndex: Int
    var size: CGFloat = 32

    var body: some View {
        // Neutral: the number tells groups apart, so color stays free for state.
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(Theme.sunken)
            .frame(width: size, height: size)
            .overlay {
                Text("\(colorIndex + 1)")
                    .font(.clock(size * 0.55))
                    .foregroundStyle(.primary)
            }
            .accessibilityHidden(true)
    }
}

private struct StatusPill: View {
    let lane: LaneState
    let isDone: Bool

    var body: some View {
        let text: String
        let color: Color
        // Only live states (running, or due on the line) get the accent.
        let isLive: Bool
        if isDone {
            text = "Done"
            isLive = false
        } else if lane.isRunning {
            text = "Running"
            isLive = true
        } else if lane.rest != nil {
            text = lane.isRestPaused ? "Paused" : "Rest"
            isLive = false
        } else if lane.isCalled {
            text = "Go"
            isLive = true
        } else {
            text = "Ready"
            isLive = false
        }
        color = isLive ? Theme.accent : Theme.mutedInk
        return HStack(spacing: Space.half + 2) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(text)
                .capsLabel(color)
                .contentTransition(.opacity)
        }
        .animation(Motion.state, value: text)
        .accessibilityElement(children: .combine)
    }
}

/// The rest countdown with Skip, Pause, and +30s.
/// Turns gold in the last 10 seconds.
struct RestBody: View {
    let session: GroupSession
    let rest: RestTimer
    var large = false

    @Environment(TrackBoardModel.self) private var board

    var body: some View {
        let paused = board.lane(session.id).pausedRestRemaining

        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let total = rest.endDate.timeIntervalSince(rest.startDate)
            let left = paused ?? max(0, rest.endDate.timeIntervalSince(context.date))
            let isEnding = paused == nil && left <= 10
            VStack(alignment: .leading, spacing: Space.s2) {
                HStack(alignment: .center, spacing: Space.s2) {
                    VStack(alignment: .leading, spacing: Space.half) {
                        Group {
                            if let paused {
                                // Held still while paused.
                                Text(TimeFormatting.rest(Int(paused.rounded(.up))))
                                    .opacity(0.6)
                            } else {
                                Text(timerInterval: rest.startDate...rest.endDate, countsDown: true)
                            }
                        }
                        .font(.clock(large ? 80 : 52))
                        .foregroundStyle(isEnding ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
                        .animation(Motion.state, value: isEnding)

                        Text(paused == nil ? "Rest of \(TimeFormatting.rest(Int(total.rounded()))) · from last finisher" : "Rest paused")
                            .keyLabel()
                    }
                    Spacer(minLength: 0)
                }
                RestBar(remaining: total > 0 ? max(0, min(1, left / total)) : 0, isEnding: isEnding, large: large)
                RestControls(session: session, isPaused: paused != nil)
            }
        }
    }
}

/// Skip, Pause/Resume, and +30s for a running rest, each a full-size button. Restarting the
/// rest lives in the card's menu, away from these, so it can't be hit by accident.
private struct RestControls: View {
    let session: GroupSession
    let isPaused: Bool

    @Environment(TrackBoardModel.self) private var board

    var body: some View {
        HStack(spacing: Space.s1) {
            // Skip goes on the left: when rest ends, GO appears on the right, so a second tap
            // in the same spot can't send the group by accident.
            Button("Skip") {
                board.skipRest(session)
            }
            .buttonStyle(QuietButtonStyle())
            Button {
                if isPaused {
                    board.resumeRest(session)
                } else {
                    board.pauseRest(session)
                }
            } label: {
                Label(isPaused ? "Resume" : "Pause", systemImage: isPaused ? "play.fill" : "pause.fill")
            }
            .buttonStyle(QuietButtonStyle())
            Button("+30s") {
                board.addRest(30, to: session)
            }
            .buttonStyle(QuietButtonStyle())
        }
    }
}

/// A stopwatch reading that updates every frame.
/// The whole seconds are full size and the hundredths smaller and lighter, like a timing board.
struct RunningClock: View {
    let startDate: Date
    var size: CGFloat = 48

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.03)) { context in
            ClockText(seconds: max(0, context.date.timeIntervalSince(startDate)), size: size)
        }
        .accessibilityLabel("Running")
    }
}

/// A stopwatch time with smaller hundredths, e.g. 0:18 then .42.
struct ClockText: View {
    let seconds: TimeInterval
    var size: CGFloat = 48

    var body: some View {
        let text = TimeFormatting.stopwatch(seconds)
        let parts = text.split(separator: ".", maxSplits: 1)
        let whole = String(parts.first ?? "")
        let fraction = parts.count > 1 ? "." + String(parts[1]) : ""
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(whole)
                .font(.clock(size))
            Text(fraction)
                .font(.clock(size * 0.6))
                .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}

/// A rest bar that drains as the rest runs down, and turns gold for the last 10 seconds.
struct RestBar: View {
    /// How much of the rest is left, from 1 down to 0.
    let remaining: Double
    let isEnding: Bool
    var large = false

    var body: some View {
        let height: CGFloat = large ? 8 : 4
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.sunken)
                Capsule()
                    .fill(isEnding ? Theme.accent : Theme.ink)
                    .frame(width: proxy.size.width * remaining)
            }
        }
        .frame(height: height)
        .animation(.linear(duration: 0.5), value: remaining)
        .accessibilityHidden(true)
    }
}

/// Finish times so far, fastest first. When everyone running shares one goal, each time is
/// colored against it: green is on target, orange is off pace (ahead or behind).
struct SplitList: View {
    let splits: [TimeInterval]
    var goal: RepGoal?

    var body: some View {
        if splits.isEmpty {
            Text("Tap Finish as each athlete crosses")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        } else {
            ScrollView(.horizontal) {
                HStack(spacing: Space.s1) {
                    ForEach(Array(splits.enumerated()), id: \.offset) { _, seconds in
                        // On target is the accent; off pace and no goal stay neutral.
                        let isOnTarget = goal.map { $0.compare(seconds) == .onTarget } ?? false
                        Text(TimeFormatting.stopwatch(seconds))
                            .font(.subheadline.weight(.bold).width(.condensed).monospacedDigit())
                            .padding(.horizontal, Space.s1 + Space.half)
                            .padding(.vertical, Space.half + 2)
                            .foregroundStyle(isOnTarget ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary))
                            .background(isOnTarget ? Theme.accentWash : Theme.sunken, in: .capsule)
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
                .animation(Motion.state, value: splits.count)
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(.trailing)
        }
    }
}

extension GoalComparison {
    /// Green is on target. Ahead and behind are both off pace, so both are orange; the arrow
    /// in `ComparisonIcon` and the sign in front of the difference tell them apart.
    var color: Color {
        switch self {
        case .faster, .slower: Theme.rest
        case .onTarget: Theme.go
        }
    }

    /// e.g. "On target", "Ahead of pace", "Behind pace"
    var label: String {
        switch self {
        case .faster: "Ahead of pace"
        case .onTarget: "On target"
        case .slower: "Behind pace"
        }
    }
}

extension GroupSession {
    /// The goal for each athlete running a set, without repeats, e.g. the men's and the women's.
    func goals(for workoutSet: WorkoutSet) -> [GroupTarget] {
        var result: [GroupTarget] = []
        for athlete in athletes(for: workoutSet) {
            if let target = athlete.profile.bestMatch(in: workoutSet.targets, groupID: \.groupID), !result.contains(target) {
                result.append(target)
            }
        }
        return result
    }

    /// The goal when everyone running the set has the same one. Finish taps aren't matched
    /// to names yet, so times can only be colored when there's a single goal to compare to.
    func sharedGoal(for workoutSet: WorkoutSet) -> RepGoal? {
        let all = goals(for: workoutSet)
        return all.count == 1 ? RepGoal(target: all[0], isPRDay: workoutSet.isPRDay) : nil
    }

    /// "Goal 16.0", or "Goal M 16.0 · W 18.5" when the runners have different goals.
    func goalText(for workoutSet: WorkoutSet) -> String? {
        let all = goals(for: workoutSet)
        guard !all.isEmpty else { return nil }
        if all.count == 1 {
            return "Goal \(all[0].goalText)"
        }
        let parts = all.map { target -> String in
            let who: String
            switch target.groupID {
            case TrainingGroup.men.id: who = "M "
            case TrainingGroup.women.id: who = "W "
            case let id?: who = TrainingGroup.name(for: id) + " "
            case nil: who = ""
            }
            return who + target.goalText
        }
        return "Goal " + parts.joined(separator: " · ")
    }
}

extension View {
    /// Keeps the phone from locking while this screen is showing, so a finish is never
    /// missed because the screen went to sleep.
    func keepsScreenAwake() -> some View {
        onAppear { UIApplication.shared.isIdleTimerDisabled = true }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}

/// Reps waiting for names, each a button that opens the naming sheet.
struct PendingNames: View {
    let pending: [CapturedRep]
    let onName: (CapturedRep) -> Void

    var body: some View {
        if !pending.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: Space.s1) {
                    ForEach(pending) { captured in
                        Button {
                            onName(captured)
                        } label: {
                            Label("Name \(captured.splits.count) times · \(captured.rep.set.repName)", systemImage: "person.text.rectangle")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, Space.s2)
                                .padding(.vertical, Space.s1)
                                .background(Theme.accentWash, in: .capsule)
                                .foregroundStyle(Theme.accent)
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }
}

/// A big button that fires the moment it's touched rather than on release, so finish taps are
/// timed as accurately as possible.
struct TouchDownButton: View {
    let title: String
    var subtitle: String?
    let color: Color
    /// The title's color. White on the accent; `Theme.onInk` on the ink Finish pad.
    var textColor: Color = .white
    var minHeight: CGFloat = 76
    var titleSize: CGFloat = 30
    var cornerRadius: CGFloat = Theme.buttonRadius
    let action: () -> Void

    @State private var isPressed = false

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(color.opacity(isPressed ? 0.82 : 1))
            .overlay {
                VStack(spacing: 2) {
                    Text(title)
                        .font(.action(titleSize))
                        .tracking(0.5)
                        .textCase(.uppercase)
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption.weight(.semibold))
                            .opacity(0.85)
                    }
                }
                .foregroundStyle(textColor)
            }
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .scaleEffect(isPressed ? 0.96 : 1)
            .animation(Motion.press, value: isPressed)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !isPressed else { return }
                        isPressed = true
                        action()
                    }
                    .onEnded { _ in isPressed = false }
            )
            .accessibilityElement()
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}

func ordinal(_ number: Int) -> String {
    let suffix: String
    switch (number % 10, number % 100) {
    case (_, 11...13): suffix = "th"
    case (1, _): suffix = "st"
    case (2, _): suffix = "nd"
    case (3, _): suffix = "rd"
    default: suffix = "th"
    }
    return "\(number)\(suffix)"
}

extension View {
    /// A Track Board card: the plain card surface, with an accent ring only when the group is
    /// due on the line, so the one group that needs the coach is the one that stands out.
    /// `color` is the group's lane color, kept for the lock screen; cards stay neutral.
    func laneCardSurface(color: Color, isCalled: Bool, radius: CGFloat = Theme.cardRadius) -> some View {
        background(Theme.card, in: .rect(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Theme.accent, lineWidth: 2.5)
                    .opacity(isCalled ? 1 : 0)
            }
            .animation(Motion.state, value: isCalled)
    }
}

/// "Rep ended · Undo" for a few seconds after a rep ends, with a bar that runs out, so a
/// wrong Finish or End Rep tap can be taken back while the athletes are still running.
struct UndoFinishBar: View {
    let offer: UndoOffer
    var large = false
    let onUndo: () -> Void

    var body: some View {
        Button(action: onUndo) {
            HStack(spacing: Space.s1) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(large ? .title2 : .title3)
                Text("Rep ended")
                    .font(large ? .headline : .subheadline.weight(.semibold))
                Spacer()
                Text("Undo")
                    .font(large ? .title3.weight(.bold) : .headline)
            }
            .foregroundStyle(Theme.onInk)
            .padding(.horizontal, Space.s2)
            .frame(minHeight: large ? 64 : 48)
            .background(alignment: .leading) {
                TimelineView(.animation) { context in
                    let left = max(0, offer.expires.timeIntervalSince(context.date)) / TrackBoardModel.undoWindow
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Theme.ink
                            Theme.onInk.opacity(0.14).frame(width: proxy.size.width * left)
                        }
                    }
                }
            }
            .clipShape(.rect(cornerRadius: Theme.buttonRadius, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Undo the rep that just ended")
    }
}
