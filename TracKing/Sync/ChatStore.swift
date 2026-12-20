import Foundation
import FirebaseCore
import FirebaseFirestore

/// A team chat. The coach picks who's in it: the whole team, some groups, and/or hand-picked
/// athletes. Announcement chats are read-only for athletes. A direct message is one coach and
/// one athlete; either can start it. An athlete with youth protections gets a coaches chat
/// instead: the athlete and every coach on the team, never just one.
struct Chat: Identifiable, Hashable {
    var id: String
    var name: String
    var isAnnouncement: Bool
    var isWholeTeam: Bool
    /// For a direct message, its coach and athlete (account IDs); `nil` for group chats.
    var directCoachID: String?
    var directAthleteID: String?
    /// For an athlete's chat with their coaches: the athlete. Every coach is in it.
    var coachesAthleteID: String?
    /// Whether the athlete's parents can read their chat with their coaches.
    var includeParents = false
    /// Kept on record instead of deleted: read-only, listed under Archived.
    var isArchived = false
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
    var isCoachesChat: Bool { coachesAthleteID != nil }

    /// The one coaches chat per athlete.
    static func coachesID(athlete: String) -> String {
        "coaches_\(athlete)"
    }

    /// An athlete's chat with all of their coaches.
    static func coaches(athlete: String) -> Chat {
        var chat = Chat(id: coachesID(athlete: athlete), isWholeTeam: false, memberIDs: [athlete])
        chat.coachesAthleteID = athlete
        return chat
    }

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

    /// Whether a coach or athlete is in this chat. Coaches are in every group chat and coaches
    /// chat; a direct message is just its two people. Parents are worked out by `ChatStore`,
    /// from their athlete.
    func includes(_ member: ChatMember) -> Bool {
        if member.role == .parent { return false }
        if isDirect {
            return member.id == directCoachID || member.id == directAthleteID
        }
        if let coachesAthleteID {
            return member.role == .coach || member.id == coachesAthleteID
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
        if isCoachesChat { return includeParents ? "Athlete, parents, and coaches" : "Athlete and coaches" }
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
        if let coachesAthleteID {
            fields["kind"] = "coaches"
            fields["coachesAthleteID"] = coachesAthleteID
            fields["includeParents"] = includeParents
        }
        if isArchived { fields["isArchived"] = true }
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
        if data["kind"] as? String == "coaches" {
            coachesAthleteID = data["coachesAthleteID"] as? String
            includeParents = data["includeParents"] as? Bool ?? false
        }
        isArchived = data["isArchived"] as? Bool ?? false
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
    /// An athlete who may be under 18, so youth protections apply to chats they're in.
    var isMinor = false
    /// For a parent: the athlete they follow.
    var linkedAthleteID = ""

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
    /// High school, college, or personal training: decides who gets youth protections.
    private(set) var level: TeamLevel = .highSchool
    /// For a parent: the athlete they follow.
    @ObservationIgnored private(set) var linkedAthleteID: String?
    /// Athletes whose parent turned off coach messages to them.
    private(set) var noCoachMessages: Set<String> = []
    /// Chats this phone pinned to the top.
    private(set) var pinnedIDs: Set<String> = Set(UserDefaults.standard.stringArray(forKey: ChatStore.pinnedKey) ?? [])
    @ObservationIgnored private var memberListener: ListenerRegistration?
    @ObservationIgnored private var chatListener: ListenerRegistration?
    /// A parent's second chat query: their athlete's coaches chat, if the athlete added them.
    @ObservationIgnored private var parentChatListener: ListenerRegistration?
    @ObservationIgnored private var contactListener: ListenerRegistration?
    /// A parent's two queries' results, merged into `chats`.
    @ObservationIgnored private var parentAnnouncementChats: [Chat] = []
    @ObservationIgnored private var parentCoachesChats: [Chat] = []
    /// The audience values this athlete matches, so the chat query is redone when they change.
    @ObservationIgnored private var listeningTokens: [String] = []

    private static let lastOpenedKey = "ChatLastOpened"
    private static let pinnedKey = "ChatPinned"
    private var db: Firestore { Firestore.firestore() }

    var isCoach: Bool { role == .coach }
    var isParent: Bool { role == .parent }
    /// Coaches with chat permission make, edit, and delete chats, and review reports.
    var canManageChats: Bool { access.can(.chats) }

    /// Who can remove a message: its sender, the head coach and chat coaches, or any coach if an
    /// athlete sent it. The security rules check the same. Parents can't.
    func canDeleteMessage(from senderID: String) -> Bool {
        if isParent { return false }
        if senderID == uid || access.isHeadCoach || canManageChats { return true }
        return isCoach && members[senderID]?.role != .coach
    }
    var me: ChatMember? { uid.flatMap { members[$0] } }

    /// Chats with pinned ones first, then the newest message first.
    var sortedChats: [Chat] {
        chats.sorted {
            let pinned = (isPinned($0), isPinned($1))
            if pinned.0 != pinned.1 { return pinned.0 }
            return ($0.lastMessageAt ?? .distantPast) > ($1.lastMessageAt ?? .distantPast)
        }
    }

    func isPinned(_ chat: Chat) -> Bool { pinnedIDs.contains(chat.id) }

    func togglePin(_ chat: Chat) {
        if pinnedIDs.contains(chat.id) { pinnedIDs.remove(chat.id) } else { pinnedIDs.insert(chat.id) }
        UserDefaults.standard.set(Array(pinnedIDs), forKey: Self.pinnedKey)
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

    /// Whether this person posts in the chat at all: parents never do, athletes don't in
    /// announcements, and no one does in an archived chat. `postingBlock` covers the rest.
    func canPost(in chat: Chat) -> Bool {
        if isParent || chat.isArchived { return false }
        return isCoach || !chat.isAnnouncement
    }

    /// Whether someone is in a chat. A parent is in their athlete's announcement chats, and in
    /// their athlete's coaches chat if the athlete or a coach added parents.
    func isInChat(_ member: ChatMember, _ chat: Chat) -> Bool {
        guard member.role == .parent else { return chat.includes(member) }
        guard let athlete = members[member.linkedAthleteID] else { return false }
        if chat.isCoachesChat { return chat.includeParents && chat.coachesAthleteID == athlete.id }
        return chat.isAnnouncement && chat.includes(athlete)
    }

    /// Everyone in a chat: coaches first, then athletes, then parents, then by name.
    func audience(of chat: Chat) -> [ChatMember] {
        func rank(_ member: ChatMember) -> Int {
            switch member.role {
            case .coach: 0
            case .athlete: 1
            case .parent: 2
            }
        }
        return members.values
            .filter { isInChat($0, chat) }
            .sorted { (rank($0), $0.name) < (rank($1), $1.name) }
    }

    var athletes: [ChatMember] {
        members.values.filter { $0.role == .athlete }.sorted { $0.name < $1.name }
    }

    /// Coaches on the team.
    var coaches: [ChatMember] {
        members.values.filter { $0.role == .coach }.sorted { $0.name < $1.name }
    }

    // MARK: Youth protections

    /// Whether youth protections apply to an athlete: everyone on a high school team, and
    /// anyone who may be under 18 on any team.
    func isProtected(athleteID: String) -> Bool {
        level.protectsEveryAthlete || members[athleteID]?.isMinor == true
    }

    /// Whether youth protections apply to a chat: it has an athlete with them in it.
    func isProtected(_ chat: Chat) -> Bool {
        if level.protectsEveryAthlete { return true }
        if let athlete = chat.coachesAthleteID ?? chat.directAthleteID { return isProtected(athleteID: athlete) }
        return audience(of: chat).contains { $0.role == .athlete && $0.isMinor }
    }

    /// Messages in protected chats are kept on record: removing one hides it instead of deleting it.
    func keepsRecord(_ chat: Chat) -> Bool {
        isProtected(chat)
    }

    /// Why this person can't send in a chat right now, or `nil` if they can. Checked on top of
    /// `canPost`:
    /// - Chats with protected athletes need at least two coaches on the team. Announcements
    ///   only go one way, so one coach can post them.
    /// - A parent can turn off coach messages to their athlete.
    /// Quiet hours (9 PM to 5 AM) don't block: see `isQuietHours(in:)`.
    func postingBlock(in chat: Chat, at date: Date = .now) -> String? {
        guard canPost(in: chat), !isDemo else { return nil }
        guard isProtected(chat) else { return nil }
        if chat.isDirect {
            return "One-on-one chats are closed for this athlete. Messages go to the coaches chat, with at least two coaches."
        }
        if !chat.isAnnouncement && coaches.count < 2 {
            return isCoach
                ? "Chats with athletes need at least two coaches on the team, so no one messages an athlete alone. Invite an assistant coach in Profile > Coaches."
                : "Your team needs a second coach before chats open. Messages always go to at least two coaches. Ask your coach to invite one."
        }
        if isCoach, let athlete = chat.coachesAthleteID, noCoachMessages.contains(athlete) {
            return "A parent turned off coach messages to \(members[athlete]?.displayName ?? "this athlete"). Team announcements still reach them."
        }
        return nil
    }

    /// Quiet hours in a chat with protected athletes: messages wait until 5 AM, unless a coach
    /// sends one as urgent.
    func isQuietHours(in chat: Chat, at date: Date = .now) -> Bool {
        !isDemo && isProtected(chat) && !QuietHours.isOpen(at: date)
    }

    // MARK: Start and stop

    func start(teamID: String, uid: String, access: TeamAccess, level: TeamLevel, linkedAthleteID: String? = nil) {
        if SampleData.isDemo {
            startDemo(uid: uid, access: access)
            return
        }
        guard FirebaseApp.app() != nil else { return }
        guard self.teamID != teamID || self.uid != uid || self.access != access
                || self.level != level || self.linkedAthleteID != linkedAthleteID else { return }
        stop()
        self.teamID = teamID
        self.uid = uid
        self.access = access
        self.level = level
        self.linkedAthleteID = linkedAthleteID
        isActive = true

        memberListener = teamRef?.collection("members").addSnapshotListener { [weak self] snapshot, _ in
            guard let snapshot else { return }
            MainActor.assumeIsolated { self?.applyMembers(snapshot) }
        }
        if role == .coach {
            listenToChats(query: teamRef?.collection("chats"))
        }
        listenToContactPrefs()
    }

    func stop() {
        memberListener?.remove()
        chatListener?.remove()
        parentChatListener?.remove()
        contactListener?.remove()
        memberListener = nil
        chatListener = nil
        parentChatListener = nil
        contactListener = nil
        parentAnnouncementChats = []
        parentCoachesChats = []
        listeningTokens = []
        teamID = nil
        uid = nil
        linkedAthleteID = nil
        noCoachMessages = []
        chats = []
        members = [:]
        isActive = false
        isDemo = false
        demoMessages = [:]
    }

    /// Which athletes' parents turned off coach messages. Coaches see every athlete's; athletes
    /// and parents see only their own athlete's.
    private func listenToContactPrefs() {
        guard let teamRef else { return }
        let prefs = teamRef.collection("contactPrefs")
        let apply: ([QueryDocumentSnapshot]) -> Void = { [weak self] documents in
            self?.noCoachMessages = Set(documents.filter { $0.data()["noCoachMessages"] as? Bool == true }.map(\.documentID))
        }
        if isCoach {
            contactListener = prefs.addSnapshotListener { snapshot, _ in
                guard let snapshot else { return }
                MainActor.assumeIsolated { apply(snapshot.documents) }
            }
        } else if let athleteID = isParent ? linkedAthleteID : uid {
            contactListener = prefs.document(athleteID).addSnapshotListener { [weak self] snapshot, _ in
                MainActor.assumeIsolated {
                    let isOff = snapshot?.data()?["noCoachMessages"] as? Bool == true
                    self?.noCoachMessages = isOff ? [athleteID] : []
                }
            }
        }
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

        if SampleData.isAppStoreDemo {
            let demo = AppStoreDemo.chats(coachID: uid)
            self.members = Dictionary(demo.members.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            demoMessages = [:]
            chats = demo.chats.map { chat, messages in
                demoMessages[chat.id] = messages
                var chat = chat
                setLastMessage(of: &chat, to: messages.last)
                return chat
            }
            return
        }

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
    func postDemoMessage(_ text: String, media: ChatMedia? = nil, workout: WorkoutReference? = nil, in chatID: String) -> [ChatMessage] {
        guard let uid, let index = chats.firstIndex(where: { $0.id == chatID }) else { return demoMessages(in: chatID) }
        let message = ChatMessage(id: UUID().uuidString, text: text, senderID: uid, senderName: me?.name ?? "", sentAt: .now, media: media, workout: workout)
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
                genderGroupID: data["genderGroupID"] as? String ?? "",
                isMinor: BirthDate.isMinor(adultOn: data["adultOn"] as? String) ?? true,
                linkedAthleteID: data["athleteID"] as? String ?? ""
            )
        }
        self.members = members

        // A parent lists their athlete's announcement chats, and their athlete's coaches chat if
        // parents were added to it: two queries the security rules can check one by one.
        if role == .parent, let athleteID = linkedAthleteID, let athlete = members[athleteID] {
            let tokens = ["team", "group:\(athlete.eventGroupID)", "group:\(athlete.genderGroupID)", "athlete:\(athleteID)"]
            guard tokens != listeningTokens else { return }
            listeningTokens = tokens
            listenAsParent(athleteID: athleteID, tokens: tokens)
            return
        }

        // Athletes can only list the chats they're in, so ask by their groups and name.
        guard role == .athlete, let uid, let me = members[uid] else { return }
        let tokens = ["team", "group:\(me.eventGroupID)", "group:\(me.genderGroupID)", "athlete:\(uid)"]
        guard tokens != listeningTokens else { return }
        listeningTokens = tokens
        listenToChats(query: teamRef?.collection("chats").whereField("audience", arrayContainsAny: tokens))
    }

    private func listenAsParent(athleteID: String, tokens: [String]) {
        chatListener?.remove()
        parentChatListener?.remove()
        guard let chatsRef = teamRef?.collection("chats") else { return }
        chatListener = chatsRef
            .whereField("isAnnouncement", isEqualTo: true)
            .whereField("audience", arrayContainsAny: tokens)
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let snapshot else { return }
                MainActor.assumeIsolated {
                    self?.parentAnnouncementChats = snapshot.documents.map { Chat(id: $0.documentID, data: $0.data()) }
                    self?.mergeParentChats()
                }
            }
        parentChatListener = chatsRef
            .whereField("kind", isEqualTo: "coaches")
            .whereField("coachesAthleteID", isEqualTo: athleteID)
            .whereField("includeParents", isEqualTo: true)
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let snapshot else { return }
                MainActor.assumeIsolated {
                    self?.parentCoachesChats = snapshot.documents.map { Chat(id: $0.documentID, data: $0.data()) }
                    self?.mergeParentChats()
                }
            }
    }

    private func mergeParentChats() {
        chats = parentAnnouncementChats + parentCoachesChats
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

    /// Who this person can message: coaches message athletes, athletes message coaches.
    /// Parents don't start chats.
    var directMessagePeople: [ChatMember] {
        guard !isParent else { return [] }
        return members.values
            .filter { $0.id != uid && (isCoach ? $0.role == .athlete : $0.role == .coach) }
            .sorted { $0.displayName < $1.displayName }
    }

    /// The chat's title: the other person's name for a direct message, and for a coaches chat
    /// "Your Coaches" (the athlete) or "Jordan & Coaches" (everyone else).
    func title(of chat: Chat) -> String {
        if let athlete = chat.coachesAthleteID {
            if athlete == uid { return "Your Coaches" }
            return "\(members[athlete]?.displayName ?? "Former athlete") & Coaches"
        }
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

    /// Group chats, coaches chats, and direct messages this person is in, minus archived ones.
    var myChats: [Chat] {
        sortedChats.filter { !$0.isArchived && (!$0.isDirect || $0.otherPerson(than: uid) != nil) }
    }

    /// Chats kept on record instead of deleted.
    var archivedChats: [Chat] {
        sortedChats.filter(\.isArchived)
    }

    /// Other coaches' direct messages with athletes. Only the head coach sees these listed, so
    /// someone is always able to look over staff messages to minors.
    var staffDirectChats: [Chat] {
        guard access.isHeadCoach else { return [] }
        return sortedChats.filter { !$0.isArchived && $0.isDirect && $0.otherPerson(than: uid) == nil }
    }

    /// Opens the chat with someone, starting it if it's new. Returns its chat ID. An athlete
    /// with youth protections gets their coaches chat, never a one-on-one.
    func startDirectMessage(with personID: String, name: String = "") async throws -> String? {
        let athleteID: String? = isCoach ? personID : uid
        if let athleteID, isProtected(athleteID: athleteID) {
            return try await openCoachesChat(for: athleteID)
        }
        return try await startOneOnOne(with: personID, name: name)
    }

    /// An athlete's own chat with their coaches.
    func openMyCoachesChat() async throws -> String? {
        guard role == .athlete, let uid else { return nil }
        return try await openCoachesChat(for: uid)
    }

    /// Opens an athlete's chat with every coach, starting it if it's new.
    func openCoachesChat(for athleteID: String) async throws -> String? {
        guard !isParent else { return nil }
        let chat = Chat.coaches(athlete: athleteID)
        if chats.contains(where: { $0.id == chat.id }) { return chat.id }
        if isDemo {
            chats.append(chat)
            return chat.id
        }
        guard let uid, let ref = teamRef?.collection("chats").document(chat.id) else { return nil }
        var fields = chat.fields
        fields["createdBy"] = uid
        fields["createdAt"] = FieldValue.serverTimestamp()
        do {
            try await ref.setData(fields)
        } catch {
            guard (try? await ref.getDocument())?.exists == true else { throw error }
        }
        return chat.id
    }

    /// Lets the athlete's parents read their coaches chat, or stops it. The athlete or any coach.
    func setIncludeParents(_ include: Bool, in chat: Chat) async throws {
        guard chat.isCoachesChat, isCoach || chat.coachesAthleteID == uid else { return }
        if isDemo {
            if let index = chats.firstIndex(where: { $0.id == chat.id }) { chats[index].includeParents = include }
            return
        }
        try await teamRef?.collection("chats").document(chat.id).updateData(["includeParents": include])
    }

    /// A one-on-one chat between a coach and an adult athlete.
    private func startOneOnOne(with personID: String, name: String) async throws -> String? {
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

    /// Archives a chat: kept on record, read-only, listed under Archived.
    func archive(_ chat: Chat, _ isArchived: Bool = true) async throws {
        if isDemo, canManageChats {
            if let index = chats.firstIndex(where: { $0.id == chat.id }) { chats[index].isArchived = isArchived }
            return
        }
        guard canManageChats, let ref = teamRef?.collection("chats").document(chat.id) else { return }
        try await ref.updateData(["isArchived": isArchived])
    }

    /// Deletes a chat with its messages and read receipts. Chats with youth protections are
    /// archived instead, so their messages stay on record.
    func delete(_ chat: Chat) async throws {
        if keepsRecord(chat) {
            try await archive(chat)
            return
        }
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

    /// Removes a message: in a chat kept on record, it's hidden with a note of who removed it
    /// (the record stays); otherwise it's deleted.
    func removeMessage(_ messageID: String, in chatID: String) async throws {
        guard let ref = chatReference(id: chatID) else { return }
        guard let chat = chats.first(where: { $0.id == chatID }), keepsRecord(chat) else {
            try await Self.deleteMessage(messageID, in: ref)
            return
        }
        let newest = try await ref.collection("messages")
            .order(by: "sentAt", descending: true)
            .limit(to: 1)
            .getDocuments()
            .documents.first
        let batch = ref.firestore.batch()
        batch.updateData([
            "removedBy": uid ?? "",
            "removedByName": me?.name ?? "",
            "removedAt": FieldValue.serverTimestamp(),
        ], forDocument: ref.collection("messages").document(messageID))
        if newest?.documentID == messageID {
            batch.updateData([
                "lastMessageText": FieldValue.delete(),
                "lastSenderName": FieldValue.delete(),
            ], forDocument: ref)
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
