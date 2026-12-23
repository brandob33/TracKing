import Foundation

/// Invite links: a tap-to-join version of each code, e.g.
/// `https://trackingreps.com/join/?code=ABC123` for a team. With TracKing installed, the link
/// opens the app (a universal link); without it, trackingreps.com/join shows the code and how to
/// get the app. The code inside still has to be open: a new code, an expired code, or a used
/// invite stops the link the same way it stops the typed code.
enum InviteLink {
    enum Kind: String {
        /// The athletes' team code.
        case team
        /// A single-use assistant coach invite.
        case coach
        /// A single-use parent invite.
        case parent

        /// The link's query name, e.g. `code=` for a team.
        var queryName: String {
            switch self {
            case .team: "code"
            case .coach: "coach"
            case .parent: "parent"
            }
        }

        /// The account type that can use this kind of invite.
        var role: AppRole {
            switch self {
            case .team: .athlete
            case .coach: .coach
            case .parent: .parent
            }
        }
    }

    static let host = "trackingreps.com"
    /// The app's own scheme, e.g. `trackingreps://join/?code=ABC123`, for testing before the
    /// website serves the universal link file.
    static let scheme = "trackingreps"

    /// Where an invite that was opened waits until the person can use it (after signing in, or
    /// once the join screen shows). Cleared once it's used or turned away.
    static let pendingCodeKey = "invite.pendingCode"
    static let pendingKindKey = "invite.pendingKind"

    static func url(_ kind: Kind, code: String) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = "/join/"
        components.queryItems = [URLQueryItem(name: kind.queryName, value: code)]
        return components.url ?? URL(string: "https://\(host)/join/")!
    }

    /// The invite in a link, if it's one of ours.
    static func parse(_ url: URL) -> (kind: Kind, code: String)? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let isWeb = ["https", "http"].contains(components.scheme?.lowercased() ?? "")
            && [host, "www.\(host)"].contains(components.host?.lowercased() ?? "")
            && components.path.hasPrefix("/join")
        let isApp = components.scheme?.lowercased() == scheme && components.host?.lowercased() == "join"
        guard isWeb || isApp else { return nil }
        for kind in [Kind.team, .coach, .parent] {
            if let value = components.queryItems?.first(where: { $0.name == kind.queryName })?.value {
                let code = value.uppercased().filter { $0.isLetter || $0.isNumber }
                if !code.isEmpty { return (kind, String(code.prefix(12))) }
            }
        }
        return nil
    }

    /// Keeps an opened invite until the join screen can use it.
    static func savePending(_ invite: (kind: Kind, code: String)) {
        UserDefaults.standard.set(invite.code, forKey: pendingCodeKey)
        UserDefaults.standard.set(invite.kind.rawValue, forKey: pendingKindKey)
    }

    static func clearPending() {
        UserDefaults.standard.removeObject(forKey: pendingCodeKey)
        UserDefaults.standard.removeObject(forKey: pendingKindKey)
    }

    // MARK: Share text

    /// What a coach sends athletes: the link, plus the code for anyone who'd rather type it.
    static func teamShareText(teamName: String, code: String, expiresAt: Date?) -> String {
        var text = "Join \(teamName) on TracKing: \(url(.team, code: code).absoluteString)\nOr open TracKing and enter the team code \(code)."
        if let expiresAt {
            text += " It works until \(expiresAt.formatted(date: .abbreviated, time: .omitted))."
        }
        return text
    }

    static func coachShareText(teamName: String, code: String) -> String {
        "Coach \(teamName) with me on TracKing: \(url(.coach, code: code).absoluteString)\nOr sign up as a coach, choose Join as Coach, and enter \(code). It works once, for 7 days."
    }

    static func parentShareText(athleteName: String, code: String) -> String {
        "Follow \(athleteName) on TracKing: \(url(.parent, code: code).absoluteString)\nOr sign up as a parent and enter \(code). It works once, for 7 days."
    }
}
