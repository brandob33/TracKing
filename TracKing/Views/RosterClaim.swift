import SwiftUI
import FirebaseFirestore
import FirebaseFunctions

/// A roster coach linking a name they added to an athlete who joined, or undoing it.
enum RosterLink {
    /// Links an unclaimed name to an athlete. The server (`claimRosterSpot`) moves the name's
    /// times and attendance to them and puts them in the name's group.
    static func link(rosterID: String, to athleteID: String, teamID: String) async throws {
        try await rosterRef(rosterID, teamID: teamID)
            .updateData(["claimedBy": athleteID, "claimedAt": FieldValue.serverTimestamp()])
    }

    /// Adds linking a name to a batch, e.g. when approving an athlete.
    static func link(rosterID: String, to athleteID: String, teamID: String, in batch: WriteBatch) {
        batch.updateData(["claimedBy": athleteID, "claimedAt": FieldValue.serverTimestamp()],
                         forDocument: rosterRef(rosterID, teamID: teamID))
    }

    /// Puts the name back on the roster with the times that moved when it was linked. Anything
    /// logged since stays with the athlete.
    static func unlink(athleteID: String, teamID: String) async throws {
        _ = try await Functions.functions().httpsCallable("unlinkRosterSpot")
            .call(["teamID": teamID, "athleteID": athleteID])
    }

    /// The unclaimed name that matches an athlete's name, ignoring capitals, accents, and extra
    /// spaces, if exactly one does.
    static func match(for name: String, in names: [Athlete]) -> Athlete? {
        let key = words(name)
        guard !key.isEmpty else { return nil }
        let matches = names.filter { words($0.name) == key }
        return matches.count == 1 ? matches.first : nil
    }

    /// The name to suggest linking: an exact match, or else the one name that starts the same
    /// way, e.g. "Brandon" and "Brandon Burns", or "Brandon B" and "Brandon Burns". Partial
    /// matches can be wrong, so they're only suggested, never linked without the coach seeing them.
    static func suggestion(for name: String, in names: [Athlete]) -> (name: Athlete, isExact: Bool)? {
        if let exact = match(for: name, in: names) { return (exact, true) }
        let key = words(name)
        guard !key.isEmpty else { return nil }
        let partial = names.filter { isPartialMatch(key, words($0.name)) }
        return partial.count == 1 ? (partial[0], false) : nil
    }

    /// Same first name, and each later word of the shorter name starts the matching word of the
    /// longer one.
    private static func isPartialMatch(_ a: [String], _ b: [String]) -> Bool {
        guard !a.isEmpty, !b.isEmpty, a != b, a[0] == b[0] else { return false }
        let (short, long) = a.count <= b.count ? (a, b) : (b, a)
        return zip(short, long).allSatisfy { $1.hasPrefix($0) }
    }

    private static func words(_ name: String) -> [String] {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
    }

    private static func rosterRef(_ rosterID: String, teamID: String) -> DocumentReference {
        Firestore.firestore().collection("teams").document(teamID).collection("roster").document(rosterID)
    }
}

/// Names the coach added before athletes had the app. A new athlete picks theirs once, and the
/// server moves the times the coach logged for it to their account (`claimRosterSpot`).
@Observable
final class RosterClaimModel {
    struct Name: Identifiable, Hashable {
        let id: String
        let name: String
    }

    private(set) var names: [Name] = []
    private(set) var isClaiming = false
    private(set) var claimedName: String?
    var errorMessage: String?

    private var teamID: String?

    /// Loads the unclaimed names, once per team.
    func load(teamID: String) async {
        guard self.teamID != teamID else { return }
        self.teamID = teamID
        let snapshot = try? await Firestore.firestore()
            .collection("teams").document(teamID).collection("roster")
            .whereField("claimedBy", isEqualTo: NSNull())
            .getDocuments()
        names = (snapshot?.documents ?? [])
            .compactMap { document in
                (document.data()["name"] as? String).map { Name(id: document.documentID, name: $0) }
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func claim(_ name: Name, uid: String) async {
        guard let teamID else { return }
        isClaiming = true
        defer { isClaiming = false }
        do {
            try await Firestore.firestore()
                .collection("teams").document(teamID).collection("roster").document(name.id)
                .updateData(["claimedBy": uid, "claimedAt": FieldValue.serverTimestamp()])
            claimedName = name.name
            names = []
            Haptics.success()
        } catch {
            errorMessage = "That name couldn't be claimed. Someone may have claimed it already. Ask your coach to check the roster."
        }
    }
}

/// A new athlete picks their event group, so the coach can approve them in one tap. While
/// waiting for approval they can change it; once on the team they pick once, if still
/// unassigned. Either way the coach can change it later.
struct GroupPickCard: View {
    @Environment(AuthModel.self) private var auth
    @State private var groups: [(id: String, name: String)] = []
    @State private var selection = ""
    @State private var isSaving = false
    @State private var errorMessage: String?

    private var teamID: String? { auth.account?.teamID }
    private var member: TeamMember? { auth.member }
    private var isPending: Bool { member?.isPending == true }
    private var savedGroupID: String { member?.eventGroupID ?? "" }

    /// Waiting for approval, or on the team with no group and no pick yet.
    private var isShown: Bool {
        guard auth.account?.role == .athlete, let member, teamID != nil, !SampleData.isDemo, !groups.isEmpty else { return false }
        return member.isPending || (member.eventGroupID.isEmpty && member.choseOwnGroup != true)
    }

    var body: some View {
        Group {
            if isShown {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "person.3.fill")
                            .font(.title3)
                            .foregroundStyle(Theme.blue)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Which group are you in?")
                                .font(.cardTitle)
                            Text(isPending
                                 ? "Pick yours so your coach can approve you in one tap. They can change it later."
                                 : "You'll see your group's workouts. Your coach can change it later.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Picker("Event Group", selection: $selection) {
                        ForEach(groups, id: \.id) { Text($0.name).tag($0.id) }
                    }
                    .pickerStyle(.menu)
                    .tint(Theme.blue)
                    if isPending, !savedGroupID.isEmpty, selection == savedGroupID {
                        Label("Saved. Your coach will see it with your request.", systemImage: "checkmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(Theme.go)
                    } else {
                        Button {
                            save()
                        } label: {
                            Group {
                                if isSaving { ProgressView() } else { Text("That's My Group") }
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.blue)
                        .disabled(selection.isEmpty || isSaving)
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                .padding(14)
                .cardSurface()
            }
        }
        .task(id: teamID) { await loadGroups() }
    }

    private func loadGroups() async {
        guard let teamID, !SampleData.isDemo else { return }
        let snapshot = try? await Firestore.firestore()
            .collection("teams").document(teamID).collection("eventGroups")
            .getDocuments()
        groups = (snapshot?.documents ?? [])
            .map { (id: $0.documentID, name: $0.data()["name"] as? String ?? "Group", order: $0.data()["order"] as? Int ?? 0) }
            .sorted { $0.order < $1.order }
            .map { (id: $0.id, name: $0.name) }
        let ids = groups.map(\.id)
        if ids.contains(savedGroupID) {
            selection = savedGroupID
        } else {
            selection = auth.team?.newAthleteGroup(from: ids) ?? ids.first ?? ""
        }
    }

    private func save() {
        guard let teamID, let uid = auth.uid, !selection.isEmpty else { return }
        let groupID = selection
        isSaving = true
        errorMessage = nil
        Task {
            do {
                try await Firestore.firestore()
                    .collection("teams").document(teamID).collection("members").document(uid)
                    .updateData(["eventGroupID": groupID, "choseOwnGroup": true])
                Haptics.success()
            } catch {
                errorMessage = "Couldn't save your group. Check your connection and try again."
            }
            isSaving = false
        }
    }
}

/// On a new athlete's Today screen: "Is your name on the roster?" Hidden once they claim a
/// name, say none is theirs, or there are none to claim.
struct RosterClaimCard: View {
    @Environment(AuthModel.self) private var auth
    @State private var model = RosterClaimModel()
    @State private var isPicking = false
    @AppStorage("rosterClaim.dismissedTeam") private var dismissedTeam = ""

    private var teamID: String? { auth.account?.teamID }

    private var isEligible: Bool {
        auth.account?.role == .athlete && auth.member?.rosterID == nil && auth.member?.isPending == false
            && teamID != nil && teamID != dismissedTeam && !SampleData.isDemo
    }

    var body: some View {
        Group {
            if let claimed = model.claimedName {
                Label("You're \(claimed). Your coach's times for you are moving to your account.", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.go)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .cardSurface()
            } else if isEligible, !model.names.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "person.crop.circle.badge.checkmark")
                            .font(.title2)
                            .foregroundStyle(Theme.blue)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Is your name on the roster?")
                                .font(.cardTitle)
                            Text("Your coach may have added you already. Pick your name to keep any times they logged.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Button("Find My Name") { isPicking = true }
                            .buttonStyle(.borderedProminent)
                        Button("Not on It") { dismissedTeam = teamID ?? "" }
                            .buttonStyle(.bordered)
                    }
                    .controlSize(.regular)
                }
                .padding(14)
                .cardSurface()
            }
        }
        .animation(.snappy, value: model.names)
        .animation(.snappy, value: model.claimedName)
        // Runs again when a coach approves them, since a waiting athlete isn't eligible yet.
        .task(id: "\(teamID ?? "")|\(isEligible)") {
            guard isEligible, let teamID else { return }
            await model.load(teamID: teamID)
        }
        .sheet(isPresented: $isPicking) {
            RosterClaimSheet(model: model)
        }
    }
}

private struct RosterClaimSheet: View {
    let model: RosterClaimModel

    @Environment(\.dismiss) private var dismiss
    @Environment(AuthModel.self) private var auth
    @State private var search = ""
    @State private var confirming: RosterClaimModel.Name?

    private var shown: [RosterClaimModel.Name] {
        search.isEmpty ? model.names : model.names.filter { $0.name.localizedStandardContains(search) }
    }

    var body: some View {
        NavigationStack {
            List(shown) { name in Group {
                Button {
                    confirming = name
                } label: {
                    HStack {
                        Text(name.name)
                            .foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .searchable(text: $search, prompt: "Your name")
            .overlay {
                if shown.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
            .navigationTitle("Find Your Name")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .disabled(model.isClaiming)
            .confirmationDialog(
                "Are you \(confirming?.name ?? "")?",
                isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                titleVisibility: .visible,
                presenting: confirming
            ) { name in
                Button("Yes, That's Me") {
                    guard let uid = auth.uid else { return }
                    Task {
                        await model.claim(name, uid: uid)
                        if model.errorMessage == nil { dismiss() }
                    }
                }
            } message: { _ in
                Text("Times your coach logged for this name move to your account. You can only claim one name.")
            }
            .alert("Couldn't Claim", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.errorMessage ?? "")
            }
        }
    }
}
