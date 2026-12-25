import SwiftUI
import SwiftData
import UIKit

/// One group fills the screen with a big Finish pad, for crowded finishes. The other groups
/// sit in a strip across the top, still showing their clocks and rests, with their own GO,
/// so the coach can send the next group without leaving this one.
struct FocusTimingView: View {
    let workout: Workout

    @Query(sort: \EventGroup.order) private var groups: [EventGroup]
    @Query(sort: \Athlete.name) private var athletes: [Athlete]
    @Environment(TrackBoardModel.self) private var board
    @Environment(\.eventGroupNames) private var eventGroupNames
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: String
    @State private var naming: NamingTarget?
    /// Which side the next group slides in from.
    @State private var swipeEdge = Edge.trailing

    init(workout: Workout, initialID: String) {
        self.workout = workout
        _selectedID = State(initialValue: initialID)
    }

    var body: some View {
        if workout.isGone {
            RemovedView()
        } else {
            liveBody
        }
    }

    @ViewBuilder
    private var liveBody: some View {
        let sessions = GroupSession.all(in: workout, groups: groups, athletes: athletes, isInUse: board.isInUse)
        let index = sessions.firstIndex { $0.id == selectedID } ?? 0

        NavigationStack {
            VStack(spacing: 12) {
                if sessions.count > 1 {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(Array(sessions.enumerated()), id: \.element.id) { offset, session in
                                if session.id != sessions[index].id {
                                    MiniLane(session: session, colorIndex: session.colorIndex) {
                                        swipeEdge = offset > index ? .trailing : .leading
                                        withAnimation(.snappy) { selectedID = session.id }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal)
                    }
                    .scrollIndicators(.hidden)
                }

                if sessions.indices.contains(index) {
                    if sessions.count > 1 {
                        PageDots(count: sessions.count, current: index)
                    }
                    FocusLane(session: sessions[index], colorIndex: sessions[index].colorIndex) {
                        naming = NamingTarget(sessionID: sessions[index].id, captured: $0)
                    }
                    .id(sessions[index].id)
                    .transition(.push(from: swipeEdge))
                    .padding(.horizontal)
                    .padding(.bottom)
                    .contentShape(.rect)
                    // Swipe left or right for the next or previous group. The GO and Finish pads
                    // react on touch-down, so a swipe that starts on one still presses it; swipe
                    // above them, on the clock or rest.
                    .gesture(swipe(sessions: sessions, index: index))
                } else {
                    ContentUnavailableView("No Groups", systemImage: "person.3")
                }
            }
            .background(Color.screenBackground)
            .navigationTitle(sessions.indices.contains(index) ? sessions[index].title(eventGroupNames: eventGroupNames) : "Focus")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Board", systemImage: "rectangle.grid.1x2") { dismiss() }
                        .labelStyle(.titleAndIcon)
                }
                if sessions.indices.contains(index), board.lane(sessions[index].id).rest != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Menu("More", systemImage: "ellipsis.circle") {
                            Button("Restart Rest", systemImage: "arrow.counterclockwise") {
                                board.resetRest(sessions[index])
                            }
                        }
                    }
                }
            }
            .sheet(item: $naming) { target in
                NameTimesSheet(captured: target.captured, sessionID: target.sessionID)
            }
        }
        // The Track Board underneath turns this back off when the coach leaves the Workout tab.
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            board.timingScreenAppeared(sessions, eventGroupNames: eventGroupNames)
            board.setFocused(selectedID)
        }
        .onChange(of: selectedID) { board.setFocused(selectedID) }
        // Back on the board, a volume press is only a Finish when one group is running.
        .onDisappear { board.setFocused(nil) }
    }

    /// A sideways swipe moves to the next or previous group.
    private func swipe(sessions: [GroupSession], index: Int) -> some Gesture {
        DragGesture(minimumDistance: 30)
            .onEnded { value in
                let dx = value.translation.width
                guard abs(dx) > 60, abs(dx) > abs(value.translation.height) else { return }
                let next = dx < 0 ? index + 1 : index - 1
                guard sessions.indices.contains(next) else { return }
                swipeEdge = dx < 0 ? .trailing : .leading
                withAnimation(.snappy) { selectedID = sessions[next].id }
            }
    }
}

/// Which group is showing, out of how many, so it's clear there's more to swipe to.
private struct PageDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { page in
                Circle()
                    .fill(page == current ? Color.primary : Color.secondary.opacity(0.35))
                    .frame(width: 7, height: 7)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Group \(current + 1) of \(count). Swipe to change groups.")
    }
}

/// The focused group: big clock, splits, and a Finish pad that fills the rest of the screen.
private struct FocusLane: View {
    let session: GroupSession
    let colorIndex: Int
    let onName: (CapturedRep) -> Void

    @Environment(TrackBoardModel.self) private var board
    @Environment(\.eventGroupNames) private var eventGroupNames
    /// GO can't be pressed until then, right after a rep ends.
    @State private var goLockedUntil: Date?

    var body: some View {
        if !session.isGone { liveBody }
    }

    @ViewBuilder
    private var liveBody: some View {
        let lane = board.lane(session.id)
        let rep = board.currentRep(for: session)
        let label = session.label(colorIndex: colorIndex, eventGroupNames: eventGroupNames)

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                LaneBadge(colorIndex: colorIndex, size: 28)
                Text(repTitle(rep))
                    .keyLabel()
                Spacer()
                if let rep {
                    Text("\(lane.splits.count) of \(session.athletes(for: rep.set).count) in")
                        .keyLabel()
                        .monospacedDigit()
                }
            }
            if let rep, let goal = session.goalText(for: rep.set) {
                Text(goal)
                    .font(.title3.weight(.semibold))
            }

            if board.isRunningRemovedRep(session) {
                RemovedRepBody(session: session, lane: lane, large: true) { board.cancelRep(session) }
                Spacer()
            } else if rep == nil {
                Spacer()
                Label(session.nothingToTime ?? "All reps timed", systemImage: session.nothingToTime == nil ? "checkmark.circle.fill" : "minus.circle")
                    .font(.screenTitle)
                    .foregroundStyle(session.nothingToTime == nil ? AnyShapeStyle(Theme.go) : AnyShapeStyle(.secondary))
                    .frame(maxWidth: .infinity)
                Spacer()
            } else if lane.isRunning {
                RunningClock(startDate: lane.startDate ?? .now, size: 84)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SplitList(splits: lane.splits, goal: rep.map { session.sharedGoal(for: $0.set) } ?? nil)
                HStack(spacing: 10) {
                    Button("Undo", systemImage: "arrow.uturn.backward") { board.undoSplit(session) }
                        .disabled(lane.splits.isEmpty)
                    Button("Tie", systemImage: "equal") { board.tie(session) }
                        .disabled(lane.splits.isEmpty)
                    Button("End Rep") { board.finish(session) }
                }
                .buttonStyle(QuietButtonStyle())
                .frame(minHeight: 44)
                TouchDownButton(
                    title: "Finish",
                    subtitle: "Tap as the \(ordinal(lane.splits.count + 1)) athlete crosses",
                    color: Theme.finishFill,
                    minHeight: 240,
                    titleSize: 52,
                    cornerRadius: 20
                ) {
                    board.split(session)
                }
                .frame(maxHeight: .infinity)
            } else {
                if let offer = board.undoOffers[session.id] {
                    UndoFinishBar(offer: offer, large: true) { board.undoFinish(session) }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                if let rest = lane.rest {
                    RestBody(session: session, rest: rest, large: true)
                } else {
                    Text(lane.isCalled ? "On the line" : "Ready")
                        .font(.action(52))
                        .foregroundStyle(lane.isCalled ? AnyShapeStyle(Theme.goldText) : AnyShapeStyle(.primary))
                }
                // GO sits in the middle of the space below, not pinned to the bottom edge.
                Spacer(minLength: 0)
                // GO takes the Finish pad's place when a rep ends, so it waits a few seconds
                // before it can be pressed; a last Finish tap can't send the next rep.
                TimelineView(.periodic(from: .now, by: 0.25)) { context in
                    let wait = goLockedUntil.map { $0.timeIntervalSince(context.date) } ?? 0
                    TouchDownButton(
                        title: "GO",
                        subtitle: wait > 0 ? "Ready in \(Int(wait.rounded(.up)))" : lane.rest != nil ? "Send them early" : nil,
                        color: wait > 0 ? Theme.goFill.opacity(0.35) : Theme.goFill,
                        minHeight: 200,
                        titleSize: 60,
                        cornerRadius: 20
                    ) {
                        board.go(session, label: label)
                    }
                    .allowsHitTesting(wait <= 0)
                }
                Spacer(minLength: 0)
            }

            PendingNames(pending: lane.pending, onName: onName)
        }
        .onChange(of: board.lane(session.id).isRunning) { wasRunning, isRunning in
            if wasRunning && !isRunning {
                goLockedUntil = .now.addingTimeInterval(Self.goLockSeconds)
            }
        }
    }

    /// How long GO waits after a rep ends.
    private static let goLockSeconds: TimeInterval = 3

    private func repTitle(_ rep: RepRef?) -> String {
        if board.isRunningRemovedRep(session) { return "Rep removed" }
        guard let rep, let index = session.repSequence.firstIndex(of: rep) else { return session.nothingToTime == nil ? "Done" : "Nothing to time" }
        return "Rep \(index + 1) of \(session.repSequence.count) · \(rep.set.repName)"
    }
}

/// Another group, shrunk to a chip: its clock or rest, and a GO button when it's ready.
private struct MiniLane: View {
    let session: GroupSession
    let colorIndex: Int
    let onSelect: () -> Void

    @Environment(TrackBoardModel.self) private var board
    @Environment(\.eventGroupNames) private var eventGroupNames

    var body: some View {
        if !session.isGone { liveBody }
    }

    @ViewBuilder
    private var liveBody: some View {
        let lane = board.lane(session.id)
        let rep = board.currentRep(for: session)

        VStack(alignment: .leading, spacing: 6) {
            Button(action: onSelect) {
                HStack(spacing: 6) {
                    LaneBadge(colorIndex: colorIndex, size: 20)
                    Text(session.title(eventGroupNames: eventGroupNames))
                        .capsLabel()
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)

            Group {
                if rep == nil && !lane.isRunning {
                    Label(session.nothingToTime == nil ? "Done" : "Empty", systemImage: session.nothingToTime == nil ? "checkmark" : "minus")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(session.nothingToTime == nil ? AnyShapeStyle(Theme.go) : AnyShapeStyle(.secondary))
                } else if let start = lane.startDate {
                    RunningClock(startDate: start, size: 22)
                } else if let rest = lane.rest {
                    Group {
                        if let paused = lane.pausedRestRemaining {
                            Label(TimeFormatting.rest(Int(paused.rounded(.up))), systemImage: "pause.fill")
                                .opacity(0.6)
                        } else {
                            Text(timerInterval: rest.startDate...rest.endDate, countsDown: true)
                        }
                    }
                    .font(.clock(22))
                    .foregroundStyle(LaneColor.rest)
                } else {
                    TouchDownButton(title: "GO", color: Theme.goFill, minHeight: 34, titleSize: 17) {
                        board.go(session, label: session.label(colorIndex: colorIndex, eventGroupNames: eventGroupNames))
                    }
                }
            }
            .frame(height: 34)
        }
        .padding(10)
        .frame(width: 150, alignment: .leading)
        .laneCardSurface(color: LaneColor.color(colorIndex), isCalled: lane.isCalled && !lane.isRunning && rep != nil, radius: Theme.buttonRadius)
    }
}
