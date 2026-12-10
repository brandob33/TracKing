import Foundation
import FirebaseCore
import FirebaseFirestore

/// The coach's reading guide for imports: plain notes on how their sheets are laid out, their
/// shorthand, and where things go, e.g. "B = bands, always in the warm-up". Gemini reads it
/// before every document. It's shared by the team's coaches (`teams/{team}/importGuide/main`),
/// or kept on this phone for a coach without a team.
@MainActor
@Observable
final class ImportGuide {
    private(set) var text = ""
    private(set) var isLoaded = false
    /// The team's guide couldn't be fetched, so `text` may not be what's saved. Saving now would
    /// overwrite the coaches' guide with only what's here.
    private(set) var loadFailed = false

    private let teamID: String?
    private static let localKey = "ImportGuide"

    init(teamID: String?) {
        self.teamID = teamID
    }

    private var reference: DocumentReference? {
        guard let teamID, FirebaseApp.app() != nil, !SampleData.isDemo else { return nil }
        return Firestore.firestore().collection("teams").document(teamID).collection("importGuide").document("main")
    }

    func load() async {
        defer { isLoaded = true }
        guard let reference else {
            text = UserDefaults.standard.string(forKey: Self.localKey) ?? ""
            return
        }
        do {
            text = try await reference.getDocument().data()?["text"] as? String ?? ""
            loadFailed = false
        } catch {
            loadFailed = true
        }
    }

    func save(_ newText: String) async throws {
        if loadFailed {
            // Fetch it again so the editor can show what's saved, but don't overwrite it blind.
            await load()
            throw ImportGuideError.notLoaded
        }
        let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let reference else {
            UserDefaults.standard.set(trimmed, forKey: Self.localKey)
            text = trimmed
            return
        }
        try await reference.setData(["text": trimmed, "updatedAt": FieldValue.serverTimestamp()])
        text = trimmed
    }

    /// Adds a line the coach chose to remember from an import's questions, e.g.
    /// "WU-B means Warm Up Series B."
    func remember(_ line: String) async throws {
        let line = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if loadFailed { await load() }
        if loadFailed { throw ImportGuideError.notLoaded }
        guard !line.isEmpty, !text.contains(line) else { return }
        try await save(text.isEmpty ? line : text + "\n" + line)
    }

    enum ImportGuideError: LocalizedError {
        case notLoaded
        var errorDescription: String? {
            "Couldn't load your team's reading guide, so nothing was saved. Check your connection and try again."
        }
    }

    /// An example to start from, shown when the guide is empty.
    static let example = """
        Each column is a day, Monday to Sunday.
        Goal times are in parentheses: (13.5) 16.0 is pace per 100m, then the goal.
        B = bands. Bands go in the warm-up unless I write them under a drill.
        WU-A means Warm Up Series A.
        Hurdle mobility is its own section.
        """
}
