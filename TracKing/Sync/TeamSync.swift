import Foundation
import SwiftData
import CryptoKit
import OSLog
import FirebaseCore
import FirebaseFirestore

// MARK: - Firestore documents
//
// Everything lives under `teams/{teamID}`, matching firestore.rules:
// - members/{uid}        who's on the team, and the groups the coach assigned
// - eventGroups/{id}     the coach's event groups
// - series/{id}          warm-ups and drill series in the Library
// - templates/{syncID}   saved workouts and weeks in the Library (coach only)
// - weeks/{syncID}       scheduled weeks
// - workouts/{syncID}    one session, with its units and sets inside
// - results/{id}         one logged time for one athlete's rep
// - checkIns/{id}        how an athlete felt after a session

struct WeekDocument: Codable, Equatable {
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

struct SetDocument: Codable, Equatable {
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
    /// Missing (rather than false) when off, so sessions saved before it existed match.
    var isPRDay: Bool?
}

struct UnitDocument: Codable, Equatable {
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

struct WorkoutDocument: Codable, Equatable {
    var date: Date
    var sessionNumber: Int
    var title: String
    var notes: String
    var location: String
    var groupCombinations: [GroupCombination]
    var dayGroups: [DayGroup]
    /// Who's missing practice. Missing (rather than empty) when everyone's there.
    var absentAthleteIDs: [String]?
    var weekID: String?
    var units: [UnitDocument]
    /// The Library plan it was scheduled from. Missing on sessions made before this existed.
    var sourceTemplateID: String?
}

struct EventGroupDocument: Codable, Equatable {
    var name: String
    var order: Int
}

struct SeriesDocument: Codable, Equatable {
    var name: String
    var kind: UnitKind
    var drills: [String]
    var notes: String
}

/// A saved workout (one day) or week from the Library.
struct TemplateDocument: Codable, Equatable {
    enum Kind: String, Codable {
        case workout, week
    }

    var kind: Kind
    var name: String
    var createdAt: Date
    var phase: String
    var focus: String
    var notes: String
    /// One day for a workout, seven (Monday first) for a week.
    var days: [PlannedDay]
    /// The Library folder. Missing on plans saved before folders existed.
    var folder: String?
    var lastScheduled: Date?
}

struct ResultDocument: Codable, Equatable {
    var athleteID: String
    var workoutID: String
    var setID: String
    var repNumber: Int
    var seconds: Double
    var loggedAt: Date
    var loggedByCoach: Bool
    /// `TimingMethod` raw value. Missing on times logged before it was kept, and kept as text
    /// so a method added later doesn't stop older phones from reading the time.
    var timingMethod: String?
    /// Temperature and wind when the rep was run. Missing when the phone had no weather.
    var conditions: RepConditions?

    /// One document per athlete per rep, so logging the same rep again replaces the time.
    var documentID: String {
        "\(workoutID)_\(setID)_\(repNumber)_\(athleteID)"
    }
}

/// How an athlete felt after a session. The document ID is `"<workoutID>_<athleteID>"`.
struct CheckInDocument: Codable, Equatable {
    var workoutID: String
    var day: Date
    var athleteID: String
    var feel: Int
    var soreness: Int
    var note: String
    var updatedAt: Date
}

// MARK: - Team sync

/// Keeps this phone's plan, Library, roster, and logged times in step with the team in Firestore.
///
/// Local edits are picked up when SwiftData saves (`ModelContext.didSave`) and sent up; Firestore
/// listeners bring everyone else's changes down. Firestore's offline cache holds writes made at
/// the track with no signal and sends them once the phone is back online.
///
/// Coaches send what their permissions allow: the plan and Library, group assignments, and
/// anyone's times. Athletes send only their own times, as the security rules require.
@MainActor
final class TeamSync {
    static let shared = TeamSync()

    private let log = Logger(subsystem: "BurnsDev.TracKing", category: "TeamSync")

    private var context: ModelContext?
    private var teamID: String?
    private var uid: String?
    private var access = TeamAccess.athlete
    private var isCoach: Bool { access.isCoach }
    /// Only the head coach's phone sends up plan data that only it has, e.g. the plan made
    /// before the team existed. Everyone else's phone takes the team's plan as it is.
    private var ownsLocalPlan: Bool { access.isHeadCoach }
    private var listeners: [any ListenerRegistration] = []
    private var saveObserver: (any NSObjectProtocol)?
    /// True while remote changes are written to SwiftData, so they aren't sent back up.
    private var isApplyingRemote = false
    /// Each athlete's groups as last read from or sent to their member document.
    private var syncedGroups: [String: (event: String, gender: String)] = [:]
    /// Names the coach added that nobody has claimed yet, so the roster keeps them.
    private var rosterIDs = Set<String>()
    /// The last name sent or read for each roster name.
    private var syncedRosterNames: [String: String] = [:]
    /// Athlete IDs with a member document, so a claimed name's athlete isn't deleted twice.
    private var memberAthleteIDs = Set<String>()

    /// Where each local object lives in Firestore, so a deletion can still be sent once the
    /// object is gone.
    private var documentPaths: [PersistentIdentifier: String] = [:]
    /// Units and sets, mapped to their session, so removing one re-sends the session.
    private var parentWorkout: [PersistentIdentifier: String] = [:]
    /// What was last sent to or read from each path, so unchanged documents aren't re-sent.
    private var lastKnown: [String: Data] = [:]

    /// Collections that have had their first answer from the server since `start`.
    private var reconciled: Set<String> = []
    /// Collections the server has answered for at all since `start`.
    private var answered: Set<String> = []
    /// Sessions whose week hadn't arrived yet when they did.
    private var pendingWeekLinks: [String: String] = [:]
    /// Times whose set hadn't arrived yet when they did.
    private var pendingResults: [String: ResultDocument] = [:]

    private var db: Firestore { Firestore.firestore() }

    private var teamRef: DocumentReference? {
        teamID.map { db.collection("teams").document($0) }
    }

    // MARK: Start and stop

    /// Starts syncing this phone with a team. Calling it again with the same values does nothing.
    func start(teamID: String, uid: String, access: TeamAccess, context: ModelContext) {
        // Demo mode's sample plan stays on this phone.
        guard FirebaseApp.app() != nil, !SampleData.isDemo else { return }
        if self.teamID == teamID, self.uid == uid, self.context === context, self.access == access {
            return
        }
        stop()
        self.teamID = teamID
        self.uid = uid
        self.access = access
        self.context = context

        fixDuplicateSyncIDs()
        indexLocalObjects()

        // No queue, so this runs during the save itself and `isApplyingRemote` is still accurate.
        saveObserver = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave,
            object: context,
            queue: nil
        ) { [weak self] notification in
            let changed = Self.identifiers(in: notification, for: .insertedIdentifiers)
                + Self.identifiers(in: notification, for: .updatedIdentifiers)
            let deleted = Self.identifiers(in: notification, for: .deletedIdentifiers)
            MainActor.assumeIsolated {
                self?.contextDidSave(changed: changed, deleted: deleted)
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
        access = .athlete
        documentPaths = [:]
        parentWorkout = [:]
        lastKnown = [:]
        reconciled = []
        answered = []
        pendingWeekLinks = [:]
        pendingResults = [:]
        rosterIDs = []
        memberAthleteIDs = []
        syncedRosterNames = [:]
    }

    private nonisolated static func identifiers(in notification: Notification, for key: ModelContext.NotificationKey) -> [PersistentIdentifier] {
        let value = notification.userInfo?[key.rawValue]
        if let list = value as? [PersistentIdentifier] { return list }
        if let set = value as? Set<PersistentIdentifier> { return Array(set) }
        return []
    }

    // MARK: Listening

    private func listen() {
        guard let teamRef, let uid else { return }

        // Weeks before sessions, and sessions before times, so links usually resolve on arrival.
        // Anything that arrives early waits in `pendingWeekLinks` or `pendingResults`.
        listen(to: teamRef.collection("members"), as: "members") { $0.applyMembers($1) }
        if isCoach {
            listen(to: teamRef.collection("roster"), as: "roster") { $0.applyRoster($1) }
        }
        listen(to: teamRef.collection("eventGroups"), as: "eventGroups") { $0.applyEventGroups($1) }
        listen(to: teamRef.collection("series"), as: "series") { $0.applySeries($1) }
        if isCoach {
            listen(to: teamRef.collection("templates"), as: "templates") { $0.applyTemplates($1) }
        }
        listen(to: teamRef.collection("weeks"), as: "weeks") { $0.applyWeeks($1) }
        listen(to: teamRef.collection("workouts"), as: "workouts") { $0.applyWorkouts($1) }

        // Athletes can only read their own times, so they ask for just those. Coaches see
        // everyone's if they time or view results.
        if access.can(.timing) || access.can(.results) {
            listen(to: teamRef.collection("results"), as: "results") { $0.applyResults($1) }
            listen(to: teamRef.collection("checkIns"), as: "checkIns") { $0.applyCheckIns($1) }
        } else if !isCoach {
            listen(to: teamRef.collection("results").whereField("athleteID", isEqualTo: uid), as: "results") { $0.applyResults($1) }
            // Parents get the scores without the athlete's note to the coach: the server copies
            // them to `checkInScores`.
            let checkIns = access.isParent ? "checkInScores" : "checkIns"
            listen(to: teamRef.collection(checkIns).whereField("athleteID", isEqualTo: uid), as: "checkIns") { $0.applyCheckIns($1) }
        }
    }

    private func listen(to query: Query, as collection: String, apply: @escaping (TeamSync, QuerySnapshot) -> Void) {
        // Firestore calls listeners on the main queue. Without metadata changes it stays quiet when
        // the server agrees with the offline copy, and then `isFirstServerAnswer` never comes, so
        // something saved only on this phone would never be sent.
        let registration = query.addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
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
        guard let snapshot, let context else { return }
        // Only the metadata changed (e.g. a write reached the server) and it isn't the server's
        // first answer: nothing to do.
        let isFirstAnswer = !snapshot.metadata.isFromCache && !answered.contains(collection)
        guard isFirstAnswer || !snapshot.documentChanges.isEmpty else { return }
        if isFirstAnswer { answered.insert(collection) }
        // Save local edits first, so they're sent up and not mistaken for remote ones.
        try? context.save()
        isApplyingRemote = true
        apply(self, snapshot)
        try? context.save()
        isApplyingRemote = false
        indexLocalObjects()
    }

    /// Whether this is the first answer from the server for a collection: the moment to send up
    /// what only this phone has (coach), or drop what the team doesn't have (athlete).
    private func isFirstServerAnswer(_ snapshot: QuerySnapshot, collection: String) -> Bool {
        guard !snapshot.metadata.isFromCache, !reconciled.contains(collection) else { return false }
        reconciled.insert(collection)
        return true
    }

    /// The changes in a snapshot that came from somewhere else, decoded. Echoes of this phone's
    /// own writes are skipped.
    private func remoteChanges<T: Decodable & Encodable>(in snapshot: QuerySnapshot, as type: T.Type) -> [(DocumentChangeType, String, T)] {
        snapshot.documentChanges.compactMap { change in
            guard !change.document.metadata.hasPendingWrites else { return nil }
            guard let value = try? change.document.data(as: type) else {
                log.error("Couldn't read \(change.document.reference.path, privacy: .public)")
                return nil
            }
            remember(value, at: change.document.reference.path)
            return (change.type, change.document.documentID, value)
        }
    }

    // MARK: Roster

    private func applyMembers(_ snapshot: QuerySnapshot) {
        guard let context, let uid else { return }
        let athletes = (try? context.fetch(FetchDescriptor<Athlete>())) ?? []
        var memberIDs = Set<String>()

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
            // Athletes waiting for approval show up under Join Requests, not on the roster.
            guard role == AppRole.athlete.rawValue, data["status"] as? String != TeamMember.pending else { continue }
            memberIDs.insert(document.documentID)

            let athlete = athletes.first { !$0.isDeviceUser && $0.athleteID == document.documentID } ?? {
                let athlete = Athlete(name: name, genderGroupID: genderGroupID.isEmpty ? TrainingGroup.men.id : genderGroupID, eventGroupID: eventGroupID)
                athlete.athleteID = document.documentID
                context.insert(athlete)
                return athlete
            }()
            if athlete.name != name { athlete.name = name }
            if athlete.eventGroupID != eventGroupID { athlete.eventGroupID = eventGroupID }
            if !genderGroupID.isEmpty, athlete.genderGroupID != genderGroupID { athlete.genderGroupID = genderGroupID }
            let rosterName = data["rosterID"] == nil ? "" : (data["rosterName"] as? String ?? "")
            if athlete.linkedRosterName != rosterName { athlete.linkedRosterName = rosterName }
            syncedGroups[document.documentID] = (athlete.eventGroupID, athlete.genderGroupID)
        }

        // Once the server answers, the roster is the team's athletes. Anyone else goes, unless
        // they have logged times, so the coach's history keeps its names.
        if !snapshot.metadata.isFromCache {
            let withTimes = Set(((try? context.fetch(FetchDescriptor<RepResult>())) ?? []).map(\.athleteID))
            for athlete in athletes where !athlete.isDeviceUser && !memberIDs.contains(athlete.athleteID)
                && !rosterIDs.contains(athlete.athleteID) && !withTimes.contains(athlete.athleteID) {
                context.delete(athlete)
            }
        }
        memberAthleteIDs = memberIDs
    }

    /// Names the coach added for athletes who don't have the app yet. They show on the roster
    /// and the Track Board like everyone else. Once claimed, the server moves their times to the
    /// athlete's account and removes the name, and the athlete arrives through `applyMembers`.
    private func applyRoster(_ snapshot: QuerySnapshot) {
        guard let context else { return }
        let athletes = (try? context.fetch(FetchDescriptor<Athlete>())) ?? []
        var open = Set<String>()
        for document in snapshot.documents {
            let data = document.data()
            guard data["claimedBy"] as? String == nil else { continue }
            let id = document.documentID
            open.insert(id)
            let name = data["name"] as? String ?? ""
            let eventGroupID = data["eventGroupID"] as? String ?? ""
            let genderGroupID = data["genderGroupID"] as? String ?? ""
            let athlete = athletes.first { !$0.isDeviceUser && $0.athleteID == id } ?? {
                let athlete = Athlete(name: name, genderGroupID: genderGroupID.isEmpty ? TrainingGroup.men.id : genderGroupID, eventGroupID: eventGroupID)
                athlete.athleteID = id
                context.insert(athlete)
                return athlete
            }()
            if !athlete.isRosterOnly { athlete.isRosterOnly = true }
            if athlete.name != name { athlete.name = name }
            if athlete.eventGroupID != eventGroupID { athlete.eventGroupID = eventGroupID }
            if !genderGroupID.isEmpty, athlete.genderGroupID != genderGroupID { athlete.genderGroupID = genderGroupID }
            syncedGroups[id] = (athlete.eventGroupID, athlete.genderGroupID)
            syncedRosterNames[id] = name
        }
        // Claimed or removed names leave the roster. Their times were moved (or stay under the
        // old ID for the coach's history), so nothing else goes with them.
        for athlete in athletes where athlete.isRosterOnly && !open.contains(athlete.athleteID) && !memberAthleteIDs.contains(athlete.athleteID) {
            context.delete(athlete)
        }
        rosterIDs = open
    }

    // MARK: Event groups, series, and templates

    private func applyEventGroups(_ snapshot: QuerySnapshot) {
        guard let context else { return }
        for (type, id, document) in remoteChanges(in: snapshot, as: EventGroupDocument.self) {
            let existing = fetchOne(#Predicate<EventGroup> { $0.groupID == id })
            switch type {
            case .added, .modified:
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
                // A new team's athletes keep the default groups until the coach's arrive.
                if ownsLocalPlan { push(group) } else if !remote.isEmpty { context.delete(group) }
            }
        }
    }

    private func applySeries(_ snapshot: QuerySnapshot) {
        guard let context else { return }
        for (type, _, document) in remoteChanges(in: snapshot, as: SeriesDocument.self) {
            let name = document.name
            let existing = fetchOne(#Predicate<RoutineSeries> { $0.name == name })
            switch type {
            case .added, .modified:
                let series = existing ?? {
                    let series = RoutineSeries(name: document.name, kind: document.kind, drills: document.drills, notes: document.notes)
                    context.insert(series)
                    return series
                }()
                if series.kind != document.kind { series.kind = document.kind }
                if series.drills != document.drills { series.drills = document.drills }
                if series.notes != document.notes { series.notes = document.notes }
            case .removed:
                if let existing { context.delete(existing) }
            @unknown default:
                break
            }
        }

        if isFirstServerAnswer(snapshot, collection: "series") {
            let remote = Set(snapshot.documents.map(\.documentID))
            for series in (try? context.fetch(FetchDescriptor<RoutineSeries>())) ?? [] where !remote.contains(Self.seriesID(series.name)) {
                if ownsLocalPlan { push(series) } else { context.delete(series) }
            }
        }
    }

    private func applyTemplates(_ snapshot: QuerySnapshot) {
        guard let context else { return }
        for (type, id, document) in remoteChanges(in: snapshot, as: TemplateDocument.self) {
            switch (type, document.kind) {
            case (.added, .workout), (.modified, .workout):
                let template = fetchOne(#Predicate<WorkoutTemplate> { $0.syncID == id }) ?? {
                    let template = WorkoutTemplate(name: document.name, day: document.days.first ?? PlannedDay(), createdAt: document.createdAt)
                    template.syncID = id
                    context.insert(template)
                    return template
                }()
                if template.name != document.name { template.name = document.name }
                if template.folder != document.folder ?? "" { template.folder = document.folder ?? "" }
                if template.lastScheduled != document.lastScheduled { template.lastScheduled = document.lastScheduled }
                if let day = document.days.first, template.day != day { template.day = day }
            case (.added, .week), (.modified, .week):
                let template = fetchOne(#Predicate<WeekTemplate> { $0.syncID == id }) ?? {
                    let template = WeekTemplate(name: document.name, days: document.days, createdAt: document.createdAt)
                    template.syncID = id
                    context.insert(template)
                    return template
                }()
                if template.name != document.name { template.name = document.name }
                if template.folder != document.folder ?? "" { template.folder = document.folder ?? "" }
                if template.lastScheduled != document.lastScheduled { template.lastScheduled = document.lastScheduled }
                if template.phase != document.phase { template.phase = document.phase }
                if template.focus != document.focus { template.focus = document.focus }
                if template.notes != document.notes { template.notes = document.notes }
                if template.days != document.days { template.days = document.days }
            case (.removed, .workout):
                if let existing = fetchOne(#Predicate<WorkoutTemplate> { $0.syncID == id }) { context.delete(existing) }
            case (.removed, .week):
                if let existing = fetchOne(#Predicate<WeekTemplate> { $0.syncID == id }) { context.delete(existing) }
            default:
                break
            }
        }

        // The head coach's first sync sends up the Library already on this phone; other
        // coaches see only the team's.
        if isFirstServerAnswer(snapshot, collection: "templates") {
            let remote = Set(snapshot.documents.map(\.documentID))
            for template in (try? context.fetch(FetchDescriptor<WorkoutTemplate>())) ?? [] where !remote.contains(template.syncID) {
                if ownsLocalPlan { push(template) } else { context.delete(template) }
            }
            for template in (try? context.fetch(FetchDescriptor<WeekTemplate>())) ?? [] where !remote.contains(template.syncID) {
                if ownsLocalPlan { push(template) } else { context.delete(template) }
            }
        }
    }

    // MARK: Weeks and sessions

    private func applyWeeks(_ snapshot: QuerySnapshot) {
        guard let context else { return }
        for (type, id, document) in remoteChanges(in: snapshot, as: WeekDocument.self) {
            let existing = fetchOne(#Predicate<TrainingWeek> { $0.syncID == id })
            switch type {
            case .added, .modified:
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
                    fetchOne(#Predicate<Workout> { $0.syncID == workoutID })?.week = week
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
                if ownsLocalPlan { push(week) } else { context.delete(week) }
            }
        }
    }

    private func applyWorkouts(_ snapshot: QuerySnapshot) {
        guard let context else { return }
        for (type, id, document) in remoteChanges(in: snapshot, as: WorkoutDocument.self) {
            switch type {
            case .added, .modified:
                upsertWorkout(id: id, document: document)
            case .removed:
                if let existing = fetchOne(#Predicate<Workout> { $0.syncID == id }) { context.delete(existing) }
            @unknown default:
                break
            }
        }

        if isFirstServerAnswer(snapshot, collection: "workouts") {
            let remote = Set(snapshot.documents.map(\.documentID))
            for workout in (try? context.fetch(FetchDescriptor<Workout>())) ?? [] where !remote.contains(workout.syncID) {
                // The head coach's first sync sends up the plan already on their phone. Everyone
                // else sees only the team's plan.
                if ownsLocalPlan { push(workout) } else { context.delete(workout) }
            }
        }

        for document in pendingResults.values {
            upsertResult(document)
        }
    }

    private func upsertWorkout(id: String, document: WorkoutDocument) {
        guard let context else { return }
        let workout = fetchOne(#Predicate<Workout> { $0.syncID == id }) ?? {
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
        let absent = document.absentAthleteIDs ?? []
        if workout.absentAthleteIDs != absent { workout.absentAthleteIDs = absent }
        if workout.sourceTemplateID != document.sourceTemplateID { workout.sourceTemplateID = document.sourceTemplateID }

        if let weekID = document.weekID {
            if let week = fetchOne(#Predicate<TrainingWeek> { $0.syncID == weekID }) {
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
                let setID = setDocument.syncID
                keptSets.insert(setID)
                // A set can move between units; keep it, and its times, if it already exists.
                let workoutSet = unit.sets.first { $0.syncID == setID }
                    ?? fetchOne(#Predicate<WorkoutSet> { $0.syncID == setID })
                    ?? {
                        let workoutSet = WorkoutSet(order: setDocument.order, reps: setDocument.reps)
                        workoutSet.syncID = setID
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
                if workoutSet.isPRDay != (setDocument.isPRDay ?? false) { workoutSet.isPRDay = setDocument.isPRDay ?? false }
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
        for (type, _, document) in remoteChanges(in: snapshot, as: ResultDocument.self) {
            switch type {
            case .added, .modified:
                upsertResult(document)
            case .removed:
                pendingResults[document.documentID] = nil
                let setID = document.setID
                if let workoutSet = fetchOne(#Predicate<WorkoutSet> { $0.syncID == setID }),
                   let existing = workoutSet.result(forRep: document.repNumber, athleteID: document.athleteID) {
                    context.delete(existing)
                }
            @unknown default:
                break
            }
        }

        if isFirstServerAnswer(snapshot, collection: "results") {
            // Send up times logged on this phone before it joined the team, or offline before a
            // reinstall. Athletes can only send their own.
            let remote = Set(snapshot.documents.map(\.documentID))
            for result in (try? context.fetch(FetchDescriptor<RepResult>())) ?? [] {
                guard access.can(.timing) || result.athleteID == uid,
                      let document = resultDocument(for: result),
                      !remote.contains(document.documentID) else { continue }
                push(result)
            }
        }
    }

    private func upsertResult(_ document: ResultDocument) {
        let setID = document.setID
        guard let workoutSet = fetchOne(#Predicate<WorkoutSet> { $0.syncID == setID }) else {
            // Its session hasn't arrived yet; try again when it does.
            pendingResults[document.documentID] = document
            return
        }
        pendingResults[document.documentID] = nil
        if let existing = workoutSet.result(forRep: document.repNumber, athleteID: document.athleteID) {
            if existing.seconds != document.seconds { existing.seconds = document.seconds }
            if existing.loggedAt != document.loggedAt { existing.loggedAt = document.loggedAt }
            if existing.loggedByCoach != document.loggedByCoach { existing.loggedByCoach = document.loggedByCoach }
            let method = document.timingMethod.flatMap(TimingMethod.init(rawValue:))
            if existing.timingMethod != method { existing.timingMethod = method }
            if existing.conditions != document.conditions { existing.conditions = document.conditions }
        } else {
            let result = RepResult(
                repNumber: document.repNumber,
                seconds: document.seconds,
                athleteID: document.athleteID,
                loggedByCoach: document.loggedByCoach,
                timingMethod: document.timingMethod.flatMap(TimingMethod.init(rawValue:)),
                loggedAt: document.loggedAt
            )
            result.conditions = document.conditions
            workoutSet.results.append(result)
        }
    }

    // MARK: Check-ins

    private func applyCheckIns(_ snapshot: QuerySnapshot) {
        guard let context, let uid else { return }
        for (type, documentID, document) in remoteChanges(in: snapshot, as: CheckInDocument.self) {
            let workoutID = document.workoutID
            let athleteID = document.athleteID
            let existing = fetchOne(#Predicate<WorkoutCheckIn> { $0.workoutID == workoutID && $0.athleteID == athleteID })
            switch type {
            case .added, .modified:
                // Ignore anything not filed under its own ID.
                guard documentID == "\(workoutID)_\(athleteID)" else { continue }
                if let existing {
                    if existing.day != document.day { existing.day = document.day }
                    if existing.feel != document.feel { existing.feel = document.feel }
                    if existing.soreness != document.soreness { existing.soreness = document.soreness }
                    if existing.note != document.note { existing.note = document.note }
                    if existing.updatedAt != document.updatedAt { existing.updatedAt = document.updatedAt }
                } else {
                    context.insert(WorkoutCheckIn(
                        workoutID: workoutID,
                        day: document.day,
                        athleteID: athleteID,
                        feel: document.feel,
                        soreness: document.soreness,
                        note: document.note,
                        updatedAt: document.updatedAt
                    ))
                }
            case .removed:
                if let existing { context.delete(existing) }
            @unknown default:
                break
            }
        }

        if isFirstServerAnswer(snapshot, collection: "checkIns") {
            // Send up check-ins saved on this phone while offline or before joining.
            let remote = Set(snapshot.documents.map(\.documentID))
            for checkIn in (try? context.fetch(FetchDescriptor<WorkoutCheckIn>())) ?? []
            where checkIn.athleteID == uid && !remote.contains(checkIn.documentID) {
                push(checkIn)
            }
        }
    }

    // MARK: Sending local changes

    private func contextDidSave(changed: [PersistentIdentifier], deleted: [PersistentIdentifier]) {
        // A parent's phone shows their athlete's data and never changes the team's.
        guard !isApplyingRemote, !access.isParent, let context, teamRef != nil else { return }

        var workoutsToSend: [String: Workout] = [:]
        for id in changed {
            if let result = model(RepResult.self, for: id, in: context) {
                push(result)
            } else if let checkIn = model(WorkoutCheckIn.self, for: id, in: context) {
                push(checkIn)
            } else if let workoutSet = model(WorkoutSet.self, for: id, in: context) {
                if let workout = workoutSet.unit?.workout { workoutsToSend[workout.syncID] = workout }
            } else if let unit = model(WorkoutUnit.self, for: id, in: context) {
                if let workout = unit.workout { workoutsToSend[workout.syncID] = workout }
            } else if let workout = model(Workout.self, for: id, in: context) {
                workoutsToSend[workout.syncID] = workout
            } else if let week = model(TrainingWeek.self, for: id, in: context) {
                push(week)
            } else if let group = model(EventGroup.self, for: id, in: context) {
                push(group)
            } else if let series = model(RoutineSeries.self, for: id, in: context) {
                push(series)
            } else if let template = model(WorkoutTemplate.self, for: id, in: context) {
                push(template)
            } else if let template = model(WeekTemplate.self, for: id, in: context) {
                push(template)
            } else if let athlete = model(Athlete.self, for: id, in: context) {
                pushAssignment(athlete)
            }
        }

        for id in deleted {
            if let path = documentPaths.removeValue(forKey: id) {
                delete(path)
            } else if let workoutID = parentWorkout.removeValue(forKey: id),
                      let workout = fetchOne(#Predicate<Workout> { $0.syncID == workoutID }) {
                workoutsToSend[workoutID] = workout
            }
        }

        for workout in workoutsToSend.values {
            push(workout)
        }
        indexLocalObjects()
    }

    /// The object with this ID, if it's a `type`. The kind is checked first because asking
    /// SwiftData for the wrong one crashes on iOS 27 instead of returning `nil`.
    private func model<T: PersistentModel>(_ type: T.Type, for id: PersistentIdentifier, in context: ModelContext) -> T? {
        guard id.entityName == Schema.entityName(for: type) else { return nil }
        // Something saved from a screen that's since closed may no longer be in memory.
        return context.registeredModel(for: id) ?? fetchOne(#Predicate<T> { $0.persistentModelID == id })
    }

    private func push(_ workout: Workout) {
        guard access.can(.plan), let teamRef else { return }
        let document = WorkoutDocument(
            date: workout.date,
            sessionNumber: workout.sessionNumber,
            title: workout.title,
            notes: workout.notes,
            location: workout.location,
            groupCombinations: workout.groupCombinations,
            dayGroups: workout.dayGroups,
            absentAthleteIDs: workout.absentAthleteIDs.isEmpty ? nil : workout.absentAthleteIDs,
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
                            targets: workoutSet.targets,
                            isPRDay: workoutSet.isPRDay ? true : nil
                        )
                    }
                )
            },
            sourceTemplateID: workout.sourceTemplateID
        )
        write(document, to: teamRef.collection("workouts").document(workout.syncID))
    }

    private func push(_ week: TrainingWeek) {
        guard access.can(.plan), let teamRef else { return }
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
        guard access.can(.plan), let teamRef else { return }
        write(EventGroupDocument(name: group.name, order: group.order), to: teamRef.collection("eventGroups").document(group.groupID))
    }

    private func push(_ series: RoutineSeries) {
        guard access.can(.plan), let teamRef else { return }
        let document = SeriesDocument(name: series.name, kind: series.kind, drills: series.drills, notes: series.notes)
        write(document, to: teamRef.collection("series").document(Self.seriesID(series.name)))
    }

    private func push(_ template: WorkoutTemplate) {
        guard access.can(.plan), let teamRef else { return }
        let document = TemplateDocument(kind: .workout, name: template.name, createdAt: template.createdAt, phase: "", focus: "", notes: "", days: [template.day], folder: template.folder, lastScheduled: template.lastScheduled)
        write(document, to: teamRef.collection("templates").document(template.syncID))
    }

    private func push(_ template: WeekTemplate) {
        guard access.can(.plan), let teamRef else { return }
        let document = TemplateDocument(kind: .week, name: template.name, createdAt: template.createdAt, phase: template.phase, focus: template.focus, notes: template.notes, days: template.days, folder: template.folder, lastScheduled: template.lastScheduled)
        write(document, to: teamRef.collection("templates").document(template.syncID))
    }

    private func push(_ result: RepResult) {
        guard let teamRef, let uid, let document = resultDocument(for: result) else { return }
        // The rules let athletes write only their own times, and only as athlete-logged.
        guard access.can(.timing) || (document.athleteID == uid && !document.loggedByCoach) else { return }
        write(document, to: teamRef.collection("results").document(document.documentID))
    }

    /// Athletes send only their own check-ins; coaches read them.
    private func push(_ checkIn: WorkoutCheckIn) {
        guard let teamRef, let uid, !access.isParent, checkIn.athleteID == uid else { return }
        let document = CheckInDocument(
            workoutID: checkIn.workoutID,
            day: checkIn.day,
            athleteID: checkIn.athleteID,
            feel: checkIn.feel,
            soreness: checkIn.soreness,
            note: checkIn.note,
            updatedAt: checkIn.updatedAt
        )
        write(document, to: teamRef.collection("checkIns").document(checkIn.documentID))
    }

    /// The coach's group assignments go on the athlete's member document, where their phone reads them.
    /// Only groups the coach changed are sent. An athlete with no gender on the team is shown as
    /// men on this phone, and that stand-in mustn't become a real assignment.
    private func pushAssignment(_ athlete: Athlete) {
        guard access.can(.roster), !athlete.isDeviceUser, let teamRef else { return }
        let synced = syncedGroups[athlete.athleteID]
        var fields: [String: Any] = [:]
        if athlete.eventGroupID != synced?.event { fields["eventGroupID"] = athlete.eventGroupID }
        if athlete.genderGroupID != synced?.gender { fields["genderGroupID"] = athlete.genderGroupID }
        // A name the coach added can be renamed too; it lives in the roster, not on a member.
        if athlete.isRosterOnly, athlete.name != syncedRosterNames[athlete.athleteID],
           !athlete.name.trimmingCharacters(in: .whitespaces).isEmpty {
            fields["name"] = String(athlete.name.prefix(80))
            syncedRosterNames[athlete.athleteID] = athlete.name
        }
        guard !fields.isEmpty else { return }
        syncedGroups[athlete.athleteID] = (athlete.eventGroupID, athlete.genderGroupID)
        let collection = athlete.isRosterOnly ? "roster" : "members"
        teamRef.collection(collection).document(athlete.athleteID).updateData(fields) { [log] error in
            // Roster athletes who never signed up have no member document to update.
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
            loggedByCoach: result.loggedByCoach,
            timingMethod: result.timingMethod?.rawValue,
            conditions: result.conditions
        )
    }

    /// Writes a document, unless it's the same as what was last sent or read.
    private func write<T: Encodable>(_ value: T, to reference: DocumentReference) {
        let path = reference.path
        guard remember(value, at: path) else { return }
        do {
            try reference.setData(from: value) { [log] error in
                if let error { log.error("Write to \(path, privacy: .public) failed: \(error.localizedDescription, privacy: .public)") }
            }
        } catch {
            log.error("Couldn't encode \(path, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    private func delete(_ path: String) {
        lastKnown[path] = nil
        // Only plan coaches remove plan documents; anyone can remove times the rules let them.
        guard access.can(.plan) || path.contains("/results/") else { return }
        db.document(path).delete { [log] error in
            if let error { log.error("Delete of \(path, privacy: .public) failed: \(error.localizedDescription, privacy: .public)") }
        }
        // A deleted session takes its logged times with it.
        if access.can(.plan), access.can(.timing), path.contains("/workouts/"), let teamRef {
            let workoutID = (path as NSString).lastPathComponent
            teamRef.collection("results").whereField("workoutID", isEqualTo: workoutID).getDocuments { snapshot, _ in
                snapshot?.documents.forEach { $0.reference.delete() }
            }
        }
    }

    /// Records a document's contents for a path. Returns whether they differ from last time.
    @discardableResult
    private func remember<T: Encodable>(_ value: T, at path: String) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(value) else { return true }
        if lastKnown[path] == data { return false }
        lastKnown[path] = data
        return true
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
        for template in (try? context.fetch(FetchDescriptor<WorkoutTemplate>())) ?? [] {
            paths[template.persistentModelID] = teamRef.collection("templates").document(template.syncID).path
        }
        for template in (try? context.fetch(FetchDescriptor<WeekTemplate>())) ?? [] {
            paths[template.persistentModelID] = teamRef.collection("templates").document(template.syncID).path
        }
        documentPaths = paths
        parentWorkout = parents
    }

    /// Rows saved before `syncID` existed can come out of the migration sharing one value.
    /// Give each its own before anything is sent.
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
        fix(WorkoutTemplate.self, \.syncID)
        fix(WeekTemplate.self, \.syncID)
        try? context.save()
    }

    /// Series are unique by name, which can hold characters a document ID can't.
    static func seriesID(_ name: String) -> String {
        SHA256.hash(data: Data(name.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    private func fetchOne<T: PersistentModel>(_ predicate: Predicate<T>) -> T? {
        var descriptor = FetchDescriptor<T>(predicate: predicate)
        descriptor.fetchLimit = 1
        return try? context?.fetch(descriptor).first
    }
}
