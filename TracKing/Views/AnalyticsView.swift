import SwiftUI
import SwiftData
import Charts

/// The athlete's Analytics tab: their own progress, training bests, and goal results.
struct AnalyticsView: View {
    @Environment(\.athleteProfile) private var profile
    @Query private var results: [RepResult]

    var body: some View {
        NavigationStack {
            AthleteAnalyticsList(profile: profile, results: results, isOwn: true)
                .navigationTitle("Analytics")
        }
    }
}

/// The coach's Analytics tab: a leaderboard at one distance, and the roster to open any
/// athlete's full breakdown. Both can be narrowed to one event group.
struct CoachAnalyticsView: View {
    @Query(sort: \Athlete.name) private var athletes: [Athlete]
    @Query(sort: \EventGroup.order) private var groups: [EventGroup]
    @Query private var results: [RepResult]
    @Environment(\.eventGroupNames) private var eventGroupNames

    @State private var distance: Int?
    /// The event group to show, or `nil` for the whole team.
    @State private var groupID: String?

    private var roster: [Athlete] {
        athletes.filter { !$0.isDeviceUser && (groupID == nil || $0.eventGroupID == groupID) }
    }

    var body: some View {
        let distances = Leaderboard.distances(in: results)
        let selectedDistance = distance.flatMap { distances.contains($0) ? $0 : nil } ?? distances.first
        let rows = selectedDistance.map { Leaderboard.rows(at: $0, athletes: roster, results: results) } ?? []

        NavigationStack {
            List {
                Section {
                    Picker("Group", selection: $groupID) {
                        Text("Whole Team").tag(String?.none)
                        ForEach(groups) { group in
                            Text(group.name).tag(Optional(group.groupID))
                        }
                    }
                    if !distances.isEmpty {
                        Picker("Distance", selection: Binding(get: { selectedDistance }, set: { distance = $0 })) {
                            ForEach(distances, id: \.self) { distance in
                                Text("\(distance)m").tag(Optional(distance))
                            }
                        }
                    }
                }

                Section {
                    if rows.isEmpty {
                        Text(distances.isEmpty
                            ? "Rankings show up once athletes have logged times."
                            : "No one in this group has a time at this distance yet.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        NavigationLink(value: row.athlete) {
                            LeaderboardRow(rank: index + 1, row: row)
                        }
                    }
                } header: {
                    Text("Leaderboard")
                } footer: {
                    if !rows.isEmpty {
                        Text("Each athlete's fastest rep at this distance in training.")
                    }
                }

                Section("Athletes") {
                    if roster.isEmpty {
                        Text("No athletes in this group yet.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(roster) { athlete in
                        NavigationLink(value: athlete) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(athlete.name.isEmpty ? "Unnamed" : athlete.name)
                                Text(athlete.groupSummary(eventGroupNames: eventGroupNames))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Analytics")
            .navigationDestination(for: Athlete.self) { athlete in
                AthleteAnalyticsList(profile: athlete.profile, results: results, isOwn: false)
                    .navigationTitle(athlete.name.isEmpty ? "Unnamed" : athlete.name)
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
    }
}

private struct LeaderboardRow: View {
    let rank: Int
    let row: Leaderboard.Row

    var body: some View {
        HStack(spacing: 12) {
            Text("\(rank)")
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(rank <= 3 ? Theme.goldText : .secondary)
                .frame(minWidth: 24)
            Text(row.athlete.name.isEmpty ? "Unnamed" : row.athlete.name)
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(TimeFormatting.raceTime(row.best.seconds, fractionDigits: 2))
                    .monospacedDigit()
                Text(row.best.day, format: .dateTime.month(.abbreviated).day())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Number \(rank), \(row.athlete.name), \(TimeFormatting.raceTime(row.best.seconds, fractionDigits: 2))")
    }
}

// MARK: - One athlete

/// One athlete's breakdown: progress at a distance, training bests, and goal results.
/// `isOwn` words the text for the athlete themselves rather than their coach.
struct AthleteAnalyticsList: View {
    let isOwn: Bool
    private let analytics: AthleteAnalytics

    @State private var distance: Int?

    init(profile: AthleteProfile, results: [RepResult], isOwn: Bool) {
        self.isOwn = isOwn
        analytics = AthleteAnalytics(results: results, profile: profile)
    }

    var body: some View {
        let distances = analytics.distances
        let selectedDistance = distance.flatMap { distances.contains($0) ? $0 : nil } ?? distances.first

        if analytics.repCount == 0 {
            ContentUnavailableView(
                "No Times Yet",
                systemImage: "chart.xyaxis.line",
                description: Text(isOwn
                    ? "Log times in your workouts and your trends will show up here."
                    : "Trends show up here once this athlete has logged times.")
            )
        } else {
            List {
                if let selectedDistance {
                    Section {
                        Picker("Distance", selection: Binding(get: { selectedDistance }, set: { distance = $0 })) {
                            ForEach(distances, id: \.self) { distance in
                                Text("\(distance)m").tag(Optional(distance))
                            }
                        }
                        ProgressChart(
                            points: analytics.progress(at: selectedDistance),
                            best: analytics.history.bests.first { $0.distance == selectedDistance }?.entry
                        )
                        .id(selectedDistance)
                    } header: {
                        Text("Progress")
                    } footer: {
                        Text("The fastest rep in each session. Lower is faster.")
                    }
                }

                Section("Training Bests") {
                    ForEach(analytics.history.bests, id: \.distance) { best in
                        HStack {
                            Text("\(best.distance)m")
                                .fontWeight(.medium)
                            if analytics.isNewBest(best.entry, at: best.distance) {
                                Text("New")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(Theme.goldText)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Theme.gold.opacity(0.2), in: .capsule)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(TimeFormatting.raceTime(best.entry.seconds, fractionDigits: 2))
                                    .monospacedDigit()
                                Text(best.entry.day, format: .dateTime.month(.abbreviated).day().year())
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }

                Section {
                    GoalSummaryView(goals: analytics.goals)
                } header: {
                    Text("Goal vs Actual")
                } footer: {
                    if analytics.goals.total > 0 {
                        Text("Of \(analytics.goals.total) reps with a goal from the coach.")
                    }
                }
            }
        }
    }
}

/// The fastest rep at one distance per session, with the best marked. Touch and drag to
/// read any session's time.
private struct ProgressChart: View {
    let points: [AthleteAnalytics.SessionPoint]
    let best: AthleteHistory.Entry?

    @State private var selectedDay: Date?

    private var selected: AthleteAnalytics.SessionPoint? {
        guard let selectedDay else { return nil }
        return points.min { abs($0.day.timeIntervalSince(selectedDay)) < abs($1.day.timeIntervalSince(selectedDay)) }
    }

    /// The y range, padded so the line doesn't touch the edges.
    private var domain: ClosedRange<Double> {
        let times = points.map(\.seconds)
        let low = times.min() ?? 0
        let high = times.max() ?? 1
        let pad = max((high - low) * 0.15, 0.2)
        return (low - pad)...(high + pad)
    }

    var body: some View {
        if points.count < 2 {
            Text("Run this distance in another session to see a trend.")
                .foregroundStyle(.secondary)
        } else {
            Chart {
                ForEach(points) { point in
                    LineMark(x: .value("Day", point.day, unit: .day), y: .value("Time", point.seconds))
                        .foregroundStyle(Theme.blue)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                    PointMark(x: .value("Day", point.day, unit: .day), y: .value("Time", point.seconds))
                        .foregroundStyle(isBest(point) ? Theme.goldText : Theme.blue)
                        .symbolSize(isBest(point) ? 110 : 50)
                        .annotation(position: .bottom, spacing: 4) {
                            if isBest(point) {
                                Label("Best", systemImage: "crown.fill")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(Theme.goldText)
                            }
                        }
                        .accessibilityLabel(point.day.formatted(.dateTime.month(.abbreviated).day()))
                        .accessibilityValue("\(TimeFormatting.raceTime(point.seconds, fractionDigits: 2))\(isBest(point) ? ", best" : "")")
                }
                if let selected {
                    RuleMark(x: .value("Day", selected.day, unit: .day))
                        .foregroundStyle(.secondary.opacity(0.4))
                        .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                            VStack(spacing: 1) {
                                Text(TimeFormatting.raceTime(selected.seconds, fractionDigits: 2))
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                                Text(selected.day, format: .dateTime.month(.abbreviated).day())
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.background, in: .rect(cornerRadius: 6))
                        }
                }
            }
            .chartYScale(domain: domain)
            .chartYAxis {
                AxisMarks { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let seconds = value.as(Double.self) {
                            Text(TimeFormatting.compact(seconds))
                        }
                    }
                }
            }
            .chartXSelection(value: $selectedDay)
            .frame(height: 200)
            .padding(.vertical, 8)
        }
    }

    private func isBest(_ point: AthleteAnalytics.SessionPoint) -> Bool {
        guard let best else { return false }
        return point.seconds <= best.seconds && Calendar.current.isDate(point.day, inSameDayAs: best.day)
    }
}

/// Counts of reps faster than, on, and slower than the goal, each with its icon so the
/// meaning never rests on color alone.
private struct GoalSummaryView: View {
    let goals: AthleteAnalytics.GoalSummary

    var body: some View {
        if goals.total == 0 {
            Text("No reps with a goal time yet.")
                .foregroundStyle(.secondary)
        } else {
            HStack(spacing: 0) {
                tile(.faster(by: 0), count: goals.faster, label: "Faster")
                Divider()
                tile(.onTarget, count: goals.onTarget, label: "On Target")
                Divider()
                tile(.slower(by: 0), count: goals.slower, label: "Slower")
            }
            .padding(.vertical, 6)
        }
    }

    private func tile(_ comparison: GoalComparison, count: Int, label: String) -> some View {
        VStack(spacing: 4) {
            ComparisonIcon(comparison: comparison)
                .font(.title3)
                .accessibilityHidden(true)
            Text(count, format: .number)
                .font(.title2.weight(.bold))
                .monospacedDigit()
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(Double(count) / Double(goals.total), format: .percent.precision(.fractionLength(0)))
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

#Preview("Athlete") {
    AnalyticsView()
        .modelContainer(SampleData.previewContainer)
}

#Preview("Coach") {
    CoachAnalyticsView()
        .modelContainer(SampleData.previewContainer)
}
