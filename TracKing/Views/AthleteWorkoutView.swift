import SwiftUI
import SwiftData

/// An athlete's own workout for the day, e.g. over the summer or when training alone.
/// **Plan** comes first, since the warm-up is the first thing they look at. **Timing** is a
/// Track Board card for just them: GO, Finish, and rest starts by itself, with each time saved
/// straight to their account.
struct AthleteWorkoutView: View {
    let workout: Workout

    @Query private var athletes: [Athlete]
    @Environment(\.athleteProfile) private var profile
    @Environment(TrackBoardModel.self) private var board
    @Environment(ChatStore.self) private var chats
    @Environment(AuthModel.self) private var auth
    @Environment(\.isViewOnly) private var isViewOnly
    @Query private var checkIns: [WorkoutCheckIn]
    @State private var mode = Mode.plan
    @State private var showsCheckIn = false
    @State private var chatError: String?

    enum Mode: String, CaseIterable {
        case plan = "Plan"
        case timing = "Timing"
    }

    private var hasCheckedIn: Bool {
        checkIns.contains { $0.workoutID == workout.syncID && $0.athleteID == profile.athleteID }
    }

    /// The athlete using this device. Timing is only ever for them.
    private var athlete: Athlete? {
        athletes.first { $0.athleteID == profile.athleteID }
    }

    var body: some View {
        VStack(spacing: 0) {
            // A parent sees the plan and times, but doesn't time or log anything.
            if !isViewOnly {
                ModeSwitcher(selection: $mode, options: Mode.allCases, title: \.rawValue)
                    .padding(.horizontal, Space.screen)
                    .padding(.top, Space.s1)
                    .padding(.bottom, Space.s1)
            }

            ZStack {
                switch mode {
                case .timing:
                    if let athlete {
                        SelfTimingView(session: GroupSession(workout: workout, personalAthlete: athlete))
                            .transition(.settle)
                    } else {
                        ContentUnavailableView("No Profile", systemImage: "person.crop.circle.badge.questionmark")
                            .frame(maxHeight: .infinity)
                    }
                case .plan:
                    WorkoutDetailView(workout: workout)
                        .transition(.settle)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .screenBackground()
        .navigationTitle("Session \(workout.sessionNumber)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !isViewOnly {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showsCheckIn = true
                    } label: {
                        Label(hasCheckedIn ? "Edit Check-In" : "Check In", systemImage: hasCheckedIn ? "face.smiling.inverse" : "face.smiling")
                    }
                }
                if auth.isOnTeamPlan && chats.isActive {
                    ToolbarItem(placement: .secondaryAction) {
                        Button("Ask Coaches About This", systemImage: "bubble.left.and.text.bubble.right") {
                            askCoaches()
                        }
                    }
                }
            }
        }
        .alert("Couldn't Open Chat", isPresented: Binding(get: { chatError != nil }, set: { if !$0 { chatError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(chatError ?? "")
        }
        .sheet(isPresented: $showsCheckIn) {
            CheckInSheet(workout: workout, athleteID: profile.athleteID)
        }
        // Once the last rep has a time, ask how it went, unless they already said.
        .onChange(of: workout.isFinished(by: profile)) { wasFinished, isFinished in
            if !wasFinished, isFinished, !hasCheckedIn, !profile.athleteID.isEmpty, !isViewOnly {
                showsCheckIn = true
            }
        }
        .onAppear {
            guard !isViewOnly else { return }
            board.workoutTitle = workout.title
            // Coming back mid-rep or mid-rest: open on the clock instead of the plan.
            if let athlete {
                let lane = board.lane(GroupSession(workout: workout, personalAthlete: athlete).id)
                if lane.isRunning || lane.rest != nil {
                    mode = .timing
                }
            }
        }
    }
}

extension AthleteWorkoutView {
    /// Opens the athlete's chat with their coaches, with this workout attached to the next message.
    private func askCoaches() {
        Task {
            do {
                guard let chatID = try await chats.openMyCoachesChat() else { return }
                NotificationRouter.shared.pendingWorkout = WorkoutReference(workout: workout)
                NotificationRouter.shared.pendingChatID = chatID
            } catch {
                chatError = error.localizedDescription
            }
        }
    }
}

/// The athlete's own Track Board card, followed by every rep with the time they logged.
private struct SelfTimingView: View {
    let session: GroupSession

    @Environment(TrackBoardModel.self) private var board

    var body: some View {
        ScrollView {
            VStack(spacing: Space.s3) {
                VStack(alignment: .leading, spacing: Space.half) {
                    Text(session.workout.date, format: .dateTime.weekday(.wide).month(.wide).day())
                        .capsLabel()
                    Text(session.workout.title)
                        .font(.screenTitle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if session.repSequence.isEmpty {
                    ContentUnavailableView(
                        "No Timed Reps",
                        systemImage: "stopwatch",
                        description: Text("Nothing in today's workout needs a time.")
                    )
                } else {
                    // Someone timing themselves has nothing to name, focus on, or split off.
                    LaneCard(session: session, colorIndex: 0, onFocus: {}, onName: { _ in }, onSplitOff: {})

                    Text("Tap GO when you start and Finish when you cross the line. Rest starts by itself, and your time is saved to your account.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Space.half)
                        .padding(.top, -Space.s1)

                    YourReps(session: session)
                }
            }
            .padding(.horizontal, Space.screen)
            .padding(.top, Space.s1)
            .padding(.bottom, Space.s4)
        }
        .scrollIndicators(.hidden)
        .keepsScreenAwake()
        .onAppear {
            // An athlete timing themselves can use the volume buttons for GO and Finish.
            board.timingScreenAppeared([session], eventGroupNames: [:])
            board.setFocused(session.id)
        }
        .onDisappear { board.timingScreenDisappeared() }
    }
}

/// Every rep in the athlete's workout, with their time and how it compares to the goal.
/// Tapping one makes it the next rep, e.g. to rerun it.
private struct YourReps: View {
    let session: GroupSession

    @Query private var allResults: [RepResult]
    @Environment(TrackBoardModel.self) private var board

    var body: some View {
        let athleteID = session.personalAthlete?.athleteID ?? ""
        let history = AthleteHistory(results: allResults, athleteID: athleteID)
        let current = board.currentRep(for: session)
        let isRunning = board.lane(session.id).isRunning

        VStack(alignment: .leading, spacing: Space.s1) {
            SectionHeader("Your Reps")

            VStack(spacing: 0) {
                ForEach(Array(session.repSequence.enumerated()), id: \.offset) { index, rep in
                    let result = rep.set.result(forRep: rep.repNumber, athleteID: athleteID)
                    let target = rep.set.goal(for: session.profile)

                    Button {
                        board.choose(rep, for: session)
                    } label: {
                        HStack(spacing: Space.s1 + Space.half) {
                            Text("\(index + 1)")
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rep.set.repName)
                                    .fontWeight(.medium)
                                Text(repCaption(target: target, lastTime: history.lastTime(at: rep.set.distanceMeters, before: session.workout.date)))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let result {
                                if history.isBest(result) {
                                    BestBadge()
                                }
                                if let target {
                                    ComparisonIcon(comparison: target.compare(result.seconds))
                                }
                                Text(TimeFormatting.stopwatch(result.seconds))
                                    .fontWeight(.semibold)
                                    .monospacedDigit()
                            } else if rep == current {
                                Chip(text: "Up next", isAccent: true)
                            } else {
                                Text("—")
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.horizontal, Space.s2)
                        .padding(.vertical, Space.s1 + Space.half)
                        .contentShape(.rect)
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(isRunning)
                    .accessibilityHint("Makes this your next rep")

                    if index < session.repSequence.count - 1 {
                        Divider().overlay(Theme.hairline).padding(.leading, 56)
                    }
                }
            }
            .cardSurface()

            Text("Tap a rep to run it next. To fix a time, switch to Plan.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    /// e.g. "Goal 16.0 · Last time 16.4"
    private func repCaption(target: RepGoal?, lastTime: Double?) -> String {
        let parts = [
            target.map { "Goal \($0.text)" },
            lastTime.map { "Last time \(TimeFormatting.entry($0))" },
        ].compactMap(\.self)
        return parts.isEmpty ? "No goal set" : parts.joined(separator: " · ")
    }
}

/// Marks a time as the athlete's fastest at that distance.
struct BestBadge: View {
    var body: some View {
        Label("Best", systemImage: "crown.fill")
            .font(.caption2.weight(.bold))
            .padding(.horizontal, Space.s1)
            .padding(.vertical, Space.half)
            .foregroundStyle(Theme.accent)
            .background(Theme.accentWash, in: .capsule)
            .accessibilityLabel("Your fastest at this distance")
    }
}

#Preview {
    let container = SampleData.previewContainer
    let context = container.mainContext
    let workout = try? context.fetch(
        FetchDescriptor<Workout>(predicate: #Predicate { $0.sessionNumber == 2 }, sortBy: [SortDescriptor(\.date)])
    ).first
    let athlete = Athlete(name: "Jordan", isDeviceUser: true)
    context.insert(athlete)
    return NavigationStack {
        if let workout {
            AthleteWorkoutView(workout: workout)
        }
    }
    .environment(\.athleteProfile, athlete.profile)
    .environment(TrackBoardModel())
    .modelContainer(container)
}

