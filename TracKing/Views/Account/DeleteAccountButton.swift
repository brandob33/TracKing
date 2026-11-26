import SwiftUI
import SwiftData
import AuthenticationServices

/// "Delete Account" for the Team and Profile tabs. Confirms first, says what goes with the
/// account, then clears this phone's copy of the team once the account is gone.
struct DeleteAccountButton: View {
    @Environment(AuthModel.self) private var auth
    @Environment(\.modelContext) private var modelContext

    @State private var isConfirming = false
    @State private var isDeleting = false
    @State private var errorMessage: String?

    var body: some View {
        Button(role: .destructive) {
            isConfirming = true
        } label: {
            if isDeleting {
                HStack {
                    ProgressView()
                    Text("Deleting Account…")
                }
            } else {
                Label("Delete Account", systemImage: "trash")
            }
        }
        .disabled(isDeleting)
        .confirmationDialog("Delete your account?", isPresented: $isConfirming, titleVisibility: .visible) {
            Button("Delete Account", role: .destructive) {
                Task { await delete() }
            }
        } message: {
            Text(message)
        }
        .alert(
            "Couldn't Delete Your Account",
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var message: String {
        if auth.deletesTeam {
            "This deletes your account and your team, including every workout and logged time. Your athletes keep their accounts but will need to join a new team. This can't be undone."
        } else {
            "This deletes your account, takes you off your team, and deletes the times you logged yourself. Times your coach logged for you stay with the team without your name. This can't be undone."
        }
    }

    private func delete() async {
        isDeleting = true
        defer { isDeleting = false }
        do {
            try await auth.deleteAccount()
            TeamSync.shared.stop()
            LocalData.eraseAll(in: modelContext)
        } catch let error as ASAuthorizationError where error.code == .canceled {
            // Closed Apple's sheet: nothing was deleted, and that isn't an error worth showing.
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

enum LocalData {
    /// Clears this phone's copy of everything, after the account is deleted, and leaves it like
    /// a new install.
    @MainActor
    static func eraseAll(in context: ModelContext) {
        try? context.delete(model: RepResult.self)
        try? context.delete(model: WorkoutSet.self)
        try? context.delete(model: WorkoutUnit.self)
        try? context.delete(model: Workout.self)
        try? context.delete(model: TrainingWeek.self)
        try? context.delete(model: RoutineSeries.self)
        try? context.delete(model: Athlete.self)
        try? context.delete(model: EventGroup.self)
        UserDefaults.standard.removeObject(forKey: "trackBoard.snapshot")

        EventGroup.defaults().forEach { context.insert($0) }
        context.insert(Athlete(isDeviceUser: true))
        try? context.save()
    }
}
