import SwiftUI
import SwiftData

/// Sessions up to today, grouped by training week, newest first.
struct PastWorkoutsView: View {
    @Query(sort: \Workout.date, order: .reverse) private var workouts: [Workout]
    @Environment(\.athleteProfile) private var profile
    @State private var filter = Filter.logged

    enum Filter: String, CaseIterable, Identifiable {
        case logged = "Logged"
        case all = "All"
        var id: Self { self }
    }

    private var pastWorkouts: [Workout] {
        let endOfToday = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: .now)) ?? .now
        return workouts.filter { workout in
            workout.date < endOfToday && (filter == .all || workout.loggedRepCount(for: profile) > 0)
        }
    }

    /// Workouts grouped by the week they belong to, newest week first.
    private var weekGroups: [WeekGroup] {
        let grouped = Dictionary(grouping: pastWorkouts) { workout in
            workout.week?.startDate ?? Calendar.current.startOfDay(for: workout.date)
        }
        return grouped
            .map { WeekGroup(startDate: $0.key, week: $0.value.first?.week, workouts: $0.value) }
            .sorted { $0.startDate > $1.startDate }
    }

    var body: some View {
        NavigationStack {
            List { Group {
                ForEach(weekGroups) { group in
                    Section {
                        ForEach(group.workouts) { workout in
                            NavigationLink(value: workout) {
                                PastWorkoutRow(workout: workout)
                            }
                        }
                    } header: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Week of \(group.startDate.formatted(.dateTime.month(.abbreviated).day()))")
                            if let week = group.week {
                                Text(week.cycleSummary)
                                    .textCase(nil)
                            }
                        }
                    }
                }
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .overlay {
                if weekGroups.isEmpty {
                    ContentUnavailableView(
                        filter == .logged ? "No Logged Workouts" : "No Past Workouts",
                        systemImage: "clock.arrow.circlepath",
                        description: Text(filter == .logged
                            ? "Times you log on a workout will show up here."
                            : "Workouts from earlier days will show up here.")
                    )
                }
            }
            .navigationTitle("History")
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Show", selection: $filter) {
                        ForEach(Filter.allCases) { filter in
                            Text(filter.rawValue).tag(filter)
                        }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }
            .navigationDestination(for: Workout.self) { workout in
                PastWorkoutDetailView(workout: workout)
            }
        }
    }
}

private struct WeekGroup: Identifiable {
    let startDate: Date
    let week: TrainingWeek?
    let workouts: [Workout]
    var id: Date { startDate }
}

private struct PastWorkoutRow: View {
    let workout: Workout

    @Environment(\.athleteProfile) private var profile

    var body: some View {
        if !workout.isGone { liveBody }
    }

    @ViewBuilder
    private var liveBody: some View {
        let sets = workout.visibleSets(for: profile)
        let totalReps = sets.reduce(0) { $0 + $1.totalReps }
        let loggedReps = workout.loggedRepCount(for: profile)

        HStack(spacing: 12) {
            VStack(spacing: 0) {
                Text(workout.date, format: .dateTime.weekday(.abbreviated))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tint)
                Text(workout.date, format: .dateTime.day())
                    .font(.title3.bold())
            }
            .frame(width: 44)

            VStack(alignment: .leading, spacing: 4) {
                Text(workout.title)
                    .font(.cardTitle)
                if totalReps == 0 {
                    Text("No timed reps")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if loggedReps == 0 {
                    Text("Not logged")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text("\(loggedReps) of \(totalReps) reps logged")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Detail

/// A read-only summary of a past session: every rep's logged time next to its goal.
struct PastWorkoutDetailView: View {
    let workout: Workout

    @Query private var allResults: [RepResult]
    @Query private var checkIns: [WorkoutCheckIn]
    @Environment(\.athleteProfile) private var profile
    @Environment(\.isViewOnly) private var isViewOnly

    var body: some View {
        if workout.isGone {
            RemovedView()
        } else {
            liveBody
        }
    }

    @ViewBuilder
    private var liveBody: some View {
        let sets = workout.visibleSets(for: profile)
        let checkIn = checkIns.first { $0.workoutID == workout.syncID && $0.athleteID == profile.athleteID }
        let history = AthleteHistory(results: allResults, athleteID: profile.athleteID)

        List { Group {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(workout.date, format: .dateTime.weekday(.wide).month(.wide).day())
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.tint)
                    Text(workout.title)
                        .font(.screenTitle)
                }
                .padding(.vertical, 4)

                if sets.isEmpty {
                    Text("This session didn't have any timed reps.")
                        .foregroundStyle(.secondary)
                } else {
                    SummaryStats(sets: sets, profile: profile)
                }
            }

            if let checkIn {
                Section("Check-In") {
                    CheckInSummary(checkIn: checkIn)
                }
            }

            ForEach(sets) { workoutSet in
                Section {
                    ForEach(1...workoutSet.totalReps, id: \.self) { repNumber in
                        RepResultRow(workoutSet: workoutSet, repNumber: repNumber, history: history)
                    }
                } header: {
                    Text(workoutSet.summary)
                }
            }
        }
        .listRowBackground(Theme.card)
        }
        .themedList()
        .navigationTitle("Session \(workout.sessionNumber)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !isViewOnly {
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink(value: EditTimesRoute(workout: workout)) {
                        Label("Edit Times", systemImage: "pencil")
                    }
                }
            }
        }
        .navigationDestination(for: EditTimesRoute.self) { route in
            WorkoutDetailView(workout: route.workout)
        }
    }
}

/// Navigation value for opening a past workout to edit its logged times.
private struct EditTimesRoute: Hashable {
    let workout: Workout
}

/// Counts of logged reps and how they compare to the goals.
private struct SummaryStats: View {
    let sets: [WorkoutSet]
    let profile: AthleteProfile

    var body: some View {
        if !sets.hasGone { liveBody }
    }

    @ViewBuilder
    private var liveBody: some View {
        let totalReps = sets.reduce(0) { $0 + $1.totalReps }
        let comparisons = sets.flatMap { workoutSet in
            let goal = workoutSet.goal(for: profile)
            return workoutSet.results(forAthlete: profile.athleteID).compactMap { result in
                goal?.compare(result.seconds)
            }
        }
        let loggedReps = sets.reduce(0) { $0 + $1.results(forAthlete: profile.athleteID).count }

        HStack {
            StatTile(value: "\(loggedReps)/\(totalReps)", label: "Logged")
            StatTile(value: "\(comparisons.filter { $0 == .onTarget }.count)", label: "On Target", color: Theme.go)
            StatTile(value: "\(comparisons.filter { if case .faster = $0 { true } else { false } }.count)", label: "Ahead", color: Theme.rest)
            StatTile(value: "\(comparisons.filter { if case .slower = $0 { true } else { false } }.count)", label: "Behind", color: Theme.rest)
        }
    }
}

private struct StatTile: View {
    let value: String
    let label: String
    var color: Color = .primary

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.title3.bold())
                .monospacedDigit()
                .foregroundStyle(color)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// One rep's logged time, its goal, and how far off the goal it was.
private struct RepResultRow: View {
    let workoutSet: WorkoutSet
    let repNumber: Int
    let history: AthleteHistory

    @Environment(\.athleteProfile) private var profile

    var body: some View {
        if !workoutSet.isGone { liveBody }
    }

    @ViewBuilder
    private var liveBody: some View {
        let target = workoutSet.goal(for: profile)
        let result = workoutSet.result(forRep: repNumber, athleteID: profile.athleteID)

        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(workoutSet.repName)
                    .fontWeight(.medium)
                if workoutSet.setCount > 1 {
                    Text("Set \(workoutSet.setNumber(forRep: repNumber))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let method = result?.timingMethod {
                    Label(method.label, systemImage: method.systemImage)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let result, history.isBest(result) {
                BestBadge()
            }
            VStack(alignment: .trailing, spacing: 2) {
                if let result {
                    Text(TimeFormatting.raceTime(result.seconds, fractionDigits: 2))
                        .font(.body.weight(.semibold))
                        .monospacedDigit()
                } else {
                    Text("—")
                        .foregroundStyle(.tertiary)
                }
                if let target {
                    Text("Goal \(target.text)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if let result, let target {
                ComparisonBadge(comparison: target.compare(result.seconds))
            }
        }
    }
}

private struct ComparisonBadge: View {
    let comparison: GoalComparison

    var body: some View {
        let (text, color): (String, Color) = switch comparison {
        case .faster(let by): ("−" + TimeFormatting.compactDelta(by), Theme.rest)
        case .onTarget: ("✓", Theme.go)
        case .slower(let by): ("+" + TimeFormatting.compactDelta(by), Theme.rest)
        }

        Text(text)
            .font(.caption.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(color)
            .frame(minWidth: 48)
            .padding(.vertical, 4)
            .background(color.opacity(0.15), in: .capsule)
            .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        switch comparison {
        case .faster(let by): "\(TimeFormatting.compactDelta(by)) seconds ahead of pace"
        case .onTarget: "On target"
        case .slower(let by): "\(TimeFormatting.compactDelta(by)) seconds behind pace"
        }
    }
}

extension TimeFormatting {
    /// A difference from the goal in seconds, e.g. "0.32".
    static func compactDelta(_ seconds: Double) -> String {
        seconds.formatted(.number.precision(.fractionLength(2)))
    }
}

#Preview {
    let container = SampleData.previewContainer
    // Log a few times on last week's Tuesday so the list has something to show.
    let tuesdays = (try? container.mainContext.fetch(
        FetchDescriptor<Workout>(predicate: #Predicate { $0.sessionNumber == 2 }, sortBy: [SortDescriptor(\.date)])
    )) ?? []
    if let workout = tuesdays.first, workout.loggedRepCount(for: .sample) == 0 {
        let sets = workout.visibleSets(for: .sample)
        sets.first?.results.append(RepResult(repNumber: 1, seconds: 15.8, athleteID: AthleteProfile.sample.athleteID))
        sets.first?.results.append(RepResult(repNumber: 2, seconds: 16.4, athleteID: AthleteProfile.sample.athleteID))
        sets.dropFirst().first?.results.append(RepResult(repNumber: 1, seconds: 9.6, athleteID: AthleteProfile.sample.athleteID))
    }
    return PastWorkoutsView()
        .modelContainer(container)
}

#Preview("Summary") {
    let container = SampleData.previewContainer
    let workout = try? container.mainContext.fetch(
        FetchDescriptor<Workout>(predicate: #Predicate { $0.sessionNumber == 2 }, sortBy: [SortDescriptor(\.date)])
    ).first
    if let workout, workout.loggedRepCount(for: .sample) == 0 {
        let sets = workout.visibleSets(for: .sample)
        sets.first?.results.append(RepResult(repNumber: 1, seconds: 15.8, athleteID: AthleteProfile.sample.athleteID))
        sets.first?.results.append(RepResult(repNumber: 2, seconds: 16.4, athleteID: AthleteProfile.sample.athleteID))
        sets.dropFirst().first?.results.append(RepResult(repNumber: 1, seconds: 9.6, athleteID: AthleteProfile.sample.athleteID))
    }
    return NavigationStack {
        if let workout {
            PastWorkoutDetailView(workout: workout)
        }
    }
    .modelContainer(container)
}
