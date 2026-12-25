import SwiftUI
import SwiftData

/// A screen can redraw once more with a session, set, or athlete that was just deleted, e.g. when
/// another coach deletes it, before the screen above takes it away. Reading anything from a deleted
/// object crashes the app, so every view that's handed one checks `isGone` before reading it.
extension PersistentModel {
    /// Whether this was deleted. Safe to ask of a deleted object, unlike everything else.
    var isGone: Bool {
        modelContext == nil || isDeleted
    }
}

extension Array where Element: PersistentModel {
    var hasGone: Bool { contains { $0.isGone } }
    var withoutGone: [Element] { filter { !$0.isGone } }
}

extension GroupSession {
    var isGone: Bool {
        workout.isGone || personalAthlete?.isGone == true || athletes.hasGone
    }
}

/// Takes the place of a screen whose session, set, or athlete was deleted while it was open.
struct RemovedView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ContentUnavailableView {
            Label("No Longer Here", systemImage: "trash")
        } description: {
            Text("This was deleted while you had it open.")
        } actions: {
            Button("Close") { dismiss() }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.screenBackground)
    }
}

#Preview {
    RemovedView()
}
