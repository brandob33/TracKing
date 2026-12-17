import SwiftUI
import FirebaseFirestore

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
        .task(id: teamID) {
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
