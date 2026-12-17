import SwiftUI
import SwiftData

/// The coach's Results tab: every athlete's time for every rep of a session, group by group,
/// colored against each athlete's goal. Tap a time to fix it, or share the whole session.
///
/// Times are stored once per athlete and rep, so anything saved or fixed here is what that
/// athlete sees on their own Today and History screens.
struct CoachResultsView: View {
    @Query(sort: \Workout.date) private var workouts: [Workout]

    @State private var date = Calendar.current.startOfDay(for: .now)

    private let calendar = Calendar.current

    private var workout: Workout? {
        workouts.first { calendar.isDate($0.date, inSameDayAs: date) }
    }

    private var workoutDays: Set<Date> {
        Set(workouts.map { calendar.startOfDay(for: $0.date) })
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                DayHeader(date: $date, workout: workout, workoutDays: workoutDays)
                    .padding(.horizontal)
                    .padding(.bottom, Space.s1)

                if let workout {
                    CoachResultsPanel(workout: workout)
                } else {
                    ContentUnavailableView(
                        "No Session",
                        systemImage: "calendar.badge.minus",
                        description: Text("Nothing is scheduled for this day.")
                    )
                    .frame(maxHeight: .infinity)
                }
            }
            .screenBackground()
            .navigationTitle("Results")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// One session's results: every athlete's time for every rep, group by group, the day's
/// check-ins, and Share. Shown in the Today tab's Results view.
struct CoachResultsPanel: View {
    let workout: Workout

    @Query(sort: \EventGroup.order) private var groups: [EventGroup]
    @Query(sort: \Athlete.name) private var athletes: [Athlete]
    /// Every logged time, to spot new training bests.
    @Query private var results: [RepResult]
    @Query(sort: \WorkoutCheckIn.updatedAt) private var checkIns: [WorkoutCheckIn]
    @Environment(\.eventGroupNames) private var eventGroupNames
    @Environment(\.teamAccess) private var access

    @State private var editing: ResultCell?

    var body: some View {
        let sessions = GroupSession.all(in: workout, groups: groups, athletes: athletes)
        let timedSessions = sessions.filter { !$0.repSequence.isEmpty }
        let histories = histories(for: timedSessions)

        Group {
            if timedSessions.isEmpty {
                ContentUnavailableView(
                    "No Timed Reps",
                    systemImage: "stopwatch",
                    description: Text("Nothing in this session needs a time.")
                )
                .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.s2) {
                        ResultsLegend()
                            .padding(.horizontal, Space.half)
                        ForEach(timedSessions) { session in
                            GroupResultsCard(session: session, histories: histories) { cell in
                                // Fixing times is for coaches who time.
                                if access.can(.timing) { editing = cell }
                            }
                            .scrollEntrance()
                        }
                        CheckInsCard(checkIns: checkIns.filter { $0.workoutID == workout.syncID }, athletes: athletes)
                    }
                    .padding(.horizontal, Space.screen)
                    .padding(.top, Space.s1)
                    .padding(.bottom, Space.s4)
                }
                .scrollIndicators(.hidden)
            }
        }
        .toolbar {
            if !timedSessions.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: shareText(for: workout, sessions: timedSessions)) {
                        Label("Share Results", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .sheet(item: $editing) { cell in
            RepTimesSheet(workoutSet: cell.workoutSet, repNumber: cell.repNumber, athletes: cell.athletes)
        }
    }

    /// Each runner's history, built once for the whole screen rather than once per set, since
    /// it goes through every time they've logged.
    private func histories(for sessions: [GroupSession]) -> [String: AthleteHistory] {
        let runnerIDs = Set(sessions.flatMap { session in session.sets.flatMap { session.athletes(for: $0).map(\.athleteID) } })
        let byAthlete = Dictionary(grouping: results.filter { runnerIDs.contains($0.athleteID) }, by: \.athleteID)
        return Dictionary(uniqueKeysWithValues: runnerIDs.map { id in
            (id, AthleteHistory(results: byAthlete[id] ?? [], athleteID: id))
        })
    }

    /// The session's results as plain text, ready to paste into a message to the team.
    private func shareText(for workout: Workout, sessions: [GroupSession]) -> String {
        var lines = ["\(workout.title) · \(workout.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))"]
        for session in sessions {
            lines.append("")
            lines.append(session.title(eventGroupNames: eventGroupNames))
            for workoutSet in session.sets {
                let runners = session.athletes(for: workoutSet)
                guard !runners.isEmpty else { continue }
                var heading = workoutSet.summary
                if let goal = session.goalText(for: workoutSet) {
                    heading += " · \(goal)"
                }
                lines.append(heading)
                for athlete in runners {
                    let times = (1...workoutSet.totalReps).map { repNumber in
                        workoutSet.result(forRep: repNumber, athleteID: athlete.athleteID).map { TimeFormatting.entry($0.seconds) } ?? "—"
                    }
                    lines.append("\(athlete.name.isEmpty ? "Unnamed" : athlete.name): \(times.joined(separator: ", "))")
                }
            }
        }
        return lines.joined(separator: "\n")
    }
}

/// One rep in the grid, and who ran it, for the sheet that fixes times.
struct ResultCell: Identifiable {
    let workoutSet: WorkoutSet
    let repNumber: Int
    let athletes: [Athlete]

    var id: RepKey {
        RepKey(setID: workoutSet.persistentModelID, repNumber: repNumber)
    }
}

/// How athletes felt after the session, from their end-of-workout check-ins.
private struct CheckInsCard: View {
    let checkIns: [WorkoutCheckIn]
    let athletes: [Athlete]

    var body: some View {
        if !checkIns.isEmpty {
            VStack(alignment: .leading, spacing: Space.s2) {
                Text("Check-Ins")
                    .font(.cardTitle)
                ForEach(checkIns) { checkIn in
                    VStack(alignment: .leading, spacing: Space.half) {
                        Text(name(for: checkIn.athleteID))
                            .font(.subheadline.weight(.semibold))
                        CheckInSummary(checkIn: checkIn)
                    }
                    if checkIn.id != checkIns.last?.id {
                        Divider()
                    }
                }
            }
            .padding(Space.card)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
        }
    }

    private func name(for athleteID: String) -> String {
        let name = athletes.first { $0.athleteID == athleteID }?.name ?? ""
        return name.isEmpty ? "Unnamed" : name
    }
}

/// What the colors mean. Ahead of the goal is off pace too, unless the set is a PR day.
private struct ResultsLegend: View {
    var body: some View {
        HStack(spacing: Space.s2) {
            item("On target", Theme.go)
            item("Off pace", Theme.rest)
            Spacer()
            Text("Tap a time to fix it")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func item(_ text: String, _ color: Color) -> some View {
        HStack(spacing: Space.half) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text)
        }
    }
}

/// One group's results: a grid for each set the group ran.
private struct GroupResultsCard: View {
    let session: GroupSession
    let histories: [String: AthleteHistory]
    let onEdit: (ResultCell) -> Void

    @Environment(\.eventGroupNames) private var eventGroupNames

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s3) {
            HStack(spacing: Space.s1 + Space.half) {
                LaneBadge(colorIndex: session.colorIndex, size: 28)
                VStack(alignment: .leading, spacing: Space.half / 2) {
                    Text(session.title(eventGroupNames: eventGroupNames))
                        .font(.cardTitle)
                    Text("\(session.loggedRepCount) of \(session.expectedRepCount) times in")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(session.sets) { workoutSet in
                let runners = session.athletes(for: workoutSet)
                if !runners.isEmpty {
                    SetResultsGrid(
                        workoutSet: workoutSet,
                        athletes: runners,
                        goalText: session.goalText(for: workoutSet),
                        histories: histories
                    ) { repNumber in
                        onEdit(ResultCell(workoutSet: workoutSet, repNumber: repNumber, athletes: runners))
                    }
                }
            }
        }
        .padding(Space.card)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }
}

/// Athletes down the side, reps across the top, and each athlete's average at the end.
/// The names stay put while the reps scroll sideways.
private struct SetResultsGrid: View {
    let workoutSet: WorkoutSet
    let athletes: [Athlete]
    let goalText: String?
    /// Each runner's history, to spot a new training best.
    let histories: [String: AthleteHistory]
    let onEdit: (Int) -> Void

    private let headerHeight: CGFloat = 22
    private let rowHeight: CGFloat = 36

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            VStack(alignment: .leading, spacing: Space.half / 2) {
                Text(workoutSet.summary)
                    .font(.subheadline.weight(.semibold))
                if let goalText {
                    Text(goalText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .top, spacing: Space.s1) {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(height: headerHeight)
                    ForEach(athletes) { athlete in
                        Text(athlete.name.isEmpty ? "Unnamed" : athlete.name)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .frame(height: rowHeight)
                    }
                }
                .frame(width: 88, alignment: .leading)

                ScrollView(.horizontal) {
                    Grid(horizontalSpacing: Space.half, verticalSpacing: 0) {
                        GridRow {
                            ForEach(1...workoutSet.totalReps, id: \.self) { repNumber in
                                Text("\(repNumber)")
                                    .frame(height: headerHeight)
                            }
                            Text("Avg")
                                .frame(height: headerHeight)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                        ForEach(athletes) { athlete in
                            GridRow {
                                ForEach(1...workoutSet.totalReps, id: \.self) { repNumber in
                                    timeCell(for: athlete, repNumber: repNumber, history: histories[athlete.athleteID])
                                }
                                Text(average(for: athlete))
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                                    .frame(minWidth: 50, minHeight: rowHeight)
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func timeCell(for athlete: Athlete, repNumber: Int, history: AthleteHistory?) -> some View {
        let result = workoutSet.result(forRep: repNumber, athleteID: athlete.athleteID)
        let isBest = result.map { history?.isBest($0) ?? false } ?? false
        let target = workoutSet.goal(for: athlete.profile)
        let isOnTarget = result.flatMap { result in target.map { $0.compare(result.seconds) == .onTarget } } ?? false
        let color: Color = {
            guard let result else { return Color.secondary }
            return target.map { $0.compare(result.seconds).color } ?? Color.primary
        }()

        return Button {
            onEdit(repNumber)
        } label: {
            Text(result.map { TimeFormatting.entry($0.seconds) } ?? "—")
                .font(.subheadline.weight(result == nil ? .regular : .bold))
                .monospacedDigit()
                .foregroundStyle(color)
                .frame(minWidth: 50, minHeight: rowHeight - 6)
                .background(result == nil ? Theme.sunken.opacity(0.5) : (isOnTarget ? Theme.accentWash : Theme.sunken), in: .rect(cornerRadius: Theme.smallRadius, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    // A new training best gets the crown from the logo.
                    if isBest {
                        Image(systemName: "crown.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Theme.goldText)
                            .offset(x: 3, y: -4)
                    }
                }
                .frame(height: rowHeight)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(athlete.name), rep \(repNumber), \(result.map { TimeFormatting.entry($0.seconds) } ?? "no time")\(isBest ? ", training best" : "")")
        .accessibilityHint("Fixes this rep's times")
    }

    private func average(for athlete: Athlete) -> String {
        let times = workoutSet.results(forAthlete: athlete.athleteID).map(\.seconds)
        guard !times.isEmpty else { return "—" }
        return TimeFormatting.entry(times.reduce(0, +) / Double(times.count))
    }
}

#Preview {
    CoachResultsView()
        .modelContainer(SampleData.previewContainer)
}
