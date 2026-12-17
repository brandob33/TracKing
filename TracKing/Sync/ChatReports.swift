import Foundation
import FirebaseFirestore

/// A chat message someone reported, waiting for a coach with chat permission to act on it.
struct ChatReport: Identifiable, Equatable {
    var id: String
    var chatID: String
    var messageID: String
    var messageText: String
    var senderID: String
    var senderName: String
    var reporterName: String
    var reason: String
    var note: String
    var createdAt: Date

    init(id: String, data: [String: Any]) {
        self.id = id
        chatID = data["chatID"] as? String ?? ""
        messageID = data["messageID"] as? String ?? ""
        messageText = data["messageText"] as? String ?? ""
        senderID = data["senderID"] as? String ?? ""
        senderName = data["senderName"] as? String ?? ""
        reporterName = data["reporterName"] as? String ?? ""
        reason = data["reason"] as? String ?? ""
        note = data["note"] as? String ?? ""
        createdAt = (data["createdAt"] as? Timestamp)?.dateValue() ?? .now
    }
}

/// Why someone reports a message. Minor Safety reports also go straight to TracKing as urgent
/// (the `alertOnReport` functions), whoever sent the message.
enum ReportReason: String, CaseIterable, Identifiable {
    case minorSafety = "Minor safety"
    case harassment = "Harassment or bullying"
    case inappropriate = "Inappropriate or sexual content"
    case hate = "Hate or threats"
    case spam = "Spam"
    case other = "Something else"

    var id: Self { self }

    /// A line under the reason, for the ones that need explaining.
    var detail: String? {
        switch self {
        case .minorSafety: "Sexual content involving someone under 18, grooming, or someone in danger. Goes straight to TracKing."
        default: nil
        }
    }
}

/// Reports that only TracKing (BurnsDev) reads, through the Firebase console: messages a coach
/// sent, so the coach never sees a report about themselves, and "Contact TracKing Safety" from
/// Profile. Top-level `safetyReports`, which no one can read in the app.
enum SafetyReports {
    static var collection: CollectionReference {
        Firestore.firestore().collection("safetyReports")
    }

    /// Sends a safety concern that isn't about one message, from Profile.
    static func contact(uid: String, name: String, role: AppRole, teamID: String?, reason: ReportReason,
                        note: String, notifyParents: Bool) async throws {
        var data: [String: Any] = [
            "kind": "contact",
            "reporterID": uid,
            "reporterName": name,
            "reporterRole": role.rawValue,
            "reason": reason.rawValue,
            "note": note.trimmingCharacters(in: .whitespacesAndNewlines),
            "notifyParents": notifyParents && role == .athlete,
            "status": "open",
            "createdAt": FieldValue.serverTimestamp(),
        ]
        if let teamID { data["teamID"] = teamID }
        try await collection.addDocument(data: data)
    }
}

extension ChatStore {
    /// Files a report about a message. A message from a coach goes only to TracKing, so the
    /// coach never sees it; anything else goes to the team's chat coaches (and Minor Safety
    /// reports reach TracKing too). Athletes can ask for their parents to be told.
    func report(_ message: ChatMessage, in chatID: String, reason: ReportReason, note: String,
                notifyParents: Bool = false) async throws {
        // Demo chats aren't on a real team, so a report has nowhere to go. Say so instead of
        // looking like it was sent.
        if isDemo {
            throw NSError(domain: "TracKing", code: 0, userInfo: [NSLocalizedDescriptionKey:
                "Reports aren't sent in demo mode. Turn off demo mode (or use Profile > Contact TracKing Safety) to test report emails."])
        }
        guard let uid, let teamID else { return }
        let aboutCoach = members[message.senderID]?.role == .coach
        let reports = aboutCoach
            ? SafetyReports.collection
            : Firestore.firestore().collection("teams").document(teamID).collection("reports")
        var data: [String: Any] = [
            "chatID": chatID,
            "messageID": message.id,
            "messageText": message.text,
            "senderID": message.senderID,
            "senderName": message.senderName,
            "reporterID": uid,
            "reporterName": me?.name ?? "",
            "reason": reason.rawValue,
            "note": note.trimmingCharacters(in: .whitespacesAndNewlines),
            "status": "open",
            "createdAt": FieldValue.serverTimestamp(),
            "notifyParents": notifyParents && me?.role == .athlete,
        ]
        if aboutCoach {
            data["kind"] = "message"
            data["teamID"] = teamID
        }
        try await reports.addDocument(data: data)
    }
}

/// Open reports, for coaches with chat permission, with what they can do about each.
@MainActor
@Observable
final class ChatReportsModel {
    private(set) var reports: [ChatReport] = []

    private let teamID: String
    @ObservationIgnored private var listener: (any ListenerRegistration)?
    private var reportsRef: CollectionReference {
        Firestore.firestore().collection("teams").document(teamID).collection("reports")
    }

    init(teamID: String) {
        self.teamID = teamID
    }

    func start() {
        guard listener == nil else { return }
        listener = reportsRef.whereField("status", isEqualTo: "open").addSnapshotListener { [weak self] snapshot, _ in
            guard let snapshot else { return }
            MainActor.assumeIsolated {
                self?.reports = snapshot.documents
                    .map { ChatReport(id: $0.documentID, data: $0.data()) }
                    .sorted { $0.createdAt > $1.createdAt }
            }
        }
    }

    func stop() {
        listener?.remove()
        listener = nil
    }

    /// Removes the reported message for everyone and closes the report. In a chat kept on record
    /// it's hidden, not deleted (see `ChatStore.removeMessage`).
    func deleteMessage(_ report: ChatReport, store: ChatStore) async throws {
        // A bad ID would crash Firestore's path builder, so a malformed report is only closed.
        guard Self.isDocumentID(report.chatID), Self.isDocumentID(report.messageID) else {
            try await resolve(report, action: "dismissed")
            return
        }
        try await store.removeMessage(report.messageID, in: report.chatID)
        try await resolve(report, action: "deleted")
    }

    private static func isDocumentID(_ id: String) -> Bool {
        !id.isEmpty && !id.contains("/")
    }

    /// Closes the report without changing the message.
    func dismiss(_ report: ChatReport) async throws {
        try await resolve(report, action: "dismissed")
    }

    private func resolve(_ report: ChatReport, action: String) async throws {
        try await reportsRef.document(report.id).updateData([
            "status": "resolved",
            "action": action,
            "resolvedAt": FieldValue.serverTimestamp(),
        ])
    }
}
