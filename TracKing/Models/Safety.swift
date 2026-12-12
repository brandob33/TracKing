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

/// Ages from a birth year. With only the year, someone's exact age isn't known, so each check
/// leans toward safety: someone counts as under 18 through the whole year they turn 18.
enum BirthYear {
    static let minimumAge = 13
    static let adultAge = 18

    static var currentYear: Int { Calendar.current.component(.year, from: .now) }

    /// The years offered at sign-up, newest first.
    static var choices: [Int] {
        Array((currentYear - 100)...(currentYear - 5)).reversed()
    }

    /// Too young for TracKing: under 13 all year.
    static func isTooYoung(_ year: Int) -> Bool {
        currentYear - year < minimumAge
    }

    /// Could be under 18 at some point this year, so youth protections apply.
    static func isMinor(_ year: Int) -> Bool {
        currentYear - year <= adultAge
    }

    /// Turns 18 or older this year. Coach and parent accounts need this.
    static func isAdult(_ year: Int) -> Bool {
        currentYear - year >= adultAge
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
        ("clock", "Messages from 5 AM to 9 PM", "Chats with athletes under 18 are open from 5 AM to 9 PM. Team announcements can still be read any time."),
        ("figure.and.child.holdinghands", "Parent accounts", "You can invite a parent or guardian to see your workouts, times, and team announcements. They can't change anything."),
        ("hand.raised.fill", "Parents can turn off coach messages", "A parent can stop coach messages to you. Team announcements still come through."),
        ("archivebox.fill", "Messages are kept on record", "Removed messages stay on record, so your school or club can review them if needed."),
    ]
}
