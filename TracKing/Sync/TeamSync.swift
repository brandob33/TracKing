import Foundation
import SwiftData
import CryptoKit
import OSLog
import FirebaseCore
import FirebaseFirestore

// MARK: - Firestore documents for the plan and logged times
//
// Everything lives under `teams/{teamID}`, matching firestore.rules:
// - members/{uid}       who's on the team, and the groups the coach assigned
// - eventGroups/{id}    the coach's event groups
// - series/{id}         the series library
// - weeks/{syncID}      training weeks
// - workouts/{syncID}   one session, with its units and sets inside
// - results/{id}        one logged time for one athlete's rep
//
// The coach's phone sends the plan. Every phone sends the times it logs (athletes only their
// own). Every phone listens and keeps its SwiftData store in step.

struct WeekDocument: Codable {
    var startDate: Date
    var teamName: String
    var season: String
    var phase: String
    var mesocycle: Int
    var microcycle: Int
    var focus: String
    var location: String
    var notes: String
}

struct SetDocument: Codable {
    var syncID: String
    var order: Int
    var label: String
    var setCount: Int
    var reps: Int
    var distanceMeters: Int?
    var intensityPercent: Int?
    var surface: String
    var restSeconds: Int
    var setRestSeconds: Int
    var notes: String
    var groupID: String?
    var targets: [GroupTarget]
}

struct UnitDocument: Codable {
    var syncID: String
    var order: Int
    var kind: UnitKind
    var title: String
    var details: String
    var seriesNames: [String]
    var startTimes: [GroupStartTime]
    var groupNotes: [GroupNote]
    var exercises: [UnitExercise]
    var sets: [SetDocument]
}

struct WorkoutDocument: Codable {
    var date: Date
    var sessionNumber: Int
    var title: String
    var notes: String
    var location: String
    var groupCombinations: [GroupCombination]
    var dayGroups: [DayGroup]
    var weekID: String?
    var units: [UnitDocument]
}

struct EventGroupDocument: Codable {
    var name: String
    var order: Int
}

struct SeriesDocument: Codable {
    var name: String
    var kind: UnitKind
    var drills: [String]
    var notes: String
}

struct ResultDocument: Codable {
    var athleteID: String
    var workoutID: String
    var setID: String
    var repNumber: Int
    var seconds: Double
    var loggedAt: Date
    var loggedByCoach: Bool

    /// One document per athlete per rep, so logging the same rep again replaces the time.
    var documentID: String {
        Self.documentID(workoutID: workoutID, setID: setID, repNumber: repNumber, athleteID: athleteID)
    }

    static func documentID(workoutID: String, setID: String, repNumber: Int, athleteID: String) -> String {
        "\(workoutID)_\(setID)_\(repNumber)_\(athleteID)"
    }
}

// MARK: - Team sync

/// Keeps this phone's workouts, roster, and logged times in step with the team in Firestore.
///
/// Local edits are picked up when SwiftData saves (`ModelContext.didSave`) and sent up. Firestore
/// listeners bring everyone else's changes down. Firestore's offline cache queues writes made
/// at the track with no signal and sends them when the phone is back online.
@MainActor
final class TeamSync {
    static let shared = TeamSync()

    private let log = Logger(subsystem: "BurnsDev.TracKing", category: "TeamSync")

    private var context: ModelContext?
    private var teamID: String?
    private var uid: String?
    private var isCoach = false
    private var listeners: [any ListenerRegistration] = []
    private var saveObserver: (any NSObjectProtocol)?
    /// True while remote changes are being written to SwiftData, so they aren't sent back up.
    private var isApplyingRemote = false

    /// Where each local object lives in Firestore, so a deletion can still be sent after the
    /// object is gone. Sets and units point at their session's path instead.
    private var documentPaths: [PersistentIdentifier: String] = [:]
    /// Sets and units, mapped to the session they belong to, so deleting one re-sends the session.
    private var parentWorkout: [PersistentIdentifier: String] = [:]

    /// Collections that have had their first answer from the server since `start`.
    private var reconciled: Set<String> = []
    /// Sessions whose week hadn't arrived yet when they did.
    private var pendingWeekLinks: [String: String] = [:]
    /// Times whose set hadn't arrived yet when they did.
    private var pendingResults: [String: ResultDocument] = [:]

    private var db: Firestore { Firestore.firestore() }

    private var teamRef: DocumentReference? {
        teamID.map { db.collection("teams").document($0) }
    }

    // MARK: Start and stop

    /// Starts syncing this phone with a team. Safe to call again with the same values.
    func start(teamID: String, uid: String, role: AppRole, context: ModelContext) {
        guard FirebaseApp.app() != nil else { return }
        if self.teamID == teamID, self.uid == uid, self.context === context, isCoach == (role == .coach) {
            return
        }
        stop()
        self.teamID = teamID
        self.uid = uid
        self.isCoach = role == .coach
        self.context = context

        fixDuplicateSyncIDs()
        indexLocalObjects()

        saveObserver = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave,
            object: context,
            queue: .main
        ) { [weak self] notification in
            let inserted = Self.identifiers(in: notification, for: .insertedIdentifiers)
            let updated = Self.identifiers(in: notification, for: .updatedIdentifiers)
            let deleted = Self.identifiers(in: notification, for: .deletedIdentifiers)
            MainActor.assumeIsolated {
                self?.contextDidSave(changed: inserted + updated, deleted: deleted)
            }
        }

        listen()
    }

    /// Stops listening and forgets the team, e.g. after signing out.
    func stop() {
        listeners.forEach { $0.remove() }
        listeners = []
        if let saveObserver {
            NotificationCenter.default.removeObserver(saveObserver)
        }
        saveObserver = nil
        context = nil
        teamID = nil
        uid = nil
        isCoach = false
        documentPaths = [:]
        parentWorkout = [:]
        reconciled = []
        pendingWeekLinks = [:]
        pendingResults = [:]
    }

    private nonisolated static func identifiers(in notification: Notification, for key: ModelContext.NotificationKey) -> [PersistentIdentifier] {
        notification.userInfo?[key.rawValue] as? [PersistentIdentifier] ?? []
    }

    // MARK: Listening

    private func listen() {
        guard let teamRef, let uid else { return }

        // Weeks come before sessions, and sessions before times, so links usually resolve on
        // arrival. Anything that arrives early waits in `pendingWeekLinks` or `pendingResults`.
        listen(to: teamRef.collection("members"), as: "members") { $0.applyMembers($1) }
        listen(to: teamRef.collection("eventGroups"), as: "eventGroups") { $0.applyEventGroups($1) }
        listen(to: teamRef.collection("series"), as: "series") { $0.applySeries($1) }
        listen(to: teamRef.collection("weeks"), as: "weeks") { $0.applyWeeks($1) }
        listen(to: teamRef.collection("workouts"), as: "workouts") { $0.applyWorkouts($1) }

        // Athletes can only read their own times, so they ask for just those.
        let results: Query = isCoach
            ? teamRef.collection("results")
            : teamRef.collection("results").whereField("athleteID", isEqualTo: uid)
        listen(to: results, as: "results") { $0.applyResults($1) }
    }

    /// Firestore calls listeners on the main queue.
    private func listen(to query: Query, as collection: String, apply: @escaping (TeamSync, QuerySnapshot) -> Void) {
        let registration = query.addSnapshotListener { [weak self] snapshot, error in
            MainActor.assumeIsolated {
                self?.handle(snapshot, error, collection: collection, apply: apply)
            }
        }
        listeners.append(registration)
    }

    private func handle(_ snapshot: QuerySnapshot?, _ error: (any Error)?, collection: String, apply: (TeamSync, QuerySnapshot) -> Void) {
        if let error {
            log.error("Listening to \(collection, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        guard let snapshot, context != nil else { return }
        applyRemote { apply(self, snapshot) }
    }

    /// Whether this snapshot is the first full answer from the server for this collection, the
    /// moment to send up anything only this phone has (coach) or drop what the team doesn't have.
    private func isFirstServerAnswer(_ snapshot: QuerySnapshot, collection: String) -> Bool {
        guard !snapshot.metadata.isFromCache, !reconciled.contains(collection) else { return false }
        reconciled.insert(collection)
        return true
    }

    /// Writes remote changes to SwiftData without sending them back up.
    private func applyRemote(_ body: () -> Void) {
        guard let context else { return }
        // Save local edits first, so they're sent up and not mistaken for remote ones.
        try? context.save()
        isApplyingRemote = true
        body()
        try? context.save()
        isApplyingRemote = false
        indexLocalObjects()
    }

    // MARK: Roster

    private func applyMembers(_ snapshot: QuerySnapshot) {
        guard let context, let uid else { return }
        let athletes = (try? context.fetch(FetchDescriptor<Athlete>())) ?? []
        var athleteIDs = Set<String>()

        for document in snapshot.documents {
            let data = document.data()
            let role = data["role"] as? String
            let name = data["name"] as? String ?? ""
            let eventGroupID = data["eventGroupID"] as? String ?? ""
            let genderGroupID = data["genderGroupID"] as? String ?? ""

            if document.documentID == uid {
                // This phone's athlete gets the groups their coach assigned.
                if role == AppRole.athlete.rawValue, let me = athletes.first(where: \.isDeviceUser) {
                    if me.eventGroupID != eventGroupID { me.eventGroupID = eventGroupID }
                    if !genderGroupID.isEmpty, me.genderGroupID != genderGroupID { me.genderGroupID = genderGroupID }
                }
                continue
            }
            guard role == AppRole.athlete.rawValue else { continue }
            athleteIDs.insert(document.documentID)

            let athlete = athletes.first { !$0.isDeviceUser && $0.athleteID == document.documentID } ?? {
                let athlete = Athlete(name: name, genderGroupID: genderGroupID.isEmpty ? TrainingGroup.men.id : genderGroupID, eventGroupID: eventGroupID)
                athlete.athleteID = document.documentID
                context.insert(athlete)
                return athlete
            }()
            if athlete.name != name { athlete.name = name }
            if athlete.eventGroupID != eventGroupID { athlete.eventGroupID = eventGroupID }
            if !genderGroupID.isEmpty, athlete.genderGroupID != genderGroupID { athlete.genderGroupID = genderGroupID }
        }

        // Once the server has answered, the roster is the team's athletes. This clears out the
        // sample roster on phones that had it, but keeps anyone with logged times, so the
        // coach's history still has names.
        if !snapshot.metadata.isFromCache {
            let withTimes = Set(((try? context.fetch(FetchDescriptor<RepResult>())) ?? []).map(\.athleteID))
            for athlete in athletes where !athlete.isDeviceUser && !athleteIDs.contains(athlete.athleteID) && !withTimes.contains(athlete.athleteID) {
                context.delete(athlete)
            }
        }
    }

    // MARK: Event groups and series

    private func applyEventGroups(_ snapshot: QuerySnapshot) {
        guard let context else { return }
        for change in snapshot.documentChanges where !change.document.metadata.hasPendingWrites {
            let id = change.document.documentID
            let existing = eventGroup(id)
            switch change.type {
            case .added, .modified:
                guard let document = try? change.document.data(as: EventGroupDocument.self) else { continue }
                let group = existing ?? {
                    let group = EventGroup(groupID: id, name: document.name, order: document.order)
                    context.insert(group)
                    return group
                }()
                if group.name != document.name { group.name = document.name }
                if group.order != document.order { group.order = document.order }
            case .removed:
                if let existing { context.delete(existing) }
            @unknown default:
                break
            }
        }

        if isFirstServerAnswer(snapshot, collection: "eventGroups") {
            let remote = Set(snapshot.documents.map(\.documentID))
            for group in (try? context.fetch(FetchDescriptor<EventGroup>())) ?? [] where !remote.contains(group.groupID) {
                if isCoach { push(group) } else { context.delete(group) }
            }
        }
    }

    private func applySeries(_ snapshot: QuerySnapshot) {
        guard let context else { return }
        for change in snapshot.documentChanges where !change.document.metadata.hasPendingWrites {
            guard let document = try? change.document.data(as: SeriesDocument.self) else { continue }
            let existing = routineSeries(document.name)
            switch change.type {
            case .added, .modified:
                let series = existing ?? {
                    let series = RoutineSeries(name: document.name, kind: document.kind, drills: document.drills, notes: document.notes)
                    context.insert(series)
                    return series
                }()
                series.kind = document.kind
                series.drills = document.drills
                series.notes = document.notes
            case .removed:
                if let existing { context.delete(existing) }
            @unknown default:
                break
            }
        }

        if isFirstServerAnswer(snapshot, collection: "series") {
            let remote = Set(snapshot.documents.map(\.documentID))
            for series in (try? context.fetch(FetchDescriptor<RoutineSeries>())) ?? [] where !remote.contains(Self.seriesID(series.name)) {
                if isCoach { push(series) } else { context.delete(series) }
            }
        }
    }

    // MARK: Weeks and sessions

    private func applyWeeks(_ snapshot: QuerySnapshot) {
        guard let context else { return }
        for change in snapshot.documentChanges where !change.document.metadata.hasPendingWrites {
            let id = change.document.documentID
            let existing = week(id)
            switch change.type {
            case .added, .modified:
                guard let document = try? change.document.data(as: WeekDocument.self) else { continue }
                let week = existing ?? {
                    let week = TrainingWeek(startDate: document.startDate, teamName: document.teamName, phase: document.phase, mesocycle: document.mesocycle, microcycle: document.microcycle)
                    week.syncID = id
                    context.insert(week)
                    return week
                }()
                week.startDate = document.startDate
                week.teamName = document.teamName
                week.season = document.season
                week.phase = document.phase
                week.mesocycle = document.mesocycle
                week.microcycle = document.microcycle
                week.focus = document.focus
                week.location = document.location
                week.notes = document.notes

                for (workoutID, weekID) in pendingWeekLinks where weekID == id {
                    workout(workoutID)?.week = week
                    pendingWeekLinks[workoutID] = nil
                }
            case .removed:
                if let existing { context.delete(existing) }
            @unknown default:
                break
            }
        }

        if isFirstServerAnswer(snapshot, collection: "weeks") {
            let remote = Set(snapshot.documents.map(\.documentID))
            for week in (try? context.fetch(FetchDescriptor<TrainingWeek>())) ?? [] where !remote.contains(week.syncID) {
                if isCoach { push(week) } else { context.delete(week) }
            }
        }
    }

    private func applyWorkouts(_ snapshot: QuerySnapshot) {
        guard let context else { return }
        for change in snapshot.documentChanges where !change.document.metadata.hasPendingWrites {
            let id = change.document.documentID
            switch change.type {
            case .added, .modified:
                guard let document = try? change.document.data(as: WorkoutDocument.self) else {
                    log.error("Couldn't read session \(id, privacy: .public)")
                    continue
                }
                upsertWorkout(id: id, document: document)
            case .removed:
                if let existing = workout(id) { context.delete(existing) }
            @unknown default:
                break
            }
        }

        if isFirstServerAnswer(snapshot, collection: "workouts") {
            let remote = Set(snapshot.documents.map(\.documentID))
            for workout in (try? context.fetch(FetchDescriptor<Workout>())) ?? [] where !remote.contains(workout.syncID) {
                // The coach's first sync uploads the plan already on their phone. Athletes see
                // only the team's plan.
                if isCoach { push(workout) } else { context.delete(workout) }
            }
        }

        retryPendingResults()
    }

    private func upsertWorkout(id: String, document: WorkoutDocument) {
        guard let context else { return }
        let workout = self.workout(id) ?? {
            let workout = Workout(date: document.date, sessionNumber: document.sessionNumber, title: document.title)
            workout.syncID = id
            context.insert(workout)
            return workout
        }()
        workout.date = document.date
        workout.sessionNumber = document.sessionNumber
        workout.title = document.title
        workout.notes = document.notes
        workout.location = document.location
        workout.groupCombinations = document.groupCombinations
        workout.dayGroups = document.dayGroups

        if let weekID = document.weekID {
            if let week = week(weekID) {
                workout.week = week
            } else {
                pendingWeekLinks[id] = weekID
            }
        } else {
            workout.week = nil
        }

        var keptUnits = Set<String>()
        for unitDocument in document.units {
            keptUnits.insert(unitDocument.syncID)
            let unit = workout.units.first { $0.syncID == unitDocument.syncID } ?? {
                let unit = WorkoutUnit(order: unitDocument.order, kind: unitDocument.kind, title: unitDocument.title)
                unit.syncID = unitDocument.syncID
                workout.units.append(unit)
                return unit
            }()
            unit.order = unitDocument.order
            unit.kind = unitDocument.kind
            unit.title = unitDocument.title
            unit.details = unitDocument.details
            unit.seriesNames = unitDocument.seriesNames
            unit.startTimes = unitDocument.startTimes
            unit.groupNotes = unitDocument.groupNotes
            unit.exercises = unitDocument.exercises

            var keptSets = Set<String>()
            for setDocument in unitDocument.sets {
                keptSets.insert(setDocument.syncID)
                // A set can move between units; keep it (and its times) if it already exists.
                let workoutSet = unit.sets.first { $0.syncID == setDocument.syncID } ?? self.workoutSet(setDocument.syncID) ?? {
                    let workoutSet = WorkoutSet(order: setDocument.order, reps: setDocument.reps)
                    workoutSet.syncID = setDocument.syncID
                    return workoutSet
                }()
                if workoutSet.unit !== unit {
                    unit.sets.append(workoutSet)
                }
                workoutSet.order = setDocument.order
                workoutSet.label = setDocument.label
                workoutSet.setCount = setDocument.setCount
                workoutSet.reps = setDocument.reps
                workoutSet.distanceMeters = setDocument.distanceMeters
                workoutSet.intensityPercent = setDocument.intensityPercent
                workoutSet.surface = setDocument.surface
                workoutSet.restSeconds = setDocument.restSeconds
                workoutSet.setRestSeconds = setDocument.setRestSeconds
                workoutSet.notes = setDocument.notes
                workoutSet.groupID = setDocument.groupID
                workoutSet.targets = setDocument.targets
            }
            for workoutSet in Array(unit.sets) where !keptSets.contains(workoutSet.syncID) {
                context.delete(workoutSet)
            }
        }
        for unit in Array(workout.units) where !keptUnits.contains(unit.syncID) {
            context.delete(unit)
        }
    }

    // MARK: Logged times

    private func applyResults(_ snapshot: QuerySnapshot) {
        guard let context, let uid else { return }
        for change in snapshot.documentChanges where !change.document.metadata.hasPendingWrites {
            guard let document = try? change.document.data(as: ResultDocument.self) else { continue }
            switch change.type {
            case .added, .modified:
                upsertResult(document)
            case .removed:
                pendingResults[document.documentID] = nil
                if let workoutSet = workoutSet(document.setID),
                   let existing = workoutSet.result(forRep: document.repNumber, athleteID: document.athleteID) {
                    context.delete(existing)
                }
            @unknown default:
                break
            }
        }

        if isFirstServerAnswer(snapshot, collection: "results") {
            // Send up times logged on this phone before it was on the team, or while offline
            // before a reinstall. Athletes can only send their own.
            let remote = Set(snapshot.documents.map(\.documentID))
            for result in (try? context.fetch(FetchDescriptor<RepResult>())) ?? [] {
                guard isCoach || result.athleteID == uid,
                      let document = resultDocument(for: result),
                      !remote.contains(document.documentID) else { continue }
                push(result)
            }
        }
    }

    private func upsertResult(_ document: ResultDocument) {
        guard let workoutSet = workoutSet(document.setID) else {
            // Its session hasn't arrived yet; try again when it does.
            pendingResults[document.documentID] = document
            return
        }
        pendingResults[document.documentID] = nil
        if let existing = workoutSet.result(forRep: document.repNumber, athleteID: document.athleteID) {
            if existing.seconds != document.seconds { existing.seconds = document.seconds }
            if existing.loggedAt != document.loggedAt { existing.loggedAt = document.loggedAt }
            if existing.loggedByCoach != document.loggedByCoach { existing.loggedByCoach = document.loggedByCoach }
        } else {
            workoutSet.results.append(RepResult(
                repNumber: document.repNumber,
                seconds: document.seconds,
                athleteID: document.athleteID,
                loggedByCoach: document.loggedByCoach,
                loggedAt: document.loggedAt
            ))
        }
    }

    private func retryPendingResults() {
        for document in pendingResults.values {
            upsertResult(document)
        }
    }

    // MARK: Sending local changes

    private func contextDidSave(changed: [PersistentIdentifier], deleted: [PersistentIdentifier]) {
        guard !isApplyingRemote, let context, teamRef != nil else { return }

        var workoutsToSend: [String: Workout] = [:]
        for id in changed {
            if let result: RepResult = context.registeredModel(for: id) {
                push(result)
            } else if let workoutSet: WorkoutSet = context.registeredModel(for: id) {
                if let workout = workoutSet.unit?.workout { workoutsToSend[workout.syncID] = workout }
            } else if let unit: WorkoutUnit = context.registeredModel(for: id) {
                if let workout = unit.workout { workoutsToSend[workout.syncID] = workout }
            } else if let workout: Workout = context.registeredModel(for: id) {
                workoutsToSend[workout.syncID] = workout
            } else if let week: TrainingWeek = context.registeredModel(for: id) {
                push(week)
            } else if let group: EventGroup = context.registeredModel(for: id) {
                push(group)
            } else if let series: RoutineSeries = context.registeredModel(for: id) {
                push(series)
            } else if let athlete: Athlete = context.registeredModel(for: id) {
                pushAssignment(athlete)
            }
        }

        for id in deleted {
            if let path = documentPaths.removeValue(forKey: id) {
                // Only the coach removes plan documents; anyone removes their own times.
                if isCoach || path.contains("/results/") {
                    db.document(path).delete { [log] error in
                        if let error { log.error("Delete failed: \(error.localizedDescription, privacy: .public)") }
                    }
                }
            } else if let workoutID = parentWorkout.removeValue(forKey: id), let workout = workout(workoutID) {
                workoutsToSend[workoutID] = workout
            }
        }

        for workout in workoutsToSend.values {
            push(workout)
        }
        indexLocalObjects()
    }

    private func push(_ workout: Workout) {
        guard isCoach, let teamRef else { return }
        let document = WorkoutDocument(
            date: workout.date,
            sessionNumber: workout.sessionNumber,
            title: workout.title,
            notes: workout.notes,
            location: workout.location,
            groupCombinations: workout.groupCombinations,
            dayGroups: workout.dayGroups,
            weekID: workout.week?.syncID,
            units: workout.orderedUnits.map { unit in
                UnitDocument(
                    syncID: unit.syncID,
                    order: unit.order,
                    kind: unit.kind,
                    title: unit.title,
                    details: unit.details,
                    seriesNames: unit.seriesNames,
                    startTimes: unit.startTimes,
                    groupNotes: unit.groupNotes,
                    exercises: unit.exercises,
                    sets: unit.orderedSets.map { workoutSet in
                        SetDocument(
                            syncID: workoutSet.syncID,
                            order: workoutSet.order,
                            label: workoutSet.label,
                            setCount: workoutSet.setCount,
                            reps: workoutSet.reps,
                            distanceMeters: workoutSet.distanceMeters,
                            intensityPercent: workoutSet.intensityPercent,
                            surface: workoutSet.surface,
                            restSeconds: workoutSet.restSeconds,
                            setRestSeconds: workoutSet.setRestSeconds,
                            notes: workoutSet.notes,
                            groupID: workoutSet.groupID,
                            targets: workoutSet.targets
                        )
                    }
                )
            }
        )
        write(document, to: teamRef.collection("workouts").document(workout.syncID))
    }

    private func push(_ week: TrainingWeek) {
        guard isCoach, let teamRef else { return }
        let document = WeekDocument(
            startDate: week.startDate,
            teamName: week.teamName,
            season: week.season,
            phase: week.phase,
            mesocycle: week.mesocycle,
            microcycle: week.microcycle,
            focus: week.focus,
            location: week.location,
            notes: week.notes
        )
        write(document, to: teamRef.collection("weeks").document(week.syncID))
    }

    private func push(_ group: EventGroup) {
        guard isCoach, let teamRef else { return }
        write(EventGroupDocument(name: group.name, order: group.order), to: teamRef.collection("eventGroups").document(group.groupID))
    }

    private func push(_ series: RoutineSeries) {
        guard isCoach, let teamRef else { return }
        let document = SeriesDocument(name: series.name, kind: series.kind, drills: series.drills, notes: series.notes)
        write(document, to: teamRef.collection("series").document(Self.seriesID(series.name)))
    }

    private func push(_ result: RepResult) {
        guard let teamRef, let uid, let document = resultDocument(for: result) else { return }
        // The rules let athletes write only their own times, and only as athlete-logged.
        guard isCoach || (document.athleteID == uid && !document.loggedByCoach) else { return }
        write(document, to: teamRef.collection("results").document(document.documentID))
    }

    /// The coach's group assignments go on the athlete's member document, where their phone reads them.
    private func pushAssignment(_ athlete: Athlete) {
        guard isCoach, !athlete.isDeviceUser, let teamRef else { return }
        teamRef.collection("members").document(athlete.athleteID).updateData([
            "eventGroupID": athlete.eventGroupID,
            "genderGroupID": athlete.genderGroupID,
        ]) { [log] error in
            // Athletes who never signed in (no member document) have nothing to update.
            if let error { log.debug("Assignment not sent: \(error.localizedDescription, privacy: .public)") }
        }
    }

    private func resultDocument(for result: RepResult) -> ResultDocument? {
        guard let workoutSet = result.set, let workout = workoutSet.unit?.workout, !result.athleteID.isEmpty else { return nil }
        return ResultDocument(
            athleteID: result.athleteID,
            workoutID: workout.syncID,
            setID: workoutSet.syncID,
            repNumber: result.repNumber,
            seconds: result.seconds,
            loggedAt: result.loggedAt,
            loggedByCoach: result.loggedByCoach
        )
    }

    private func write<T: Encodable>(_ value: T, to reference: DocumentReference) {
        let path = reference.path
        do {
            try reference.setData(from: value) { [log] error in
                if let error { log.error("Write to \(path, privacy: .public) failed: \(error.localizedDescription, privacy: .public)") }
            }
        } catch {
            log.error("Couldn't encode \(path, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Local bookkeeping

    /// Remembers where every local object lives in Firestore, for sending deletions.
    private func indexLocalObjects() {
        guard let context, let teamRef else { return }
        var paths: [PersistentIdentifier: String] = [:]
        var parents: [PersistentIdentifier: String] = [:]

        for workout in (try? context.fetch(FetchDescriptor<Workout>())) ?? [] {
            paths[workout.persistentModelID] = teamRef.collection("workouts").document(workout.syncID).path
            for unit in workout.units {
                parents[unit.persistentModelID] = workout.syncID
                for workoutSet in unit.sets {
                    parents[workoutSet.persistentModelID] = workout.syncID
                    for result in workoutSet.results {
                        if let document = resultDocument(for: result) {
                            paths[result.persistentModelID] = teamRef.collection("results").document(document.documentID).path
                        }
                    }
                }
            }
        }
        for week in (try? context.fetch(FetchDescriptor<TrainingWeek>())) ?? [] {
            paths[week.persistentModelID] = teamRef.collection("weeks").document(week.syncID).path
        }
        for group in (try? context.fetch(FetchDescriptor<EventGroup>())) ?? [] {
            paths[group.persistentModelID] = teamRef.collection("eventGroups").document(group.groupID).path
        }
        for series in (try? context.fetch(FetchDescriptor<RoutineSeries>())) ?? [] {
            paths[series.persistentModelID] = teamRef.collection("series").document(Self.seriesID(series.name)).path
        }
        documentPaths = paths
        parentWorkout = parents
    }

    /// Rows that existed before `syncID` was added can come out of the migration sharing one
    /// value. Give each its own before anything is sent.
    private func fixDuplicateSyncIDs() {
        guard let context else { return }
        func fix<T: PersistentModel>(_ type: T.Type, _ keyPath: ReferenceWritableKeyPath<T, String>) {
            var seen = Set<String>()
            for model in (try? context.fetch(FetchDescriptor<T>())) ?? [] {
                if seen.contains(model[keyPath: keyPath]) {
                    model[keyPath: keyPath] = UUID().uuidString
                }
                seen.insert(model[keyPath: keyPath])
            }
        }
        fix(TrainingWeek.self, \.syncID)
        fix(Workout.self, \.syncID)
        fix(WorkoutUnit.self, \.syncID)
        fix(WorkoutSet.self, \.syncID)
        try? context.save()
    }

    /// Series are unique by name, which can hold characters a document ID can't.
    static func seriesID(_ name: String) -> String {
        SHA256.hash(data: Data(name.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Lookups

    private func workout(_ id: String) -> Workout? {
        var descriptor = FetchDescriptor<Workout>(predicate: #Predicate { $0.syncID == id })
        descriptor.fetchLimit = 1
        return try? context?.fetch(descriptor).first
    }

    private func workoutSet(_ id: String) -> WorkoutSet? {
        var descriptor = FetchDescriptor<WorkoutSet>(predicate: #Predicate { $0.syncID == id })
        descriptor.fetchLimit = 1
        return try? context?.fetch(descriptor).first
    }

    private func week(_ id: String) -> TrainingWeek? {
        var descriptor = FetchDescriptor<TrainingWeek>(predicate: #Predicate { $0.syncID == id })
        descriptor.fetchLimit = 1
        return try? context?.fetch(descriptor).first
    }

    private func eventGroup(_ id: String) -> EventGroup? {
        var descriptor = FetchDescriptor<EventGroup>(predicate: #Predicate { $0.groupID == id })
        descriptor.fetchLimit = 1
        return try? context?.fetch(descriptor).first
    }

    private func routineSeries(_ name: String) -> RoutineSeries? {
        var descriptor = FetchDescriptor<RoutineSeries>(predicate: #Predicate { $0.name == name })
        descriptor.fetchLimit = 1
        return try? context?.fetch(descriptor).first
    }
}
