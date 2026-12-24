import Foundation
import SwiftData

/// Clears a team's data from this phone: the plan, Library, roster, routines, logged times, and check-ins.
/// Used when someone leaves or is removed from a team, signs out of a team account, or deletes
/// their account. Firestore still has everything, so rejoining or signing back in brings it back.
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

    /// Saved, so a clear that was cut short (e.g. the app was closed) is finished next time.
    static var owner: Owner? {
        get {
            UserDefaults.standard.data(forKey: ownerKey).flatMap { try? JSONDecoder().decode(Owner.self, from: $0) }
        }
        set {
            UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: ownerKey)
        }
    }

    /// - Parameter forgetDeviceAthlete: Also clear who's using the phone (name, ID, and personal
    ///   records), for signing out or deleting the account. Leaving a team keeps them.
    static func erase(in context: ModelContext, forgetDeviceAthlete: Bool) {
        func deleteAll<T: PersistentModel>(_ type: T.Type) {
            for model in (try? context.fetch(FetchDescriptor<T>())) ?? [] {
                context.delete(model)
            }
        }
        deleteAll(RepResult.self)
        deleteAll(WorkoutCheckIn.self)
        deleteAll(WorkoutSet.self)
        deleteAll(WorkoutUnit.self)
        deleteAll(Workout.self)
        deleteAll(TrainingWeek.self)
        deleteAll(RoutineSeries.self)
        deleteAll(WorkoutTemplate.self)
        deleteAll(WeekTemplate.self)
        deleteAll(EventGroup.self)
        for athlete in (try? context.fetch(FetchDescriptor<Athlete>())) ?? [] {
            if athlete.isDeviceUser {
                // Not in an event group until the new team's coach assigns one.
                athlete.eventGroupID = ""
                athlete.genderGroupID = TrainingGroup.men.id
                if forgetDeviceAthlete {
                    athlete.name = ""
                    athlete.athleteID = UUID().uuidString
                    athlete.personalRecords = []
                }
            } else {
                context.delete(athlete)
            }
        }
        EventGroup.defaults().forEach { context.insert($0) }
        try? context.save()
        // Unread dots for the old team's chats.
        UserDefaults.standard.removeObject(forKey: "ChatLastOpened")
    }
}
