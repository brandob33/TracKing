import Foundation

/// Whose data is on this phone. When someone leaves or is removed from a team, signs out of a
/// team account, or deletes their account, the phone switches to an empty database (`LocalStore`).
/// Firestore still has everything, so rejoining or signing back in brings it back.
///
/// It also keeps the phone from carrying one team's plan into another: a head coach's phone
/// sends up plan data only it has, so leftovers from an old team could otherwise reach a new one.
@MainActor
enum LocalTeamData {
    /// The team whose data is on this phone, and the account that synced it.
    struct Owner: Codable, Equatable {
        let teamID: String
        let uid: String
    }

    private static let ownerKey = "LocalTeamDataOwner"

    /// Saved, so a switch the app closed before making happens next time.
    static var owner: Owner? {
        get {
            UserDefaults.standard.data(forKey: ownerKey).flatMap { try? JSONDecoder().decode(Owner.self, from: $0) }
        }
        set {
            UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: ownerKey)
        }
    }
}
