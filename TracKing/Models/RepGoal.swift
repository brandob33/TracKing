import Foundation

/// The goal one athlete's rep is checked against, and the window of times that counts as on
/// target. Every screen that colors a time against a goal goes through this, so the rules live
/// in one place:
///
/// - A range like "17–18" counts everything through the end of the top second: 17.00 to 18.99.
///   (A top end with tenths, like 18.5, counts through 18.59.)
/// - A single goal like "17.5" counts within 0.2 seconds either way: 17.30 to 17.70.
/// - The coach can set their own window on a goal (`GroupTarget.windowSeconds`), which replaces
///   both rules: that many seconds either side of the goal or range.
/// - With only an intensity %, the goal is that % of the athlete's fastest practice rep at the
///   distance, from before that day. No practice time there yet means no goal.
/// - Faster than the window is off pace, the same as slower, unless the coach made the set a
///   PR day. A rep can still be the athlete's best on any day; it's just not on target.
struct RepGoal: Hashable {
    /// The fastest time that's still on target.
    var low: Double
    /// The slowest time that's still on target.
    var high: Double
    /// What the athlete sees, e.g. "17–18", "17.5", or "~17.6" for an estimate.
    var text: String
    /// Pace per 100m in seconds, when the coach gave one.
    var pacePer100: Double?
    /// Worked out from an intensity % and a practice best rather than set by the coach.
    var isEstimated = false
    /// The coach wants all-out reps: faster than the goal is good, not off pace.
    var isPRDay = false

    /// The window either side of a single goal when the coach doesn't set one.
    static let defaultWindow = 0.2

    init(low: Double, high: Double, text: String, pacePer100: Double? = nil, isEstimated: Bool = false, isPRDay: Bool = false) {
        self.low = low
        self.high = high
        self.text = text
        self.pacePer100 = pacePer100
        self.isEstimated = isEstimated
        self.isPRDay = isPRDay
    }

    /// A goal the coach wrote on the set.
    init(target: GroupTarget, isPRDay: Bool = false) {
        let coachWindow = target.windowSeconds.flatMap { $0 >= 0 ? $0 : nil }
        if let top = target.goalMaxSeconds, top > target.goalSeconds {
            if let coachWindow {
                low = target.goalSeconds - coachWindow
                high = top + coachWindow
            } else {
                low = target.goalSeconds
                high = Self.endOfLastDigit(top)
            }
        } else {
            let window = coachWindow ?? Self.defaultWindow
            low = target.goalSeconds - window
            high = target.goalSeconds + window
        }
        text = target.goalText
        pacePer100 = target.pacePer100
        isEstimated = false
        self.isPRDay = isPRDay
    }

    /// A goal worked out from an intensity %: e.g. 90% of a 16.0 practice best is 17.8.
    init(practiceBest: Double, percent: Int, isPRDay: Bool = false) {
        let goal = ((practiceBest / (Double(percent) / 100)) * 10).rounded() / 10
        low = goal - Self.defaultWindow
        high = goal + Self.defaultWindow
        text = "~" + TimeFormatting.entry(goal)
        pacePer100 = nil
        isEstimated = true
        self.isPRDay = isPRDay
    }

    /// How a logged time compares. Times are compared to the hundredth, the way they're saved.
    func compare(_ seconds: Double) -> GoalComparison {
        let time = Self.hundredths(seconds)
        let low = Self.hundredths(self.low)
        let high = Self.hundredths(self.high)
        if time < low {
            return isPRDay ? .onTarget : .faster(by: low - time)
        }
        if time > high {
            return .slower(by: time - high)
        }
        return .onTarget
    }

    /// The last hundredth inside the top of a range: 18 → 18.99, 18.5 → 18.59.
    private static func endOfLastDigit(_ seconds: Double) -> Double {
        let tenths = (seconds * 10).rounded()
        return tenths.truncatingRemainder(dividingBy: 10) == 0 ? seconds + 0.99 : seconds + 0.09
    }

    private static func hundredths(_ seconds: Double) -> Double {
        (seconds * 100).rounded() / 100
    }
}

extension WorkoutSet {
    /// This athlete's goal for the set: the coach's goal for their group if there is one,
    /// otherwise an estimate from the intensity % and their practice best (when `history` is
    /// given and the coach hasn't turned estimates off). `nil` means the rep has no goal.
    func goal(for profile: AthleteProfile, history: AthleteHistory? = nil) -> RepGoal? {
        if let target = profile.bestMatch(in: targets, groupID: \.groupID) {
            return RepGoal(target: target, isPRDay: isPRDay)
        }
        return estimatedGoal(history: history)
    }

    /// The goal from the intensity % and the athlete's fastest practice rep at this distance
    /// from before this session, or `nil` if any of those is missing.
    func estimatedGoal(history: AthleteHistory?) -> RepGoal? {
        guard !noEstimatedGoals,
              let history,
              let percent = intensityPercent, (1...100).contains(percent),
              let distance = distanceMeters,
              let day = unit?.workout?.date,
              let best = history.best(at: distance, before: day)
        else { return nil }
        return RepGoal(practiceBest: best, percent: percent, isPRDay: isPRDay)
    }
}

extension GoalComparison {
    /// Whether the time landed in the coach's window (or anywhere at or under it on a PR day).
    var isOnTarget: Bool { self == .onTarget }
}

/// How a time was taken, so hand-typed and stopwatch times can be told apart.
enum TimingMethod: String, Codable, CaseIterable {
    /// A coach timed it on the Track Board or in Focus.
    case coachStopwatch
    /// The athlete timed themselves with GO and Finish on their phone.
    case selfTimed
    /// Typed in by hand, by the coach or the athlete.
    case typed

    var label: String {
        switch self {
        case .coachStopwatch: "Coach stopwatch"
        case .selfTimed: "Self-timed"
        case .typed: "Typed in"
        }
    }

    var systemImage: String {
        switch self {
        case .coachStopwatch: "stopwatch"
        case .selfTimed: "figure.run"
        case .typed: "keyboard"
        }
    }
}
