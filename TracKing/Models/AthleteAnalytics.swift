import Foundation

/// Trends from one athlete's logged times: how often they hit the coach's window, how they've
/// run at each distance over time, their training bests, their volume, and how they've felt.
///
/// "On target" follows `RepGoal`: ahead of the window counts as off pace, the same as behind,
/// unless the set was a PR day.
struct AthleteAnalytics {
    /// One logged rep with everything the charts need.
    struct Rep: Identifiable {
        let id: String
        let day: Date
        let workoutID: String
        let workoutTitle: String
        let setID: String
        /// e.g. "SS · 3 × 150m · 90%"
        let setSummary: String
        let distance: Int?
        let intensity: Int?
        let isPRDay: Bool
        let repNumber: Int
        /// Sorts reps in the order they were run in the session.
        let order: Int
        let seconds: Double
        let goal: RepGoal?
        let comparison: GoalComparison?
        let timingMethod: TimingMethod?
        /// The weather when it was run, if the phone that timed it had it.
        let conditions: RepConditions?

        /// Windy or very cold: worth a mark, since the time may not be a fair comparison.
        var hadToughConditions: Bool {
            conditions?.isNotable ?? false
        }

        /// How far off the middle of the goal, as a percent of it: +2 is 2% slower, −2 is 2%
        /// faster. Percent so a 60m and a 300m share one scale.
        var percentOff: Double? {
            guard let goal else { return nil }
            let middle = (goal.low + goal.high) / 2
            return middle > 0 ? (seconds - middle) / middle * 100 : nil
        }
    }

    /// The fastest rep at a distance in one session.
    struct SessionPoint: Identifiable {
        let day: Date
        let seconds: Double
        var id: Date { day }
    }

    /// How many reps with a goal came in ahead of, in, or behind the window.
    struct GoalSummary {
        var ahead = 0
        var onTarget = 0
        var behind = 0

        var total: Int { ahead + onTarget + behind }

        /// The share of reps in the window, 0...1, or `nil` with no reps to count.
        var onTargetShare: Double? {
            total > 0 ? Double(onTarget) / Double(total) : nil
        }

        mutating func add(_ comparison: GoalComparison) {
            switch comparison {
            case .faster: ahead += 1
            case .onTarget: onTarget += 1
            case .slower: behind += 1
            }
        }
    }

    /// One week's in-window share, for the weekly bars.
    struct WeekShare: Identifiable {
        let weekStart: Date
        let summary: GoalSummary
        var id: Date { weekStart }
    }

    /// One session's reps against their goals, for the On Pace list and drill-down.
    struct Session: Identifiable {
        let workoutID: String
        let day: Date
        let title: String
        let reps: [Rep]
        var id: String { workoutID }

        var summary: GoalSummary {
            var summary = GoalSummary()
            reps.compactMap(\.comparison).forEach { summary.add($0) }
            return summary
        }

        /// The roughest weather of the session when it was windy or very cold, else `nil`.
        var toughConditions: RepConditions? {
            reps.compactMap(\.conditions)
                .filter(\.isNotable)
                .max { ($0.windSpeedMps, -$0.temperatureC) < ($1.windSpeedMps, -$1.temperatureC) }
        }

        /// The session's reps grouped by set, in the order they were run.
        var sets: [[Rep]] {
            var order: [String] = []
            var bySet: [String: [Rep]] = [:]
            for rep in reps.sorted(by: { $0.order < $1.order }) {
                if bySet[rep.setID] == nil { order.append(rep.setID) }
                bySet[rep.setID, default: []].append(rep)
            }
            return order.compactMap { bySet[$0] }
        }
    }

    /// Meters and reps logged in one week.
    struct WeekVolume: Identifiable {
        let weekStart: Date
        var meters = 0
        var reps = 0
        var sessions = 0
        var id: Date { weekStart }
    }

    /// A best set this recently is marked as new.
    static let newBestWindow: TimeInterval = 14 * 24 * 60 * 60
    /// The pace discipline score looks at this many days, and compares with the same span before.
    static let recentDays = 28

    let history: AthleteHistory
    let reps: [Rep]
    let checkIns: [WorkoutCheckIn]
    let repCount: Int
    private let calendar: Calendar
    private let now: Date
    private let pointsByDistance: [Int: [SessionPoint]]

    init(results: [RepResult], profile: AthleteProfile, checkIns: [WorkoutCheckIn] = [], now: Date = .now, calendar: Calendar = .current) {
        let mine = results.filter { $0.athleteID == profile.athleteID }
        let history = AthleteHistory(results: mine, athleteID: profile.athleteID)
        self.history = history
        self.calendar = calendar
        self.now = now
        repCount = mine.count
        self.checkIns = checkIns
            .filter { $0.athleteID == profile.athleteID }
            .sorted { $0.day < $1.day }

        var reps: [Rep] = []
        var fastestByDay: [Int: [Date: Double]] = [:]
        // Goals depend only on the set, so work each out once.
        var goals: [String: RepGoal?] = [:]
        for result in mine {
            guard let workoutSet = result.set, let unit = workoutSet.unit, let workout = unit.workout else { continue }
            let goal: RepGoal?
            if let cached = goals[workoutSet.syncID] {
                goal = cached
            } else {
                goal = workoutSet.goal(for: profile)
                goals[workoutSet.syncID] = goal
            }
            let day = calendar.startOfDay(for: workout.date)
            reps.append(Rep(
                id: "\(workoutSet.syncID)_\(result.repNumber)",
                day: day,
                workoutID: workout.syncID,
                workoutTitle: workout.title,
                setID: workoutSet.syncID,
                setSummary: workoutSet.summary,
                distance: workoutSet.distanceMeters,
                intensity: workoutSet.intensityPercent,
                isPRDay: workoutSet.isPRDay,
                repNumber: result.repNumber,
                order: unit.order * 10_000 + workoutSet.order * 100 + result.repNumber,
                seconds: result.seconds,
                goal: goal,
                comparison: goal?.compare(result.seconds),
                timingMethod: result.timingMethod,
                conditions: result.conditions
            ))
            if let distance = workoutSet.distanceMeters {
                fastestByDay[distance, default: [:]][day] = min(result.seconds, fastestByDay[distance]?[day] ?? .infinity)
            }
        }
        self.reps = reps.sorted { ($0.day, $0.order) < ($1.day, $1.order) }
        pointsByDistance = fastestByDay.mapValues { days in
            days.map { SessionPoint(day: $0.key, seconds: $0.value) }.sorted { $0.day < $1.day }
        }
    }

    // MARK: Pace

    /// Every rep with a goal, ever.
    var goals: GoalSummary {
        summary(of: reps)
    }

    /// The last four weeks.
    var recent: GoalSummary {
        summary(of: reps.filter { $0.day >= daysAgo(Self.recentDays) })
    }

    /// The four weeks before that, to compare with.
    var previous: GoalSummary {
        summary(of: reps.filter { $0.day >= daysAgo(Self.recentDays * 2) && $0.day < daysAgo(Self.recentDays) })
    }

    /// In-window share for each of the last `count` weeks, oldest first. Weeks with no goal reps
    /// are left in, empty, so the bars line up with the calendar.
    func weeklyShares(count: Int = 8) -> [WeekShare] {
        let thisWeek = weekStart(of: now)
        return (0..<count).reversed().compactMap { offset in
            guard let start = calendar.date(byAdding: .weekOfYear, value: -offset, to: thisWeek),
                  let end = calendar.date(byAdding: .weekOfYear, value: 1, to: start) else { return nil }
            return WeekShare(weekStart: start, summary: summary(of: reps.filter { $0.day >= start && $0.day < end }))
        }
    }

    /// Reps with a goal from the last `weeks` weeks, for the On Pace scatter.
    func paceReps(weeks: Int = 8) -> [Rep] {
        let cutoff = calendar.date(byAdding: .weekOfYear, value: -weeks, to: now) ?? now
        return reps.filter { $0.day >= cutoff && $0.percentOff != nil }
    }

    /// Sessions with at least one rep against a goal, newest first.
    var sessions: [Session] {
        Dictionary(grouping: reps.filter { $0.goal != nil }, by: \.workoutID)
            .compactMap { workoutID, reps -> Session? in
                guard let first = reps.first else { return nil }
                return Session(workoutID: workoutID, day: first.day, title: first.workoutTitle, reps: reps)
            }
            .sorted { $0.day > $1.day }
    }

    // MARK: Progress

    /// Distances with at least one logged time, shortest first.
    var distances: [Int] { pointsByDistance.keys.sorted() }

    /// The fastest rep at `distance` in each session, oldest first.
    func progress(at distance: Int) -> [SessionPoint] {
        pointsByDistance[distance] ?? []
    }

    /// Which reps a Progress chart shows: every rep, only PR days, or one intensity.
    enum RepFilter: Hashable {
        case all
        case prDays
        case intensity(Int)

        var title: String {
            switch self {
            case .all: "All Reps"
            case .prDays: "PR Days"
            case .intensity(let percent): "\(percent)%"
            }
        }

        func includes(_ rep: Rep) -> Bool {
            switch self {
            case .all: true
            case .prDays: rep.isPRDay
            case .intensity(let percent): rep.intensity == percent
            }
        }
    }

    /// The filters that have reps at `distance`: all, PR days if any, then each intensity.
    func filters(at distance: Int) -> [RepFilter] {
        let atDistance = reps.filter { $0.distance == distance }
        var filters: [RepFilter] = [.all]
        if atDistance.contains(where: \.isPRDay) {
            filters.append(.prDays)
        }
        let intensities = Set(atDistance.compactMap(\.intensity)).sorted(by: >)
        filters += intensities.map { RepFilter.intensity($0) }
        return filters
    }

    /// The fastest matching rep at `distance` in each session, oldest first. Matching by
    /// distance and intensity lines up the same kind of rep from different workouts.
    func progress(at distance: Int, filter: RepFilter) -> [SessionPoint] {
        guard filter != .all else { return progress(at: distance) }
        var fastest: [Date: Double] = [:]
        for rep in reps where rep.distance == distance && filter.includes(rep) {
            fastest[rep.day] = min(rep.seconds, fastest[rep.day] ?? .infinity)
        }
        return fastest.map { SessionPoint(day: $0.key, seconds: $0.value) }.sorted { $0.day < $1.day }
    }

    /// Every matching rep at `distance`, for the faint dots behind the progress line.
    func reps(at distance: Int, filter: RepFilter) -> [Rep] {
        reps.filter { $0.distance == distance && filter.includes($0) }
    }

    /// Sessions with matching reps at `distance`, newest first, for comparing them side by side.
    func matchingSessions(at distance: Int, filter: RepFilter, limit: Int = 4) -> [Session] {
        let matching = reps(at: distance, filter: filter)
        let sessions = Dictionary(grouping: matching, by: \.workoutID)
            .compactMap { workoutID, reps -> Session? in
                guard let first = reps.first else { return nil }
                return Session(workoutID: workoutID, day: first.day, title: first.workoutTitle, reps: reps)
            }
            .sorted { $0.day > $1.day }
        return Array(sessions.prefix(limit))
    }

    /// Whether the best at `distance` was set recently and beat a time from an earlier
    /// session. A first-ever time at a distance isn't called new, since it beat nothing.
    func isNewBest(_ entry: AthleteHistory.Entry, at distance: Int, now: Date = .now) -> Bool {
        guard now.timeIntervalSince(entry.day) < Self.newBestWindow else { return false }
        return progress(at: distance).contains { $0.day < Calendar.current.startOfDay(for: entry.day) }
    }

    // MARK: Volume and how they felt

    /// Meters and reps logged in each of the last `count` weeks, oldest first.
    func weeklyVolume(count: Int = 8) -> [WeekVolume] {
        let thisWeek = weekStart(of: now)
        return (0..<count).reversed().compactMap { offset in
            guard let start = calendar.date(byAdding: .weekOfYear, value: -offset, to: thisWeek),
                  let end = calendar.date(byAdding: .weekOfYear, value: 1, to: start) else { return nil }
            let week = reps.filter { $0.day >= start && $0.day < end }
            return WeekVolume(
                weekStart: start,
                meters: week.reduce(0) { $0 + ($1.distance ?? 0) },
                reps: week.count,
                sessions: Set(week.map(\.workoutID)).count
            )
        }
    }

    /// Check-ins from the last `days` days, oldest first.
    func recentCheckIns(days: Int = 28) -> [WorkoutCheckIn] {
        checkIns.filter { $0.day >= daysAgo(days) }
    }

    // MARK: Helpers

    private func summary(of reps: [Rep]) -> GoalSummary {
        var summary = GoalSummary()
        reps.compactMap(\.comparison).forEach { summary.add($0) }
        return summary
    }

    private func daysAgo(_ days: Int) -> Date {
        calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now)) ?? now
    }

    private func weekStart(of date: Date) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }
}

/// Athletes ranked by their fastest logged time at one distance.
enum Leaderboard {
    struct Row: Identifiable {
        let athlete: Athlete
        let best: AthleteHistory.Entry
        var id: String { athlete.athleteID }
    }

    static func rows(at distance: Int, athletes: [Athlete], results: [RepResult]) -> [Row] {
        let byAthlete = Dictionary(grouping: results, by: \.athleteID)
        return athletes
            .compactMap { athlete in
                let history = AthleteHistory(results: byAthlete[athlete.athleteID] ?? [], athleteID: athlete.athleteID)
                return history.bests.first { $0.distance == distance }.map { Row(athlete: athlete, best: $0.entry) }
            }
            .sorted { $0.best.seconds < $1.best.seconds }
    }

    /// Every distance anyone on the team has logged, shortest first.
    static func distances(in results: [RepResult]) -> [Int] {
        Set(results.compactMap { $0.set?.distanceMeters }).sorted()
    }
}
