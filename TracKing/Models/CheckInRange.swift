import Foundation

/// The check-in scores a coach wants to hear about: feeling low, or very sore. Set per coach on
/// this phone; the defaults flag feel 3 or lower and soreness 7 or higher.
struct CheckInRange: Equatable {
    /// Feel at or below this is flagged.
    var lowFeel: Int
    /// Soreness at or above this is flagged.
    var highSoreness: Int

    static let standard = CheckInRange(lowFeel: 3, highSoreness: 7)
    static let lowFeelKey = "CheckInFlagLowFeel"
    static let highSorenessKey = "CheckInFlagHighSoreness"
    /// How far back the check-ins page looks for each athlete's latest check-in.
    static let recentDays = 7

    func isLowFeel(_ checkIn: WorkoutCheckIn) -> Bool { checkIn.feel <= lowFeel }
    func isHighSoreness(_ checkIn: WorkoutCheckIn) -> Bool { checkIn.soreness >= highSoreness }

    func isFlagged(_ checkIn: WorkoutCheckIn) -> Bool {
        isLowFeel(checkIn) || isHighSoreness(checkIn)
    }

    /// e.g. "Feel 3 or lower, soreness 7 or higher"
    var summary: String {
        "Feel \(lowFeel) or lower, soreness \(highSoreness) or higher"
    }

    /// Each athlete's most recent check-in from the last `days` days.
    static func latest(_ checkIns: [WorkoutCheckIn], days: Int = recentDays, now: Date = .now, calendar: Calendar = .current) -> [String: WorkoutCheckIn] {
        let start = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now)) ?? now
        var latest: [String: WorkoutCheckIn] = [:]
        for checkIn in checkIns where checkIn.day >= start {
            if let current = latest[checkIn.athleteID], current.day > checkIn.day { continue }
            latest[checkIn.athleteID] = checkIn
        }
        return latest
    }
}
