import Foundation
import FirebaseFirestore

/// A team's coaches, their invites, and athletes waiting to be approved, with what the head
/// coach (and roster coaches, for approvals) can change about them.
@MainActor
@Observable
final class StaffModel {
    struct Person: Identifiable, Hashable {
        let id: String
        let member: TeamMember

        var name: String { member.name.isEmpty ? "Unnamed" : member.name }
        var permissions: Set<CoachPermission> {
            Set((member.permissions ?? []).compactMap(CoachPermission.init))
        }
    }

    /// A single-use invite for an assistant coach. The code is the document ID.
    struct Invite: Identifiable, Hashable {
        let code: String
        let permissions: Set<CoachPermission>
        let expiresAt: Date
        let usedBy: String?
        var id: String { code }

        var isOpen: Bool { usedBy == nil && expiresAt > .now }
    }

    /// How long a new coach invite works.
    static let inviteLifetime: TimeInterval = 7 * 24 * 60 * 60

    private(set) var coaches: [Person] = []
    private(set) var pendingAthletes: [Person] = []
    private(set) var invites: [Invite] = []

    let teamID: String
    let access: TeamAccess
    @ObservationIgnored private var listeners: [any ListenerRegistration] = []

    private var db: Firestore { Firestore.firestore() }
    private var teamRef: DocumentReference { db.collection("teams").document(teamID) }

    init(teamID: String, access: TeamAccess) {
        self.teamID = teamID
        self.access = access
    }

    func start() {
        guard listeners.isEmpty else { return }
        listeners.append(teamRef.collection("members").addSnapshotListener { [weak self] snapshot, _ in
            guard let snapshot else { return }
            MainActor.assumeIsolated { self?.apply(members: snapshot) }
        })
        if access.isHeadCoach {
            listeners.append(teamRef.collection("coachInvites").addSnapshotListener { [weak self] snapshot, _ in
                guard let snapshot else { return }
                MainActor.assumeIsolated { self?.apply(invites: snapshot) }
            })
        }
    }

    func stop() {
        listeners.forEach { $0.remove() }
        listeners = []
    }

    private func apply(members snapshot: QuerySnapshot) {
        let people = snapshot.documents.compactMap { document in
            (try? document.data(as: TeamMember.self)).map { Person(id: document.documentID, member: $0) }
        }
        coaches = people.filter { $0.member.role == .coach }.sorted { $0.name < $1.name }
        pendingAthletes = people.filter { $0.member.role == .athlete && $0.member.isPending }.sorted { $0.name < $1.name }
    }

    private func apply(invites snapshot: QuerySnapshot) {
        invites = snapshot.documents.compactMap { document in
            let data = document.data()
            guard let expiresAt = (data["expiresAt"] as? Timestamp)?.dateValue() else { return nil }
            return Invite(
                code: document.documentID,
                permissions: Set((data["permissions"] as? [String] ?? []).compactMap(CoachPermission.init)),
                expiresAt: expiresAt,
                usedBy: data["usedBy"] as? String
            )
        }
        .sorted { $0.expiresAt > $1.expiresAt }
    }

    func isHeadCoach(_ person: Person, team: Team?) -> Bool {
        team?.headCoach == person.id
    }

    // MARK: Coaches (head coach)

    /// Makes a single-use invite that works for a week, with the permissions picked now.
    func createInvite(permissions: Set<CoachPermission>, createdBy uid: String) async throws -> String {
        let code = try await AuthModel.unusedCode(in: "coachInviteCodes", length: 8)
        let batch = db.batch()
        batch.setData([
            "permissions": permissions.map(\.rawValue).sorted(),
            "expiresAt": Timestamp(date: .now.addingTimeInterval(Self.inviteLifetime)),
            "createdBy": uid,
            "createdAt": FieldValue.serverTimestamp(),
        ], forDocument: teamRef.collection("coachInvites").document(code))
        batch.setData(["teamID": teamID], forDocument: db.collection("coachInviteCodes").document(code))
        try await batch.commit()
        return code
    }

    /// Cancels an invite so its code no longer works.
    func revoke(_ invite: Invite) async throws {
        let batch = db.batch()
        batch.deleteDocument(db.collection("coachInviteCodes").document(invite.code))
        batch.deleteDocument(teamRef.collection("coachInvites").document(invite.code))
        try await batch.commit()
    }

    func setPermissions(_ permissions: Set<CoachPermission>, for coach: Person) async throws {
        try await teamRef.collection("members").document(coach.id).updateData([
            "permissions": permissions.map(\.rawValue).sorted(),
        ])
    }

    func remove(_ person: Person) async throws {
        try await teamRef.collection("members").document(person.id).delete()
    }

    /// Hands the team to another coach. The old head coach stays on as a full-access assistant.
    func makeHeadCoach(_ coach: Person, replacing uid: String) async throws {
        let batch = db.batch()
        batch.updateData(["permissions": CoachPermission.allCases.map(\.rawValue)], forDocument: teamRef.collection("members").document(uid))
        batch.updateData(["headCoachID": coach.id], forDocument: teamRef)
        try await batch.commit()
    }

    // MARK: Athletes waiting to join (roster coaches)

    /// Lets an athlete in, in an event group, and links them to a name the coach added if one
    /// is picked. A linked name's group replaces this one (`claimRosterSpot`).
    func approve(_ athlete: Person, eventGroupID: String, rosterID: String?) async throws {
        let batch = db.batch()
        add(athlete, eventGroupID: eventGroupID, rosterID: rosterID, to: batch)
        try await batch.commit()
    }

    /// Lets every waiting athlete in at once, each in the group picked for them. Firestore
    /// batches hold up to 500 writes, and each athlete takes up to two.
    func approveAll(_ choices: [(Person, eventGroupID: String, rosterID: String?)]) async throws {
        for start in stride(from: 0, to: choices.count, by: 200) {
            let batch = db.batch()
            for (athlete, eventGroupID, rosterID) in choices[start..<min(start + 200, choices.count)] {
                add(athlete, eventGroupID: eventGroupID, rosterID: rosterID, to: batch)
            }
            try await batch.commit()
        }
    }

    private func add(_ athlete: Person, eventGroupID: String, rosterID: String?, to batch: WriteBatch) {
        batch.updateData(["status": FieldValue.delete(), "eventGroupID": eventGroupID],
                         forDocument: teamRef.collection("members").document(athlete.id))
        if let rosterID {
            RosterLink.link(rosterID: rosterID, to: athlete.id, teamID: teamID, in: batch)
        }
    }

    func decline(_ athlete: Person) async throws {
        try await remove(athlete)
    }

    // MARK: The join code (head coach)

    /// The event group new athletes start in.
    func setNewAthleteGroup(_ groupID: String) async throws {
        try await teamRef.updateData(["newAthleteGroupID": groupID])
    }

    /// Whether the code lets athletes straight in. Kept on the code's lookup too, so an
    /// athlete's phone knows before joining whether they'll need approval.
    func setAutoAccept(_ isOn: Bool, team: Team) async throws {
        let batch = db.batch()
        batch.updateData(["autoAcceptAthletes": isOn], forDocument: teamRef)
        batch.setData(["autoAcceptAthletes": isOn], forDocument: db.collection("joinCodes").document(team.joinCode), merge: true)
        try await batch.commit()
    }

    /// When the code stops working, or `nil` for never.
    func setCodeExpiry(_ date: Date?, team: Team) async throws {
        let value: Any = date.map { Timestamp(date: $0) } ?? FieldValue.delete()
        let batch = db.batch()
        batch.updateData(["joinCodeExpiresAt": value], forDocument: teamRef)
        batch.setData(["expiresAt": value], forDocument: db.collection("joinCodes").document(team.joinCode), merge: true)
        try await batch.commit()
    }

    /// Replaces the join code, so the old one (and any link with it) stops working. The new
    /// code keeps the team's approval setting and expiry length.
    func regenerateCode(team: Team, expiresAt: Date?) async throws {
        let code = try await AuthModel.unusedCode(in: "joinCodes")
        var lookup: [String: Any] = ["teamID": teamID, "autoAcceptAthletes": team.acceptsAthletesAutomatically]
        var teamUpdate: [String: Any] = ["joinCode": code]
        if let expiresAt {
            lookup["expiresAt"] = Timestamp(date: expiresAt)
            teamUpdate["joinCodeExpiresAt"] = Timestamp(date: expiresAt)
        } else {
            teamUpdate["joinCodeExpiresAt"] = FieldValue.delete()
        }
        let batch = db.batch()
        batch.updateData(teamUpdate, forDocument: teamRef)
        batch.setData(lookup, forDocument: db.collection("joinCodes").document(code))
        batch.deleteDocument(db.collection("joinCodes").document(team.joinCode))
        try await batch.commit()
    }
}

/// How long the athletes' join code works, picked by the head coach.
enum CodeLifetime: String, CaseIterable, Identifiable {
    case never, week, month, season

    var id: Self { self }

    var title: String {
        switch self {
        case .never: "Never Expires"
        case .week: "7 Days"
        case .month: "30 Days"
        case .season: "This Season"
        }
    }

    /// When a code made now would expire. A season runs about 4 months.
    func expiry(from start: Date = .now) -> Date? {
        let days: Int? = switch self {
        case .never: nil
        case .week: 7
        case .month: 30
        case .season: 120
        }
        return days.flatMap { Calendar.current.date(byAdding: .day, value: $0, to: start) }
    }
}
