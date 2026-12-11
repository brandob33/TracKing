import Foundation
import FirebaseFirestore

/// One chat message. `sentAt` is the server's time once it arrives; until then, the phone's.
struct ChatMessage: Identifiable, Hashable {
    var id: String
    var text: String
    var senderID: String
    var senderName: String
    var sentAt: Date
    /// A photo or video, if the message has one. The text can be empty then.
    var media: ChatMedia?

    /// What the message says in previews, reports, and copies.
    var summary: String {
        text.isEmpty ? (media?.summary ?? "") : text
    }
}

/// The messages and read receipts of one open chat, kept live from Firestore.
///
/// Read receipts are one document per person (`reads/{uid}`) holding when they last had the
/// chat open. A message counts as seen by everyone whose last read is at or after it.
@MainActor
@Observable
final class ChatThreadModel {
    static let maxLength = 2000
    /// How many of the latest messages to load.
    private static let messageLimit = 300

    let chatID: String
    private(set) var messages: [ChatMessage] = []
    /// When each person last read the chat, by account ID.
    private(set) var reads: [String: Date] = [:]

    @ObservationIgnored private let store: ChatStore
    @ObservationIgnored private var listeners: [ListenerRegistration] = []
    /// Whether the chat is on screen, so new messages are marked read as they arrive.
    @ObservationIgnored private var isVisible = false
    /// The newest message this phone has already marked read. A read receipt's time is the
    /// server's, and the phone's guess at it can be earlier than the message, so the time alone
    /// can't tell whether it's already been marked.
    @ObservationIgnored private var markedMessageID: String?

    init(chatID: String, store: ChatStore) {
        self.chatID = chatID
        self.store = store
    }

    /// The chat as it is now, so a rename or new members show while it's open. `nil` once deleted.
    var chat: Chat? {
        store.chats.first { $0.id == chatID }
    }

    var canPost: Bool {
        chat.map(store.canPost) ?? false
    }

    // MARK: Listening

    func start() {
        isVisible = true
        if store.isDemo {
            messages = store.demoMessages(in: chatID)
            if let chat { store.markOpened(chat) }
            return
        }
        guard listeners.isEmpty, let ref = store.chatReference(id: chatID) else { return }
        listeners.append(ref.collection("messages")
            .order(by: "sentAt")
            .limit(toLast: Self.messageLimit)
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let snapshot else { return }
                MainActor.assumeIsolated { self?.apply(messages: snapshot) }
            })
        listeners.append(ref.collection("reads").addSnapshotListener { [weak self] snapshot, _ in
            guard let snapshot else { return }
            MainActor.assumeIsolated { self?.apply(reads: snapshot) }
        })
    }

    func stop() {
        isVisible = false
        listeners.forEach { $0.remove() }
        listeners = []
    }

    private func apply(messages snapshot: QuerySnapshot) {
        messages = snapshot.documents.map { document in
            // Estimate the time of a message still on its way, so it sorts and shows now.
            let data = document.data(with: .estimate)
            return ChatMessage(
                id: document.documentID,
                text: data["text"] as? String ?? "",
                senderID: data["senderID"] as? String ?? "",
                senderName: data["senderName"] as? String ?? "",
                sentAt: (data["sentAt"] as? Timestamp)?.dateValue() ?? .now,
                media: ChatMedia(data: data["media"] as? [String: Any])
            )
        }
        markRead()
    }

    private func apply(reads snapshot: QuerySnapshot) {
        var reads: [String: Date] = [:]
        for document in snapshot.documents {
            if let readAt = (document.data(with: .estimate)["readAt"] as? Timestamp)?.dateValue() {
                reads[document.documentID] = readAt
            }
        }
        self.reads = reads
        markRead()
    }

    /// Records that this person has seen everything so far, if anything's new.
    private func markRead() {
        guard isVisible, let uid = store.uid, let ref = store.chatReference(id: chatID), let newest = messages.last else { return }
        if let chat { store.markOpened(chat) }
        guard markedMessageID != newest.id else { return }
        markedMessageID = newest.id
        if let mine = reads[uid], mine >= newest.sentAt { return }
        reads[uid] = newest.sentAt
        ref.collection("reads").document(uid).setData([
            "name": store.me?.name ?? "",
            "readAt": FieldValue.serverTimestamp(),
        ])
    }

    // MARK: Sending

    /// Whether a photo or video is uploading, so the composer can show it.
    private(set) var isSendingMedia = false

    func send(_ text: String) {
        Task { try? await send(text, attachment: nil) }
    }

    /// Sends a message, with a photo or video if there is one. The file uploads first, so the
    /// message only appears once its attachment is ready to show.
    func send(_ text: String, attachment: ChatAttachment?) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= Self.maxLength, canPost, !trimmed.isEmpty || attachment != nil else { return }
        if store.isDemo {
            let media = try attachment.map(ChatMediaStorage.saveLocally)
            messages = store.postDemoMessage(trimmed, media: media, in: chatID)
            return
        }
        guard let uid = store.uid, let teamID = store.teamID, let ref = store.chatReference(id: chatID) else { return }

        var media: ChatMedia?
        if let attachment {
            isSendingMedia = true
            defer { isSendingMedia = false }
            media = try await ChatMediaStorage.upload(attachment, teamID: teamID, chatID: chatID, uid: uid)
        }

        let name = store.me?.name ?? ""
        var fields: [String: Any] = [
            "text": trimmed,
            "senderID": uid,
            "senderName": name,
            "sentAt": FieldValue.serverTimestamp(),
        ]
        if let media { fields["media"] = media.fields }
        let preview = trimmed.isEmpty ? (media?.summary ?? "") : trimmed
        let batch = ref.firestore.batch()
        batch.setData(fields, forDocument: ref.collection("messages").document())
        batch.updateData([
            "lastMessageText": String(preview.prefix(200)),
            "lastSenderName": name,
            "lastSenderID": uid,
            "lastMessageAt": FieldValue.serverTimestamp(),
        ], forDocument: ref)
        try await batch.commit()
    }

    func canDelete(_ message: ChatMessage) -> Bool {
        store.canDeleteMessage(from: message.senderID)
    }

    func delete(_ message: ChatMessage) {
        guard canDelete(message) else { return }
        if store.isDemo {
            messages = store.deleteDemoMessage(message, in: chatID)
            return
        }
        guard let ref = store.chatReference(id: chatID) else { return }
        Task { try? await ChatStore.deleteMessage(message.id, in: ref) }
    }

    // MARK: Read receipts

    func isMine(_ message: ChatMessage) -> Bool {
        message.senderID == store.uid
    }

    /// Everyone else in the chat who has seen the message, with when they last read it.
    func seenBy(_ message: ChatMessage) -> [(member: ChatMember, readAt: Date)] {
        recipients(of: message)
            .compactMap { member in
                reads[member.id].flatMap { $0 >= message.sentAt ? (member, $0) : nil }
            }
            .sorted { $0.readAt > $1.readAt }
    }

    /// Everyone else in the chat who hasn't seen the message yet.
    func notSeenBy(_ message: ChatMessage) -> [ChatMember] {
        recipients(of: message).filter { member in
            guard let readAt = reads[member.id] else { return true }
            return readAt < message.sentAt
        }
    }

    private func recipients(of message: ChatMessage) -> [ChatMember] {
        guard let chat else { return [] }
        return store.audience(of: chat).filter { $0.id != message.senderID }
    }

    // MARK: Previews

    static func preview(store: ChatStore) -> ChatThreadModel {
        let model = ChatThreadModel(chatID: "sprints", store: store)
        let start = Date.now.addingTimeInterval(-1800)
        model.messages = [
            ChatMessage(id: "1", text: "Meet at the far turn for warm-up.", senderID: "coach", senderName: "Coach Burns", sentAt: start),
            ChatMessage(id: "2", text: "On my way, 5 min out", senderID: "jordan", senderName: "Jordan", sentAt: start.addingTimeInterval(300)),
            ChatMessage(id: "3", text: "Who has the blocks?", senderID: "marcus", senderName: "Marcus", sentAt: start.addingTimeInterval(600)),
            ChatMessage(id: "4", text: "In the shed. Bring two sets out please.", senderID: "coach", senderName: "Coach Burns", sentAt: start.addingTimeInterval(900)),
        ]
        model.reads = ["jordan": start.addingTimeInterval(1000), "marcus": start.addingTimeInterval(950)]
        return model
    }
}
