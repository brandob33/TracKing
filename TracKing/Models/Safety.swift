import Foundation

// Youth safety: who counts as a minor, the team's level, and the messaging rules that follow.
//
// The rules follow the U.S. Center for SafeSport's MAAPP and the NFHS's guidance for high
// school coaches: no private one-on-one messages between a coach and a minor (every athlete
// chat includes at least two coaches), messages only between 5 AM and 9 PM, a parent can turn
// off coach messages to their athlete, and messages are kept on record instead of deleted.

/// What kind of team this is, picked when the team is made. High school teams get every
/// protection for every athlete. College and personal training teams are meant for adults, so
/// the protections apply only to athletes under 18.
enum TeamLevel: String, CaseIterable, Identifiable, Codable {
    case highSchool
    case college
    case personal

    var id: Self { self }

    var title: String {
        switch self {
        case .highSchool: "High School"
        case .college: "College"
        case .personal: "Personal Training"
        }
    }

    var detail: String {
        switch self {
        case .highSchool: "Every athlete gets youth protections: athletes always message at least two coaches, and messages are sent only from 5 AM to 9 PM."
        case .college: "For adult athletes. Athletes under 18 still get youth protections."
        case .personal: "Private or small-group coaching. Athletes under 18 still get youth protections."
        }
    }

    var systemImage: String {
        switch self {
        case .highSchool: "building.columns"
        case .college: "graduationcap"
        case .personal: "figure.run.circle"
        }
    }

    /// Whether every athlete on the team gets youth protections, whatever their age.
    var protectsEveryAthlete: Bool { self == .highSchool }
}

/// A birthday, saved as year, month, and day (no time zone). Ages are worked out from it the
/// same way the security rules do.
struct BirthDate: Equatable, Codable {
    var year: Int
    var month: Int
    var day: Int

    static let minimumAge = 13
    static let adultAge = 18

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// From a date picked on this phone, in this phone's calendar.
    init(_ date: Date, calendar: Calendar = .current) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 2000, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    /// The person's age in whole years on a day.
    func age(on date: Date = .now, calendar: Calendar = .current) -> Int {
        let today = calendar.dateComponents([.year, .month, .day], from: date)
        var age = (today.year ?? year) - year
        if (today.month ?? 1, today.day ?? 1) < (month, day) { age -= 1 }
        return age
    }

    func isAtLeast(_ years: Int, on date: Date = .now) -> Bool { age(on: date) >= years }

    var isTooYoung: Bool { !isAtLeast(Self.minimumAge) }
    var isMinor: Bool { !isAtLeast(Self.adultAge) }
    var isAdult: Bool { isAtLeast(Self.adultAge) }

    /// The day they turn 18, as "YYYY-MM-DD". Saved on an athlete's team member document, so
    /// coaches' phones know who gets youth protections without seeing the birthday itself.
    var adultOn: String {
        String(format: "%04d-%02d-%02d", year + Self.adultAge, month, day)
    }

    /// The latest birthday someone can pick to be at least this old today. Later days are
    /// grayed out in the date picker.
    static func latest(forAge years: Int, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .year, value: -years, to: calendar.startOfDay(for: .now)) ?? .now
    }

    /// The oldest birthday offered.
    static var earliest: Date {
        Calendar.current.date(byAdding: .year, value: -100, to: .now) ?? .distantPast
    }

    /// Who gets youth protections, from the "YYYY-MM-DD" day they turn 18 (today's date in the
    /// same form sorts before it while they're under 18).
    static func isMinor(adultOn: String?, on date: Date = .now, calendar: Calendar = .current) -> Bool? {
        guard let adultOn else { return nil }
        let today = calendar.dateComponents([.year, .month, .day], from: date)
        let todayString = String(format: "%04d-%02d-%02d", today.year ?? 0, today.month ?? 0, today.day ?? 0)
        return todayString < adultOn
    }
}

/// Messages to or from athletes with youth protections go out only between 5 AM and 9 PM.
enum QuietHours {
    static let opens = 5
    static let closes = 21

    static func isOpen(at date: Date = .now, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: date)
        return hour >= opens && hour < closes
    }

    /// When messages open again: the next 5 AM.
    static func nextOpening(after date: Date = .now, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: date)
        let opening = calendar.date(byAdding: .hour, value: opens, to: today) ?? date
        return opening > date ? opening : (calendar.date(byAdding: .day, value: 1, to: opening) ?? date)
    }

    /// "5 AM to 9 PM", in this phone's format.
    static var window: String {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: .now)
        let style = Date.FormatStyle.dateTime.hour()
        let start = calendar.date(byAdding: .hour, value: opens, to: day) ?? day
        let end = calendar.date(byAdding: .hour, value: closes, to: day) ?? day
        return "\(start.formatted(style)) to \(end.formatted(style))"
    }
}

/// What works differently for athletes under 18, shown at sign-up behind an info button.
enum YouthProtections {
    static let items: [(systemImage: String, title: String, detail: String)] = [
        ("person.2.fill", "No one-on-one messages with a coach", "Messages to coaches go to a chat with at least two of your coaches. You can add a parent too."),
        ("clock", "Messages from 5 AM to 9 PM", "Messages sent after 9 PM wait until 5 AM to go out. Coaches can mark something urgent, like a change to the bus time."),
        ("figure.and.child.holdinghands", "Parent accounts", "You can invite a parent or guardian to see your workouts, times, and team announcements. They can't change anything, and they don't see your notes to your coach."),
        ("hand.raised.fill", "Parents can turn off coach messages", "A parent can stop coach messages to you. Team announcements still come through."),
        ("archivebox.fill", "Messages are kept on record", "Removed messages stay on record, so your school or club can review them if needed."),
    ]
}
