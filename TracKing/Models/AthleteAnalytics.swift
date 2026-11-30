import Foundation

/// Trends from one athlete's logged times: how they've run at each distance over time,
/// their training bests, and how their reps compared to the coach's goals.
struct AthleteAnalytics {
    /// The fastest rep at a distance in one session.
    struct SessionPoint: Identifiable {
        let day: Date
        let seconds: Double
        var id: Date { day }
    }

    /// How many reps came in faster than, on, or slower than the coach's goal.
    struct GoalSummary {
        var faster = 0
        var onTarget = 0
        var slower = 0

        var total: Int { faster + onTarget + slower }

        mutating func add(_ comparison: GoalComparison) {
            switch comparison {
            case .faster: faster += 1
            case .onTarget: onTarget += 1
            case .slower: slower += 1
            }
        }
    }

    /// A best set this recently is marked as new.
    static let newBestWindow: TimeInterval = 14 * 24 * 60 * 60

    let history: AthleteHistory
    let goals: GoalSummary
    let repCount: Int
    private let pointsByDistance: [Int: [SessionPoint]]

    init(results: [RepResult], profile: AthleteProfile, calendar: Calendar = .current) {
        let mine = results.filter { $0.athleteID == profile.athleteID }
        history = AthleteHistory(results: mine, athleteID: profile.athleteID)
        repCount = mine.count

        var goals = GoalSummary()
        var fastestByDay: [Int: [Date: Double]] = [:]
        for result in mine {
            guard let workoutSet = result.set else { continue }
            if let target = profile.bestMatch(in: workoutSet.targets, groupID: \.groupID) {
                goals.add(target.compare(result.seconds))
            }
            guard let distance = workoutSet.distanceMeters, let date = workoutSet.unit?.workout?.date else { continue }
            let day = calendar.startOfDay(for: date)
            fastestByDay[distance, default: [:]][day] = min(result.seconds, fastestByDay[distance]?[day] ?? .infinity)
        }
        self.goals = goals
        pointsByDistance = fastestByDay.mapValues { days in
            days.map { SessionPoint(day: $0.key, seconds: $0.value) }.sorted { $0.day < $1.day }
        }
    }

    /// Distances with at least one logged time, shortest first.
    var distances: [Int] { pointsByDistance.keys.sorted() }

    /// The fastest rep at `distance` in each session, oldest first.
    func progress(at distance: Int) -> [SessionPoint] {
        pointsByDistance[distance] ?? []
    }

    /// Whether the best at `distance` was set recently and beat a time from an earlier
    /// session. A first-ever time at a distance isn't called new, since it beat nothing.
    func isNewBest(_ entry: AthleteHistory.Entry, at distance: Int, now: Date = .now) -> Bool {
        guard now.timeIntervalSince(entry.day) < Self.newBestWindow else { return false }
        return progress(at: distance).contains { $0.day < Calendar.current.startOfDay(for: entry.day) }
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
