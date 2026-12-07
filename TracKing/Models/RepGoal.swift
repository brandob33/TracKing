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
/// - A set with only an intensity % has no goal time: effort % isn't the same as time %, so
///   the app doesn't guess one. Only goals the coach writes are used.
/// - Faster than the window is off pace, the same as slower, unless the coach made the set a
///   PR day. A rep can still be the athlete's best on any day; it's just not on target.
struct RepGoal: Hashable {
    /// The fastest time that's still on target.
    var low: Double
    /// The slowest time that's still on target.
    var high: Double
    /// What the athlete sees, e.g. "17–18" or "17.5".
    var text: String
    /// Pace per 100m in seconds, when the coach gave one.
    var pacePer100: Double?
    /// The coach wants all-out reps: faster than the goal is good, not off pace.
    var isPRDay = false

    /// The window either side of a single goal when the coach doesn't set one.
    static let defaultWindow = 0.2

    init(low: Double, high: Double, text: String, pacePer100: Double? = nil, isPRDay: Bool = false) {
        self.low = low
        self.high = high
        self.text = text
        self.pacePer100 = pacePer100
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
    /// This athlete's goal for the set: the coach's goal for their group, or `nil` if the coach
    /// didn't set one.
    func goal(for profile: AthleteProfile) -> RepGoal? {
        profile.bestMatch(in: targets, groupID: \.groupID).map { RepGoal(target: $0, isPRDay: isPRDay) }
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
