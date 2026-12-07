import Foundation
import SwiftData

/// How an athlete felt after a session: a feel score, a soreness score, and an optional note
/// to the coach. Asked for once when they finish a workout, and changeable afterward.
@Model
final class WorkoutCheckIn {
    /// The session (`Workout.syncID`).
    var workoutID: String
    /// The session's day, so trends don't need the session itself.
    var day: Date
    /// The athlete (`Athlete.athleteID`).
    var athleteID: String
    /// How they feel, 1 (awful) to 10 (great).
    var feel: Int
    /// How sore they are, 1 (not at all) to 10 (very).
    var soreness: Int
    /// An optional note to the coach.
    var note: String
    var updatedAt: Date

    init(workoutID: String, day: Date, athleteID: String, feel: Int, soreness: Int, note: String = "", updatedAt: Date = .now) {
        self.workoutID = workoutID
        self.day = day
        self.athleteID = athleteID
        self.feel = feel
        self.soreness = soreness
        self.note = note
        self.updatedAt = updatedAt
    }

    /// One check-in per athlete per session, so this is also its Firestore document ID.
    var documentID: String {
        "\(workoutID)_\(athleteID)"
    }

    static let scores = 1...10
}

extension Workout {
    /// Whether this athlete has finished the session: every rep they're meant to run has a time.
    /// Sessions with no timed reps are never finished this way; athletes check in from the plan.
    func isFinished(by profile: AthleteProfile) -> Bool {
        let sets = visibleSets(for: profile)
        let total = sets.reduce(0) { $0 + $1.totalReps }
        return total > 0 && loggedRepCount(for: profile) >= total
    }

    /// Meters run in this session by one athlete: the distance of every rep they logged.
    func meters(for profile: AthleteProfile) -> Int {
        visibleSets(for: profile).reduce(0) { total, workoutSet in
            total + (workoutSet.distanceMeters ?? 0) * workoutSet.results(forAthlete: profile.athleteID).count
        }
    }
}
