import Foundation
import FirebaseCore
import FirebaseFirestore

/// A team chat. The coach picks who's in it: the whole team, some groups, and/or hand-picked
/// athletes. Announcement chats are read-only for athletes. A direct message is one coach and
/// one athlete; either can start it.
struct Chat: Identifiable, Hashable {
    var id: String
    var name: String
    var isAnnouncement: Bool
    var isWholeTeam: Bool
    /// For a direct message, its coach and athlete (account IDs); `nil` for group chats.
    var directCoachID: String?
    var directAthleteID: String?
    /// Event or gender group IDs, e.g. "shortSprint" or "women".
    var groupIDs: [String]
    /// Athletes added by name, by account ID.
    var memberIDs: [String]
    var lastMessageText: String?
    var lastSenderName: String?
    var lastSenderID: String?
    var lastMessageAt: Date?

    /// What the security rules check: "team", "group:<id>", or "athlete:<uid>".
    var audience: [String] {
        (isWholeTeam ? ["team"] : []) + groupIDs.map { "group:\($0)" } + memberIDs.map { "athlete:\($0)" }
    }

    var isDirect: Bool { directCoachID != nil && directAthleteID != nil }

    /// The one document per coach and athlete pair, so starting a conversation twice opens the same one.
    static func directID(coach: String, athlete: String) -> String {
        "dm_\(coach)_\(athlete)"
    }

    /// A direct message between this coach and athlete.
    static func direct(coach: String, athlete: String) -> Chat {
        var chat = Chat(id: directID(coach: coach, athlete: athlete), isWholeTeam: false, memberIDs: [athlete])
        chat.directCoachID = coach
        chat.directAthleteID = athlete
        return chat
    }

    /// In a direct message, the other person.
    func otherPerson(than uid: String?) -> String? {
        guard isDirect else { return nil }
        return uid == directCoachID ? directAthleteID : directCoachID
    }

    /// Whether someone on the team is in this chat. Coaches are in every group chat; a direct
    /// message is just its two people.
    func includes(_ member: ChatMember) -> Bool {
        if isDirect {
            return member.id == directCoachID || member.id == directAthleteID
        }
        return member.role == .coach
            || isWholeTeam
            || memberIDs.contains(member.id)
            || groupIDs.contains(member.eventGroupID)
            || groupIDs.contains(member.genderGroupID)
    }

    /// e.g. "Whole team", or "Short Sprints, Women, +2 athletes".
    func audienceSummary(eventGroupNames: [String: String]) -> String {
        if isDirect { return "Direct message" }
        if isWholeTeam { return "Whole team" }
        var parts = groupIDs.map { TrainingGroup.name(for: $0, eventGroupNames: eventGroupNames) }
        if !memberIDs.isEmpty {
            parts.append(memberIDs.count == 1 ? "1 athlete" : "\(memberIDs.count) athletes")
        }
        return parts.isEmpty ? "Coaches only" : parts.formatted(.list(type: .and, width: .narrow))
    }

    var fields: [String: Any] {
        var fields: [String: Any] = [
            "name": name,
            "isAnnouncement": isAnnouncement,
            "isWholeTeam": isWholeTeam,
            "groupIDs": groupIDs,
            "memberIDs": memberIDs,
            "audience": audience,
        ]
        if let directCoachID, let directAthleteID {
            fields["kind"] = "direct"
            fields["directCoachID"] = directCoachID
            fields["directAthleteID"] = directAthleteID
        }
        return fields
    }

    init(id: String = UUID().uuidString, name: String = "", isAnnouncement: Bool = false, isWholeTeam: Bool = true, groupIDs: [String] = [], memberIDs: [String] = []) {
        self.id = id
        self.name = name
        self.isAnnouncement = isAnnouncement
        self.isWholeTeam = isWholeTeam
        self.groupIDs = groupIDs
        self.memberIDs = memberIDs
    }

    init(id: String, data: [String: Any]) {
        self.id = id
        name = data["name"] as? String ?? ""
        isAnnouncement = data["isAnnouncement"] as? Bool ?? false
        isWholeTeam = data["isWholeTeam"] as? Bool ?? false
        groupIDs = data["groupIDs"] as? [String] ?? []
        memberIDs = data["memberIDs"] as? [String] ?? []
        if data["kind"] as? String == "direct" {
            directCoachID = data["directCoachID"] as? String
            directAthleteID = data["directAthleteID"] as? String
        }
        lastMessageText = data["lastMessageText"] as? String
        lastSenderName = data["lastSenderName"] as? String
        lastSenderID = data["lastSenderID"] as? String
        lastMessageAt = (data["lastMessageAt"] as? Timestamp)?.dateValue()
    }
}

/// Someone on the team, as chat sees them.
struct ChatMember: Identifiable, Hashable {
    var id: String
    var name: String
    var role: AppRole
    var eventGroupID: String = ""
    var genderGroupID: String = ""

    var displayName: String { name.isEmpty ? "Unnamed" : name }
}

/// Keeps the team's chats and members up to date from Firestore. Messages are loaded per
/// chat by `ChatThreadModel`, only while that chat is open.
@MainActor
@Observable
final class ChatStore {
    private(set) var chats: [Chat] = []
    private(set) var members: [String: ChatMember] = [:]
    private(set) var isActive = false
    /// When this phone last opened each chat, for unread dots.
    private var lastOpened: [String: Date] = UserDefaults.standard.dictionary(forKey: ChatStore.lastOpenedKey) as? [String: Date] ?? [:]

    @ObservationIgnored private(set) var teamID: String?
    @ObservationIgnored private(set) var uid: String?
    @ObservationIgnored private(set) var access: TeamAccess = .athlete
    private var role: AppRole { access.role }
    @ObservationIgnored private var memberListener: ListenerRegistration?
    @ObservationIgnored private var chatListener: ListenerRegistration?
    /// The audience values this athlete matches, so the chat query is redone when they change.
    @ObservationIgnored private var listeningTokens: [String] = []

    private static let lastOpenedKey = "ChatLastOpened"
    private var db: Firestore { Firestore.firestore() }

    var isCoach: Bool { role == .coach }
    /// Coaches with chat permission make, edit, and delete chats, and review reports.
    var canManageChats: Bool { access.can(.chats) }

    /// Who can delete a message: its sender, the head coach and chat coaches, or any coach if an
    /// athlete sent it. The security rules check the same.
    func canDeleteMessage(from senderID: String) -> Bool {
        if senderID == uid || access.isHeadCoach || canManageChats { return true }
        return isCoach && members[senderID]?.role != .coach
    }
    var me: ChatMember? { uid.flatMap { members[$0] } }

    /// Chats with the newest message first.
    var sortedChats: [Chat] {
        chats.sorted { ($0.lastMessageAt ?? .distantPast) > ($1.lastMessageAt ?? .distantPast) }
    }

    var unreadCount: Int { chats.filter(isUnread).count }

    func isUnread(_ chat: Chat) -> Bool {
        guard let last = chat.lastMessageAt, chat.lastSenderID != uid else { return false }
        return last > (lastOpened[chat.id] ?? .distantPast)
    }

    /// Forgets which chats were read, e.g. after leaving a team.
    func forgetReadState() {
        lastOpened = [:]
        UserDefaults.standard.removeObject(forKey: Self.lastOpenedKey)
    }

    func markOpened(_ chat: Chat) {
        lastOpened[chat.id] = max(chat.lastMessageAt ?? .now, .now)
        UserDefaults.standard.set(lastOpened, forKey: Self.lastOpenedKey)
    }

    func canPost(in chat: Chat) -> Bool {
        isCoach || !chat.isAnnouncement
    }

    /// Everyone in a chat, coaches first, then by name.
    func audience(of chat: Chat) -> [ChatMember] {
        members.values
            .filter(chat.includes)
            .sorted { ($0.role == .coach ? 0 : 1, $0.name) < ($1.role == .coach ? 0 : 1, $1.name) }
    }

    var athletes: [ChatMember] {
        members.values.filter { $0.role == .athlete }.sorted { $0.name < $1.name }
    }

    // MARK: Start and stop

    func start(teamID: String, uid: String, access: TeamAccess) {
        if SampleData.isDemo {
            startDemo(uid: uid, access: access)
            return
        }
        guard FirebaseApp.app() != nil else { return }
        guard self.teamID != teamID || self.uid != uid || self.access != access else { return }
        stop()
        self.teamID = teamID
        self.uid = uid
        self.access = access
        isActive = true

        memberListener = teamRef?.collection("members").addSnapshotListener { [weak self] snapshot, _ in
            guard let snapshot else { return }
            MainActor.assumeIsolated { self?.applyMembers(snapshot) }
        }
        if role == .coach {
            listenToChats(query: teamRef?.collection("chats"))
        }
    }

    func stop() {
        memberListener?.remove()
        chatListener?.remove()
        memberListener = nil
        chatListener = nil
        listeningTokens = []
        teamID = nil
        uid = nil
        chats = []
        members = [:]
        isActive = false
        isDemo = false
        demoMessages = [:]
    }

    // MARK: Demo mode

    /// Demo mode: a team chat kept on this phone only, with the sample roster as members.
    /// Messages the coach sends stay here until the app closes; nothing reaches Firestore.
    @ObservationIgnored private(set) var isDemo = false
    @ObservationIgnored private var demoMessages: [String: [ChatMessage]] = [:]

    private func startDemo(uid: String, access: TeamAccess) {
        guard !isDemo || self.uid != uid || self.access != access else { return }
        stop()
        self.uid = uid
        self.access = access
        isDemo = true
        isActive = true

        var members = [uid: ChatMember(id: uid, name: "Coach", role: .coach)]
        for athlete in SampleData.roster() {
            let id = "demo.\(athlete.name.lowercased())"
            members[id] = ChatMember(id: id, name: athlete.name, role: .athlete, eventGroupID: athlete.eventGroupID, genderGroupID: athlete.genderGroupID)
        }
        self.members = members

        let start = Date.now.addingTimeInterval(-2 * 3600)
        let messages = [
            ChatMessage(id: "demo1", text: "Practice at 1:30 tomorrow. Bring spikes.", senderID: uid, senderName: "Coach", sentAt: start),
            ChatMessage(id: "demo2", text: "Track or grass?", senderID: "demo.jordan", senderName: "Jordan", sentAt: start.addingTimeInterval(600)),
            ChatMessage(id: "demo3", text: "Track. Meet at the far turn.", senderID: uid, senderName: "Coach", sentAt: start.addingTimeInterval(900)),
            ChatMessage(id: "demo4", text: "👍", senderID: "demo.marcus", senderName: "Marcus", sentAt: start.addingTimeInterval(1200)),
        ]
        demoMessages = ["demo.team": messages]
        var team = Chat(id: "demo.team", name: "Team")
        setLastMessage(of: &team, to: messages.last)
        chats = [team]
    }

    func demoMessages(in chatID: String) -> [ChatMessage] {
        demoMessages[chatID] ?? []
    }

    /// Adds a message to a demo chat and returns the chat's messages.
    func postDemoMessage(_ text: String, media: ChatMedia? = nil, in chatID: String) -> [ChatMessage] {
        guard let uid, let index = chats.firstIndex(where: { $0.id == chatID }) else { return demoMessages(in: chatID) }
        let message = ChatMessage(id: UUID().uuidString, text: text, senderID: uid, senderName: me?.name ?? "", sentAt: .now, media: media)
        demoMessages[chatID, default: []].append(message)
        setLastMessage(of: &chats[index], to: message)
        markOpened(chats[index])
        return demoMessages(in: chatID)
    }

    /// Removes a message from a demo chat and returns the chat's messages.
    func deleteDemoMessage(_ message: ChatMessage, in chatID: String) -> [ChatMessage] {
        demoMessages[chatID]?.removeAll { $0.id == message.id }
        if let index = chats.firstIndex(where: { $0.id == chatID }) {
            setLastMessage(of: &chats[index], to: demoMessages[chatID]?.last)
        }
        return demoMessages(in: chatID)
    }

    private func setLastMessage(of chat: inout Chat, to message: ChatMessage?) {
        chat.lastMessageText = message.map { String($0.summary.prefix(200)) }
        chat.lastSenderName = message?.senderName
        chat.lastSenderID = message?.senderID
        chat.lastMessageAt = message?.sentAt
    }

    private var teamRef: DocumentReference? {
        teamID.map { db.collection("teams").document($0) }
    }

    private func applyMembers(_ snapshot: QuerySnapshot) {
        var members: [String: ChatMember] = [:]
        // Athletes waiting for approval aren't on the team yet.
        for document in snapshot.documents where document.data()["status"] as? String != TeamMember.pending {
            let data = document.data()
            members[document.documentID] = ChatMember(
                id: document.documentID,
                name: data["name"] as? String ?? "",
                role: AppRole(rawValue: data["role"] as? String ?? "") ?? .athlete,
                eventGroupID: data["eventGroupID"] as? String ?? "",
                genderGroupID: data["genderGroupID"] as? String ?? ""
            )
        }
        self.members = members

        // Athletes can only list the chats they're in, so ask by their groups and name.
        guard role == .athlete, let uid, let me = members[uid] else { return }
        let tokens = ["team", "group:\(me.eventGroupID)", "group:\(me.genderGroupID)", "athlete:\(uid)"]
        guard tokens != listeningTokens else { return }
        listeningTokens = tokens
        listenToChats(query: teamRef?.collection("chats").whereField("audience", arrayContainsAny: tokens))
    }

    private func listenToChats(query: Query?) {
        chatListener?.remove()
        chatListener = query?.addSnapshotListener { [weak self] snapshot, _ in
            guard let snapshot else { return }
            MainActor.assumeIsolated {
                self?.chats = snapshot.documents.map { Chat(id: $0.documentID, data: $0.data()) }
            }
        }
    }

    // MARK: Direct messages

    /// Who this person can message directly: coaches message athletes, athletes message coaches.
    var directMessagePeople: [ChatMember] {
        members.values
            .filter { $0.id != uid && ($0.role == .coach) != isCoach }
            .sorted { $0.displayName < $1.displayName }
    }

    /// The chat's title: the other person's name for a direct message.
    func title(of chat: Chat) -> String {
        if let other = chat.otherPerson(than: uid) {
            return members[other]?.displayName ?? "Former team member"
        }
        // A coach looking at another coach's direct message sees both names.
        if chat.isDirect {
            let names = [chat.directCoachID, chat.directAthleteID].compactMap { $0.flatMap { members[$0]?.displayName } }
            return names.joined(separator: " & ")
        }
        return chat.name
    }

    /// Group chats, and direct messages this person is in.
    var myChats: [Chat] {
        sortedChats.filter { !$0.isDirect || $0.otherPerson(than: uid) != nil }
    }

    /// Other coaches' direct messages with athletes. Only the head coach sees these listed, so
    /// someone is always able to look over staff messages to minors.
    var staffDirectChats: [Chat] {
        guard access.isHeadCoach else { return [] }
        return sortedChats.filter { $0.isDirect && $0.otherPerson(than: uid) == nil }
    }

    /// Opens the direct message with someone, starting it if it's new. Returns its chat ID.
    func startDirectMessage(with personID: String, name: String = "") async throws -> String? {
        // The demo roster isn't on a real team, so add them to the demo chat as they're messaged.
        if isDemo, members[personID] == nil {
            members[personID] = ChatMember(id: personID, name: name, role: isCoach ? .athlete : .coach)
        }
        guard let uid, let person = members[personID], person.role != role else { return nil }
        let chat = isCoach ? Chat.direct(coach: uid, athlete: personID) : Chat.direct(coach: personID, athlete: uid)
        if chats.contains(where: { $0.id == chat.id }) { return chat.id }
        if isDemo {
            chats.append(chat)
            return chat.id
        }
        guard let ref = teamRef?.collection("chats").document(chat.id) else { return nil }
        var fields = chat.fields
        fields["createdBy"] = uid
        fields["createdAt"] = FieldValue.serverTimestamp()
        do {
            try await ref.setData(fields)
        } catch {
            // The other person may have just started it; then it's there to open.
            guard (try? await ref.getDocument())?.exists == true else { throw error }
        }
        return chat.id
    }

    // MARK: Coach edits

    func save(_ chat: Chat) async throws {
        if isDemo, canManageChats {
            if let index = chats.firstIndex(where: { $0.id == chat.id }) {
                var updated = chat
                setLastMessage(of: &updated, to: demoMessages[chat.id]?.last)
                chats[index] = updated
            } else {
                chats.append(chat)
            }
            return
        }
        guard canManageChats, let uid, let ref = teamRef?.collection("chats").document(chat.id) else { return }
        if chats.contains(where: { $0.id == chat.id }) {
            try await ref.updateData(chat.fields)
        } else {
            var fields = chat.fields
            fields["createdBy"] = uid
            fields["createdAt"] = FieldValue.serverTimestamp()
            try await ref.setData(fields)
        }
    }

    /// Deletes a chat with its messages and read receipts.
    func delete(_ chat: Chat) async throws {
        if isDemo, canManageChats {
            chats.removeAll { $0.id == chat.id }
            demoMessages[chat.id] = nil
            return
        }
        guard canManageChats, let ref = teamRef?.collection("chats").document(chat.id) else { return }
        try await Self.deleteChat(ref)
    }

    /// Removes a chat document and everything under it, a batch at a time.
    static func deleteChat(_ ref: DocumentReference) async throws {
        for collection in ["messages", "reads"] {
            let documents = try await ref.collection(collection).getDocuments().documents
            for chunk in stride(from: 0, to: documents.count, by: 400) {
                let batch = ref.firestore.batch()
                documents[chunk..<min(chunk + 400, documents.count)].forEach { batch.deleteDocument($0.reference) }
                try await batch.commit()
            }
        }
        try await ref.delete()
    }

    /// Deletes one message. If it's the chat's newest, the chat list's preview of it is cleared
    /// too, so deleted text doesn't linger there.
    static func deleteMessage(_ messageID: String, in chatRef: DocumentReference) async throws {
        let newest = try await chatRef.collection("messages")
            .order(by: "sentAt", descending: true)
            .limit(to: 1)
            .getDocuments()
            .documents.first
        let batch = chatRef.firestore.batch()
        batch.deleteDocument(chatRef.collection("messages").document(messageID))
        if newest?.documentID == messageID {
            batch.updateData([
                "lastMessageText": FieldValue.delete(),
                "lastSenderName": FieldValue.delete(),
            ], forDocument: chatRef)
        }
        try await batch.commit()
    }

    func chatReference(id: String) -> DocumentReference? {
        teamRef?.collection("chats").document(id)
    }

    // MARK: Previews

    static func preview(role: AppRole = .coach) -> ChatStore {
        let store = ChatStore()
        store.uid = "coach"
        store.access = role == .coach ? .headCoach : .athlete
        store.isActive = true
        store.members = [
            "coach": ChatMember(id: "coach", name: "Coach Burns", role: .coach),
            "ava": ChatMember(id: "ava", name: "Ava", role: .athlete, eventGroupID: "shortHurdles", genderGroupID: "women"),
            "devon": ChatMember(id: "devon", name: "Devon", role: .athlete, eventGroupID: "longSprint", genderGroupID: "men"),
            "jordan": ChatMember(id: "jordan", name: "Jordan", role: .athlete, eventGroupID: "shortSprint", genderGroupID: "women"),
            "marcus": ChatMember(id: "marcus", name: "Marcus", role: .athlete, eventGroupID: "shortSprint", genderGroupID: "men"),
        ]
        var team = Chat(id: "team", name: "Team Announcements", isAnnouncement: true)
        team.lastMessageText = "Bus leaves at 7:15 sharp tomorrow."
        team.lastSenderName = "Coach Burns"
        team.lastSenderID = "coach"
        team.lastMessageAt = .now.addingTimeInterval(-3600)
        var sprints = Chat(id: "sprints", name: "Sprinters", isWholeTeam: false, groupIDs: ["shortSprint", "longSprint"])
        sprints.lastMessageText = "Who has the blocks?"
        sprints.lastSenderName = "Marcus"
        sprints.lastSenderID = "marcus"
        sprints.lastMessageAt = .now.addingTimeInterval(-120)
        var direct = Chat.direct(coach: "coach", athlete: "jordan")
        direct.lastMessageText = "Is my hamstring OK to run tomorrow?"
        direct.lastSenderName = "Jordan"
        direct.lastSenderID = "jordan"
        direct.lastMessageAt = .now.addingTimeInterval(-600)
        store.chats = [team, sprints, direct]
        return store
    }
}
