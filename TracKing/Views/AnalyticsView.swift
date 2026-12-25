import SwiftUI
import SwiftData
import Charts

/// The athlete's Analytics tab: how often they hit the coach's pace, their progress at each
/// distance, training bests, volume, and how they've felt.
struct AnalyticsView: View {
    @Environment(\.athleteProfile) private var profile
    @Query private var results: [RepResult]
    @Query private var checkIns: [WorkoutCheckIn]

    var body: some View {
        NavigationStack {
            AthleteAnalyticsList(profile: profile, results: results, checkIns: checkIns, isOwn: true)
                .navigationTitle("Analytics")
        }
    }
}

/// Opens the Check-Ins page. It's pushed by value, like the athlete pages opened from it:
/// mixing in a link that holds its own view put the athlete's page behind Check-Ins.
private struct CheckInsRoute: Hashable {}

/// The coach's Analytics tab: a leaderboard at one distance, and the roster to open any
/// athlete's full breakdown. Both can be narrowed to one event group.
struct CoachAnalyticsView: View {
    /// The Roster/Analytics switch when shown inside the Team tab.
    var sectionPicker: AnyView? = nil

    @Query(sort: \Athlete.name) private var athletes: [Athlete]
    @Query(sort: \EventGroup.order) private var groups: [EventGroup]
    @Query private var results: [RepResult]
    @Query private var checkIns: [WorkoutCheckIn]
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
            List { Group {
                Section {
                    NavigationLink(value: CheckInsRoute()) {
                        CheckInsLinkLabel(athletes: roster, checkIns: checkIns)
                    }
                }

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
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle("Analytics")
            .navigationBarTitleDisplayMode(sectionPicker == nil ? .automatic : .inline)
            .toolbar {
                if let sectionPicker {
                    ToolbarItem(placement: .principal) { sectionPicker }
                }
            }
            .navigationDestination(for: CheckInsRoute.self) { _ in
                CheckInFlagsView(athletes: roster, checkIns: checkIns)
            }
            .navigationDestination(for: Athlete.self) { athlete in
                AthleteAnalyticsList(profile: athlete.profile, results: results, checkIns: checkIns, isOwn: false)
                    .navigationTitle(athlete.name.isEmpty ? "Unnamed" : athlete.name)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .primaryAction) {
                            MessageAthleteButton(athlete: athlete)
                        }
                    }
            }
        }
    }
}

/// "Check-Ins: 2 outside range", using the coach's range.
private struct CheckInsLinkLabel: View {
    let athletes: [Athlete]
    let checkIns: [WorkoutCheckIn]
    @AppStorage(CheckInRange.lowFeelKey) private var lowFeel = CheckInRange.standard.lowFeel
    @AppStorage(CheckInRange.highSorenessKey) private var highSoreness = CheckInRange.standard.highSoreness

    var body: some View {
        if !(athletes.hasGone || checkIns.hasGone) { liveBody }
    }

    @ViewBuilder
    private var liveBody: some View {
        let range = CheckInRange(lowFeel: lowFeel, highSoreness: highSoreness)
        let latest = CheckInRange.latest(checkIns)
        let flagged = athletes.filter { latest[$0.athleteID].map(range.isFlagged) ?? false }.count
        LabeledContent {
            Text(flagged == 0 ? "All in range" : "\(flagged) outside range")
                .foregroundStyle(flagged == 0 ? Color.secondary : Theme.rest)
        } label: {
            Label("Check-Ins", systemImage: "heart.text.square")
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

/// One athlete's breakdown in three pages: Overview (pace discipline, bests, volume, how they've
/// felt), Progress (one distance over time), and On Pace (every rep against its goal).
/// `isOwn` words the text for the athlete themselves rather than their coach.
struct AthleteAnalyticsList: View {
    let isOwn: Bool
    private let analytics: AthleteAnalytics

    enum Page: String, CaseIterable {
        case overview = "Overview"
        case progress = "Progress"
        case pace = "On Pace"
    }

    @State private var page = Page.overview

    init(profile: AthleteProfile, results: [RepResult], checkIns: [WorkoutCheckIn] = [], isOwn: Bool) {
        self.isOwn = isOwn
        analytics = AthleteAnalytics(results: results, profile: profile, checkIns: checkIns)
    }

    var body: some View {
        if analytics.repCount == 0 && analytics.checkIns.isEmpty {
            ContentUnavailableView(
                "No Times Yet",
                systemImage: "chart.xyaxis.line",
                description: Text(isOwn
                    ? "Log times in your workouts and your trends will show up here."
                    : "Trends show up here once this athlete has logged times.")
            )
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Page", selection: $page) {
                        ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    switch page {
                    case .overview:
                        OverviewPage(analytics: analytics, isOwn: isOwn)
                    case .progress:
                        ProgressPage(analytics: analytics)
                    case .pace:
                        PacePage(analytics: analytics, isOwn: isOwn)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .background(Theme.screen)
        }
    }
}

/// A titled card, the building block of every analytics page.
private struct AnalyticsCard<Content: View>: View {
    let title: String
    var footer: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .capsLabel()
            content
            if let footer {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }
}

// MARK: - Overview

private struct OverviewPage: View {
    let analytics: AthleteAnalytics
    let isOwn: Bool

    var body: some View {
        PaceDisciplineCard(recent: analytics.recent, previous: analytics.previous, isOwn: isOwn)

        AnalyticsCard(title: "In the Window by Week", footer: "Share of reps with a goal that landed in the coach's window.") {
            WeeklySharesChart(weeks: analytics.weeklyShares())
        }

        if !analytics.history.bests.isEmpty {
            AnalyticsCard(title: "Training Bests", footer: "Fastest logged practice rep at each distance. Any rep can set a best, but off a PR day it still counts as off pace.") {
                VStack(spacing: 0) {
                    ForEach(Array(analytics.history.bests.enumerated()), id: \.element.distance) { index, best in
                        if index > 0 { Divider() }
                        BestRow(distance: best.distance, entry: best.entry, isNew: analytics.isNewBest(best.entry, at: best.distance))
                    }
                }
            }
        }

        VolumeCard(weeks: analytics.weeklyVolume())

        let checkIns = analytics.recentCheckIns()
        if !checkIns.isEmpty {
            AnalyticsCard(title: "How \(isOwn ? "You've" : "They've") Felt", footer: "From end-of-workout check-ins over the last 4 weeks. Higher feel is better; higher soreness is more sore.") {
                CheckInChart(checkIns: checkIns)
            }
        }
    }
}

/// The headline number: the share of reps in the coach's window over the last four weeks,
/// with ahead, in, and behind as one bar. Ahead counts as missing the window.
private struct PaceDisciplineCard: View {
    let recent: AthleteAnalytics.GoalSummary
    let previous: AthleteAnalytics.GoalSummary
    let isOwn: Bool

    var body: some View {
        AnalyticsCard(title: "Pace Discipline · Last 4 Weeks", footer: footer) {
            if let share = recent.onTargetShare {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(share, format: .percent.precision(.fractionLength(0)))
                        .font(.clock(40))
                    Text("of reps in the window")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                GeometryReader { proxy in
                    let total = CGFloat(max(recent.total, 1))
                    let gap: CGFloat = 2
                    let width = proxy.size.width - gap * 2
                    HStack(spacing: gap) {
                        segment(Theme.rest.opacity(0.55), width: width * CGFloat(recent.ahead) / total)
                        segment(Theme.go, width: width * CGFloat(recent.onTarget) / total)
                        segment(Theme.rest, width: width * CGFloat(recent.behind) / total)
                    }
                }
                .frame(height: 10)
                .clipShape(.capsule)
                .accessibilityHidden(true)

                HStack {
                    count("Ahead", recent.ahead, Theme.rest)
                    Spacer()
                    count("In window", recent.onTarget, Theme.go)
                    Spacer()
                    count("Behind", recent.behind, Theme.rest)
                }
            } else {
                Text("No reps with a goal in the last 4 weeks.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var footer: String? {
        guard let share = recent.onTargetShare else { return nil }
        guard let before = previous.onTargetShare else {
            return "Ahead and behind both miss the window. PR days count anything at or under the goal."
        }
        let change = Int(((share - before) * 100).rounded())
        let beforeText = before.formatted(.percent.precision(.fractionLength(0)))
        switch change {
        case 0: return "Same as the 4 weeks before (\(beforeText))."
        case 1...: return "Up from \(beforeText) the 4 weeks before."
        default: return "Down from \(beforeText) the 4 weeks before."
        }
    }

    private func segment(_ color: Color, width: CGFloat) -> some View {
        Rectangle().fill(color).frame(width: max(width, 0))
    }

    private func count(_ label: String, _ value: Int, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Text("\(value)")
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(color)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct WeeklySharesChart: View {
    let weeks: [AthleteAnalytics.WeekShare]

    var body: some View {
        if weeks.allSatisfy({ $0.summary.total == 0 }) {
            Text("Bars show up once reps with a goal are logged.")
                .foregroundStyle(.secondary)
        } else {
            Chart(weeks) { week in
                let share = week.summary.onTargetShare ?? 0
                BarMark(
                    x: .value("Week", week.weekStart, unit: .weekOfYear),
                    y: .value("In window", share * 100)
                )
                .foregroundStyle(week.id == weeks.last?.id ? Theme.go : Theme.hairline)
                .cornerRadius(3)
                .annotation(position: .top, spacing: 2) {
                    if week.id == weeks.last?.id, week.summary.total > 0 {
                        Text(share, format: .percent.precision(.fractionLength(0)))
                            .font(.caption2.weight(.bold))
                            .monospacedDigit()
                    }
                }
                .accessibilityLabel(week.weekStart.formatted(.dateTime.month(.abbreviated).day()))
                .accessibilityValue(week.summary.total > 0 ? share.formatted(.percent.precision(.fractionLength(0))) : "No reps")
            }
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(values: [0.0, 50.0, 100.0]) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let percent = value.as(Double.self) {
                            Text("\(Int(percent))%")
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .weekOfYear, count: 2)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                }
            }
            .frame(height: 140)
        }
    }
}

private struct BestRow: View {
    let distance: Int
    let entry: AthleteHistory.Entry
    let isNew: Bool

    var body: some View {
        HStack {
            Text("\(distance)m")
                .fontWeight(.medium)
            if isNew {
                Text("New")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Theme.goldText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Theme.gold.opacity(0.2), in: .capsule)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(TimeFormatting.raceTime(entry.seconds, fractionDigits: 2))
                    .monospacedDigit()
                Text(entry.day, format: .dateTime.month(.abbreviated).day().year())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

/// Meters logged per week, with this week's meters, reps, and sessions. Counts every workout
/// with a distance, not just sprints.
private struct VolumeCard: View {
    let weeks: [AthleteAnalytics.WeekVolume]

    var body: some View {
        let thisWeek = weeks.last ?? AthleteAnalytics.WeekVolume(weekStart: .now)
        AnalyticsCard(title: "Workout Volume", footer: "Distance of every logged rep, by week.") {
            HStack(spacing: 0) {
                stat(thisWeek.meters.formatted() + " m", "This week")
                Divider()
                stat("\(thisWeek.reps)", "Reps")
                Divider()
                stat("\(thisWeek.sessions)", "Sessions")
            }
            .frame(height: 48)

            if weeks.contains(where: { $0.meters > 0 }) {
                Chart(weeks) { week in
                    BarMark(
                        x: .value("Week", week.weekStart, unit: .weekOfYear),
                        y: .value("Meters", week.meters)
                    )
                    .foregroundStyle(Theme.blue.opacity(week.id == weeks.last?.id ? 1 : 0.45))
                    .cornerRadius(3)
                    .accessibilityLabel(week.weekStart.formatted(.dateTime.month(.abbreviated).day()))
                    .accessibilityValue("\(week.meters) meters")
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .weekOfYear, count: 2)) { _ in
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                    }
                }
                .frame(height: 120)
            }
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.metric)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// Feel and soreness from each check-in, as two lines.
private struct CheckInChart: View {
    let checkIns: [WorkoutCheckIn]

    var body: some View {
        if !checkIns.hasGone { liveBody }
    }

    @ViewBuilder
    private var liveBody: some View {
        let feel = Double(checkIns.reduce(0) { $0 + $1.feel }) / Double(max(checkIns.count, 1))
        let soreness = Double(checkIns.reduce(0) { $0 + $1.soreness }) / Double(max(checkIns.count, 1))

        HStack(spacing: 16) {
            Label("Feel \(feel.formatted(.number.precision(.fractionLength(1))))", systemImage: "face.smiling")
                .foregroundStyle(Theme.blue)
            Label("Soreness \(soreness.formatted(.number.precision(.fractionLength(1))))", systemImage: "bandage")
                .foregroundStyle(Theme.rest)
        }
        .font(.subheadline.weight(.semibold))
        .monospacedDigit()

        if checkIns.count > 1 {
            Chart {
                ForEach(checkIns) { checkIn in
                    LineMark(x: .value("Day", checkIn.day, unit: .day), y: .value("Score", checkIn.feel), series: .value("Score", "Feel"))
                        .foregroundStyle(Theme.blue)
                    PointMark(x: .value("Day", checkIn.day, unit: .day), y: .value("Score", checkIn.feel))
                        .foregroundStyle(Theme.blue)
                        .symbolSize(30)
                    LineMark(x: .value("Day", checkIn.day, unit: .day), y: .value("Score", checkIn.soreness), series: .value("Score", "Soreness"))
                        .foregroundStyle(Theme.rest)
                    PointMark(x: .value("Day", checkIn.day, unit: .day), y: .value("Score", checkIn.soreness))
                        .foregroundStyle(Theme.rest)
                        .symbolSize(30)
                }
            }
            .chartYScale(domain: 1...10)
            .chartYAxis {
                AxisMarks(values: [1, 5, 10])
            }
            .frame(height: 140)
        }
    }
}

// MARK: - Progress

/// One distance over time: the fastest matching rep in each session, filtered to PR days or
/// one intensity so easier days don't sit beside all-out ones. Below it, the same kind of rep
/// from different workouts, side by side.
private struct ProgressPage: View {
    let analytics: AthleteAnalytics

    @State private var distance: Int?
    @State private var filter = AthleteAnalytics.RepFilter.all

    var body: some View {
        let distances = analytics.distances
        if let selected = distance.flatMap({ distances.contains($0) ? $0 : nil }) ?? distances.first {
            let filters = analytics.filters(at: selected)
            let activeFilter = filters.contains(filter) ? filter : .all
            let points = analytics.progress(at: selected, filter: activeFilter)
            let sessions = analytics.matchingSessions(at: selected, filter: activeFilter)

            ChipRow(items: distances, selected: selected, title: { "\($0)m" }) { distance = $0 }
            ChipRow(items: filters, selected: activeFilter, title: \.title) { filter = $0 }

            AnalyticsCard(title: "\(selected)m · Best Rep per Session", footer: "Faint dots are the other reps those days. Lower is faster.") {
                if let latest = points.last, let first = points.first, points.count > 1 {
                    let change = latest.seconds - first.seconds
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(TimeFormatting.raceTime(latest.seconds, fractionDigits: 2))
                            .font(.clock(36))
                        Text("\(change <= 0 ? "−" : "+")\(TimeFormatting.compactDelta(abs(change)))s since \(first.day.formatted(.dateTime.month(.abbreviated).day()))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                ProgressChart(
                    points: points,
                    otherReps: analytics.reps(at: selected, filter: activeFilter),
                    best: points.min { $0.seconds < $1.seconds }.map { AthleteHistory.Entry(seconds: $0.seconds, day: $0.day) }
                )
                .id("\(selected)-\(activeFilter.title)")
            }

            if !sessions.isEmpty {
                AnalyticsCard(title: "Matching Reps, Any Workout", footer: matchingFooter(sessions)) {
                    MatchingRepsChart(sessions: sessions)
                }
            }
        } else {
            AnalyticsCard(title: "Progress") {
                Text("Progress shows up once reps with a distance are logged.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Which session was tightest, by spread between the fastest and slowest rep.
    private func matchingFooter(_ sessions: [AthleteAnalytics.Session]) -> String {
        // The green band only shows when the coach set a goal for these reps.
        let hasGoal = sessions.contains { session in session.reps.contains { $0.goal != nil } }
        let band = hasGoal ? "The green band is the goal window." : "No goal was set for these reps, so there's no goal window."
        let spreads = sessions.compactMap { session -> (Date, Double)? in
            let times = session.reps.map(\.seconds)
            guard times.count > 1, let low = times.min(), let high = times.max() else { return nil }
            return (session.day, high - low)
        }
        guard let tightest = spreads.min(by: { $0.1 < $1.1 }), spreads.count > 1 else {
            return "Every rep of this kind, whichever workout it came from. \(band)"
        }
        return "\(band) Tightest: \(tightest.0.formatted(.dateTime.month(.abbreviated).day())), with \(TimeFormatting.compactDelta(tightest.1))s between fastest and slowest."
    }
}

/// A row of tappable chips that scrolls sideways.
private struct ChipRow<Item: Hashable>: View {
    let items: [Item]
    let selected: Item
    let title: (Item) -> String
    let onSelect: (Item) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(items, id: \.self) { item in
                    let isSelected = item == selected
                    Button {
                        onSelect(item)
                    } label: {
                        Text(title(item))
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                            .background(isSelected ? Theme.blue : Theme.quietFill, in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .scrollIndicators(.hidden)
    }
}

/// The fastest rep at one distance per session, with the best marked and the session's other
/// reps as faint dots. Touch and drag to read any session's time.
private struct ProgressChart: View {
    let points: [AthleteAnalytics.SessionPoint]
    let otherReps: [AthleteAnalytics.Rep]
    let best: AthleteHistory.Entry?

    @State private var selectedDay: Date?

    private var selected: AthleteAnalytics.SessionPoint? {
        guard let selectedDay else { return nil }
        return points.min { abs($0.day.timeIntervalSince(selectedDay)) < abs($1.day.timeIntervalSince(selectedDay)) }
    }

    /// The y range, padded so the line doesn't touch the edges.
    private var domain: ClosedRange<Double> {
        let times = points.map(\.seconds) + otherReps.map(\.seconds)
        let low = times.min() ?? 0
        let high = times.max() ?? 1
        let pad = max((high - low) * 0.15, 0.2)
        return (low - pad)...(high + pad)
    }

    var body: some View {
        if points.count < 2 {
            Text("Run this in another session to see a trend.")
                .foregroundStyle(.secondary)
        } else {
            Chart {
                ForEach(otherReps) { rep in
                    PointMark(x: .value("Day", rep.day, unit: .day), y: .value("Time", rep.seconds))
                        .foregroundStyle(Theme.blue.opacity(0.22))
                        .symbolSize(18)
                        .accessibilityHidden(true)
                }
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

/// Each matching session as a row of dots on one time axis, with its goal window shaded.
private struct MatchingRepsChart: View {
    let sessions: [AthleteAnalytics.Session]

    var body: some View {
        Chart {
            ForEach(sessions) { session in
                let label = session.day.formatted(.dateTime.month(.abbreviated).day())
                if let goal = session.reps.first(where: { $0.goal != nil })?.goal {
                    RectangleMark(
                        xStart: .value("Window start", goal.low),
                        xEnd: .value("Window end", goal.high),
                        y: .value("Day", label),
                        height: 22
                    )
                    .foregroundStyle(Theme.go.opacity(0.16))
                    .accessibilityHidden(true)
                }
                ForEach(session.reps) { rep in
                    PointMark(x: .value("Time", rep.seconds), y: .value("Day", label))
                        .foregroundStyle(rep.comparison?.color ?? Theme.blue)
                        .symbolSize(60)
                        .accessibilityLabel("\(label), rep \(rep.repNumber)")
                        .accessibilityValue("\(TimeFormatting.entry(rep.seconds))\(rep.comparison.map { ", \($0.label)" } ?? "")")
                }
            }
        }
        .chartXAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel {
                    if let seconds = value.as(Double.self) {
                        Text(TimeFormatting.compact(seconds))
                    }
                }
            }
        }
        .chartXScale(domain: domain)
        .frame(height: CGFloat(sessions.count) * 34 + 30)
    }

    private var domain: ClosedRange<Double> {
        let values = sessions.flatMap { session in
            session.reps.map(\.seconds) + session.reps.compactMap(\.goal).flatMap { [$0.low, $0.high] }
        }
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        let pad = max((high - low) * 0.1, 0.2)
        return (low - pad)...(high + pad)
    }
}

// MARK: - On Pace

/// Every rep against its goal over eight weeks, then each session to tap into.
private struct PacePage: View {
    let analytics: AthleteAnalytics
    let isOwn: Bool

    var body: some View {
        let reps = analytics.paceReps()

        AnalyticsCard(title: "Every Rep vs Its Goal · 8 Weeks", footer: "Each dot is a rep, by how far off the middle of its goal it was. Green is in the window. Above the line is behind pace, below is ahead. Triangles were run in wind or cold.") {
            if reps.isEmpty {
                Text("Reps show up here once \(isOwn ? "you log" : "they log") times on sets with a goal.")
                    .foregroundStyle(.secondary)
            } else {
                PaceScatter(reps: reps)
            }
        }

        let sessions = analytics.sessions
        if !sessions.isEmpty {
            AnalyticsCard(title: "Sessions") {
                VStack(spacing: 0) {
                    ForEach(Array(sessions.prefix(20).enumerated()), id: \.element.id) { index, session in
                        if index > 0 { Divider() }
                        NavigationLink {
                            SessionPaceView(session: session, isOwn: isOwn)
                        } label: {
                            SessionRow(session: session)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

private struct PaceScatter: View {
    let reps: [AthleteAnalytics.Rep]

    /// Clamped so one wild rep doesn't flatten everything else.
    private static let limit = 8.0

    var body: some View {
        Chart {
            RuleMark(y: .value("Goal", 0))
                .foregroundStyle(Theme.go.opacity(0.6))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .annotation(position: .top, alignment: .leading) {
                    Text("goal")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            ForEach(reps) { rep in
                let off = min(max(rep.percentOff ?? 0, -Self.limit), Self.limit)
                PointMark(x: .value("Day", rep.day, unit: .day), y: .value("Off goal", off))
                    .foregroundStyle(rep.comparison?.color ?? Theme.blue)
                    .symbol(rep.hadToughConditions ? BasicChartSymbolShape.triangle : BasicChartSymbolShape.circle)
                    .symbolSize(rep.hadToughConditions ? 40 : 28)
                    .accessibilityLabel("\(rep.day.formatted(.dateTime.month(.abbreviated).day())), \(rep.setSummary)")
                    .accessibilityValue("\(TimeFormatting.entry(rep.seconds)), \(rep.comparison?.label ?? "")")
            }
        }
        .chartYScale(domain: -Self.limit...Self.limit)
        .chartYAxis {
            AxisMarks(values: [-6.0, -3.0, 0.0, 3.0, 6.0]) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let percent = value.as(Double.self) {
                        Text(percent == 0 ? "0" : "\(percent > 0 ? "+" : "−")\(Int(abs(percent)))%")
                    }
                }
            }
        }
        .frame(height: 200)
    }
}

/// A small "windy" or "cold" mark for a session that wasn't run in fair conditions.
private struct ConditionsBadge: View {
    let conditions: RepConditions

    var body: some View {
        Label(conditions.isWindy ? conditions.windText : conditions.temperatureText,
              systemImage: conditions.isWindy ? "wind" : "thermometer.snowflake")
            .labelStyle(.titleAndIcon)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Theme.goldText)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Theme.gold.opacity(0.16), in: .capsule)
            .accessibilityLabel(conditions.noteText ?? "")
    }
}

private struct SessionRow: View {
    let session: AthleteAnalytics.Session

    var body: some View {
        let summary = session.summary
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.title.isEmpty ? "Session" : session.title)
                    .fontWeight(.medium)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(session.day, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                        .foregroundStyle(.secondary)
                    if let tough = session.toughConditions {
                        ConditionsBadge(conditions: tough)
                    }
                }
                .font(.caption)
            }
            Spacer()
            Text("\(summary.onTarget) of \(summary.total) in window")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(summary.onTarget == summary.total ? Theme.go : Color.primary)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 10)
        .contentShape(.rect)
    }
}

/// One session, set by set: each rep as a bar against the goal window, with the spread
/// (slowest minus fastest) and fade (last minus first).
private struct SessionPaceView: View {
    let session: AthleteAnalytics.Session
    let isOwn: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.title)
                        .font(.screenTitle)
                    Text(session.day, format: .dateTime.weekday(.wide).month(.wide).day())
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let tough = session.toughConditions, let note = tough.noteText {
                        Label(note, systemImage: tough.isWindy ? "wind" : "thermometer.snowflake")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.goldText)
                            .padding(.top, 4)
                        Text("Times in wind or cold aren't a fair comparison with a calm, warm day.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(session.sets, id: \.first?.setID) { reps in
                    SetPaceCard(reps: reps, isOwn: isOwn)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .background(Theme.screen)
        .navigationTitle("On Pace")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SetPaceCard: View {
    let reps: [AthleteAnalytics.Rep]
    let isOwn: Bool

    var body: some View {
        let goal = reps.first?.goal
        AnalyticsCard(title: reps.first?.setSummary ?? "Set", footer: footer) {
            if let goal {
                Text("Goal \(goal.text)\(goal.isPRDay ? " · PR day" : "")")
                    .font(.subheadline.weight(.semibold))
            }
            Chart {
                ForEach(reps) { rep in
                    if let goal {
                        RectangleMark(
                            xStart: .value("Window start", goal.low),
                            xEnd: .value("Window end", goal.high),
                            y: .value("Rep", "Rep \(rep.repNumber)"),
                            height: 26
                        )
                        .foregroundStyle(Theme.go.opacity(0.16))
                        .accessibilityHidden(true)
                    }
                    BarMark(
                        xStart: .value("Start", domain.lowerBound),
                        xEnd: .value("Time", rep.seconds),
                        y: .value("Rep", "Rep \(rep.repNumber)")
                    )
                    .foregroundStyle(rep.comparison?.color ?? Theme.blue)
                    .cornerRadius(4)
                    .annotation(position: .trailing, spacing: 4) {
                        HStack(spacing: 3) {
                            Text(TimeFormatting.entry(rep.seconds))
                                .font(.caption.weight(.bold))
                                .monospacedDigit()
                            if let conditions = rep.conditions, conditions.isNotable {
                                Image(systemName: conditions.isWindy ? "wind" : "thermometer.snowflake")
                                    .font(.caption2)
                                    .foregroundStyle(Theme.goldText)
                            }
                        }
                    }
                    .accessibilityValue("\(TimeFormatting.entry(rep.seconds))\(rep.comparison.map { ", \($0.label)" } ?? "")")
                }
            }
            .chartXScale(domain: domain)
            .chartXAxis {
                AxisMarks { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let seconds = value.as(Double.self) {
                            Text(TimeFormatting.compact(seconds))
                        }
                    }
                }
            }
            .frame(height: CGFloat(reps.count) * 30 + 30)
        }
    }

    private var domain: ClosedRange<Double> {
        let values = reps.map(\.seconds) + (reps.first?.goal.map { [$0.low, $0.high] } ?? [])
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        let pad = max((high - low) * 0.25, 0.3)
        return (low - pad)...(high + pad)
    }

    /// Spread and fade in plain numbers, with a nudge toward even pacing.
    private var footer: String? {
        guard reps.count > 1, let first = reps.first, let last = reps.last,
              let fastest = reps.map(\.seconds).min(), let slowest = reps.map(\.seconds).max() else { return nil }
        let spread = slowest - fastest
        let fade = last.seconds - first.seconds
        var text = "Spread \(TimeFormatting.compactDelta(spread))s · fade \(fade >= 0 ? "+" : "−")\(TimeFormatting.compactDelta(abs(fade)))s."
        if case .faster? = first.comparison, case .slower? = last.comparison {
            text += " Rep 1 was ahead of the window and the last rep fell behind. An even first rep usually protects the last one."
        } else if reps.allSatisfy({ $0.comparison == .onTarget }) {
            text += " Every rep in the window."
        }
        return text
    }
}

#Preview("Athlete") {
    AnalyticsView()
        .modelContainer(SampleData.previewContainer)
}

#Preview("Coach") {
    CoachAnalyticsView()
        .modelContainer(SampleData.previewContainer)
        .environment(ChatStore.preview())
        .environment(AuthModel())
}
