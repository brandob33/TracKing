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

/// Why someone reports a message.
enum ReportReason: String, CaseIterable, Identifiable {
    case harassment = "Harassment or bullying"
    case inappropriate = "Inappropriate or sexual content"
    case hate = "Hate or threats"
    case spam = "Spam"
    case other = "Something else"

    var id: Self { self }
}

extension ChatStore {
    /// Files a report about a message for the team's chat coaches to review.
    func report(_ message: ChatMessage, in chatID: String, reason: ReportReason, note: String) async throws {
        guard let uid, let teamID else { return }
        let reports = Firestore.firestore().collection("teams").document(teamID).collection("reports")
        try await reports.addDocument(data: [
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
        ])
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

    /// Deletes the reported message for everyone and closes the report.
    func deleteMessage(_ report: ChatReport) async throws {
        // A bad ID would crash Firestore's path builder, so a malformed report is only closed.
        guard Self.isDocumentID(report.chatID), Self.isDocumentID(report.messageID) else {
            try await resolve(report, action: "dismissed")
            return
        }
        let chat = Firestore.firestore().collection("teams").document(teamID).collection("chats").document(report.chatID)
        try await ChatStore.deleteMessage(report.messageID, in: chat)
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
