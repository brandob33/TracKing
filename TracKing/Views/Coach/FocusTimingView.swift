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

    init(workout: Workout, initialID: String) {
        self.workout = workout
        _selectedID = State(initialValue: initialID)
    }

    var body: some View {
        let sessions = GroupSession.all(in: workout, groups: groups, athletes: athletes)
        let index = sessions.firstIndex { $0.id == selectedID } ?? 0

        NavigationStack {
            VStack(spacing: 12) {
                if sessions.count > 1 {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(Array(sessions.enumerated()), id: \.element.id) { offset, session in
                                if session.id != sessions[index].id {
                                    MiniLane(session: session, colorIndex: session.colorIndex) {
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
                    FocusLane(session: sessions[index], colorIndex: sessions[index].colorIndex) {
                        naming = NamingTarget(sessionID: sessions[index].id, captured: $0)
                    }
                    .padding(.horizontal)
                    .padding(.bottom)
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
}

/// The focused group: big clock, splits, and a Finish pad that fills the rest of the screen.
private struct FocusLane: View {
    let session: GroupSession
    let colorIndex: Int
    let onName: (CapturedRep) -> Void

    @Environment(TrackBoardModel.self) private var board
    @Environment(\.eventGroupNames) private var eventGroupNames

    var body: some View {
        let lane = board.lane(session.id)
        let rep = board.currentRep(for: session)
        let label = session.label(colorIndex: colorIndex, eventGroupNames: eventGroupNames)

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                LaneBadge(colorIndex: colorIndex, size: 28)
                Text(repTitle(rep))
                    .capsLabel()
                Spacer()
                if let rep {
                    Text("\(lane.splits.count) of \(session.athletes(for: rep.set).count) in")
                        .capsLabel()
                        .monospacedDigit()
                }
            }
            if let rep, let goal = session.goalText(for: rep.set) {
                Text(goal)
                    .font(.title3.weight(.semibold))
            }

            if rep == nil {
                Spacer()
                Label("All reps timed", systemImage: "checkmark.circle.fill")
                    .font(.screenTitle)
                    .foregroundStyle(Theme.go)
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
                if let rest = lane.rest {
                    RestBody(session: session, rest: rest, large: true)
                } else {
                    Text(lane.isCalled ? "On the line" : "Ready")
                        .font(.action(52))
                        .foregroundStyle(lane.isCalled ? AnyShapeStyle(Theme.goldText) : AnyShapeStyle(.primary))
                }
                Spacer(minLength: 0)
                TouchDownButton(
                    title: "GO",
                    subtitle: lane.rest != nil ? "Send them early" : nil,
                    color: Theme.goFill,
                    minHeight: 200,
                    titleSize: 60,
                    cornerRadius: 20
                ) {
                    board.go(session, label: label)
                }
            }

            PendingNames(pending: lane.pending, onName: onName)
        }
    }

    private func repTitle(_ rep: RepRef?) -> String {
        guard let rep, let index = session.repSequence.firstIndex(of: rep) else { return "Done" }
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
                if rep == nil {
                    Label("Done", systemImage: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.go)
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
