import SwiftUI
import SwiftData

/// The Chat tab: every chat this person is in, newest message first. Coaches add chats here.
struct ChatListView: View {
    @Environment(ChatStore.self) private var store
    @Environment(AuthModel.self) private var auth
    @Environment(\.eventGroupNames) private var eventGroupNames
    @State private var isAddingChat = false
    @State private var isStartingDirect = false
    @State private var path = NavigationPath()
    /// Open message reports, watched for coaches who manage chats.
    @State private var reports: ChatReportsModel?
    @State private var search = ""
    @State private var filter = ChatFilter.all
    @State private var errorMessage: String?

    private enum Destination: Hashable {
        case reports, blocked
    }

    /// Ways to narrow a long chat list, for coaches with many groups.
    enum ChatFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case unread = "Unread"
        case groups = "Groups"
        case athletes = "Athletes"
        case announcements = "Announcements"

        var id: Self { self }
    }

    private var openReportCount: Int { reports?.reports.count ?? 0 }

    /// Chats matching the search (chat names, and athletes in them) and the filter.
    private var shownChats: [Chat] {
        store.myChats.filter { chat in
            switch filter {
            case .all: break
            case .unread: guard store.isUnread(chat) else { return false }
            case .groups: guard !chat.isAnnouncement && !chat.isDirect && !chat.isCoachesChat else { return false }
            case .athletes: guard chat.isDirect || chat.isCoachesChat else { return false }
            case .announcements: guard chat.isAnnouncement else { return false }
            }
            guard !search.isEmpty else { return true }
            if store.title(of: chat).localizedCaseInsensitiveContains(search) { return true }
            if chat.lastMessageText?.localizedCaseInsensitiveContains(search) == true { return true }
            return store.audience(of: chat).contains { $0.role == .athlete && $0.displayName.localizedCaseInsensitiveContains(search) }
        }
    }

    /// With no search or filter, coaches see chats in sections: pinned, announcements, group
    /// chats under their event group, then athletes' chats.
    private var sections: [(title: String, chats: [Chat])] {
        let chats = shownChats
        guard store.isCoach, search.isEmpty, filter == .all, chats.count > 6 else { return [("", chats)] }
        var result: [(String, [Chat])] = []
        let pinned = chats.filter(store.isPinned)
        if !pinned.isEmpty { result.append(("Pinned", pinned)) }
        let rest = chats.filter { !store.isPinned($0) }
        let announcements = rest.filter(\.isAnnouncement)
        if !announcements.isEmpty { result.append(("Announcements", announcements)) }
        let groups = rest.filter { !$0.isAnnouncement && !$0.isDirect && !$0.isCoachesChat }
        let byGroup = Dictionary(grouping: groups) { chat -> String in
            if chat.isWholeTeam { return "Whole Team" }
            guard let first = chat.groupIDs.first else { return "Other Chats" }
            return TrainingGroup.name(for: first, eventGroupNames: eventGroupNames)
        }
        for key in byGroup.keys.sorted(by: { ($0 == "Whole Team" ? "" : $0) < ($1 == "Whole Team" ? "" : $1) }) {
            result.append((key, byGroup[key] ?? []))
        }
        let athletes = rest.filter { $0.isDirect || $0.isCoachesChat }
        if !athletes.isEmpty { result.append(("Athletes", athletes)) }
        return result
    }

    var body: some View {
        NavigationStack(path: $path) {
            List { Group {
                if store.isCoach && store.isActive {
                    Picker("Show", selection: $filter) {
                        ForEach(ChatFilter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.menu)
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
                ForEach(sections, id: \.title) { section in
                    Section {
                        ForEach(section.chats) { chat in
                            row(chat)
                        }
                    } header: {
                        if !section.title.isEmpty { Text(section.title) }
                    }
                }
                if !store.archivedChats.isEmpty && search.isEmpty && filter == .all {
                    Section {
                        ForEach(store.archivedChats) { chat in
                            row(chat)
                        }
                    } header: {
                        Text("Archived")
                    } footer: {
                        Text("Archived chats are read-only and kept on record.")
                    }
                }
                if !store.staffDirectChats.isEmpty {
                    Section {
                        ForEach(store.staffDirectChats) { chat in
                            row(chat)
                        }
                    } header: {
                        Text("Staff Direct Messages")
                    } footer: {
                        Text("Other coaches' direct messages with athletes. As head coach, you can read them.")
                    }
                }
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .overlay {
                if !store.isActive {
                    ContentUnavailableView(
                        "Chat Is Off",
                        systemImage: "bubble.left.and.bubble.right",
                        description: Text("Join a team to chat with your coach and teammates.")
                    )
                } else if store.chats.isEmpty {
                    ContentUnavailableView(
                        "No Chats Yet",
                        systemImage: "bubble.left.and.bubble.right",
                        description: Text(store.canManageChats
                            ? "Start a chat for the whole team, a group, or a few athletes."
                            : store.isParent
                                ? "Your athlete's team announcements show up here, and their chat with their coaches if they add you."
                                : "Chats your coach adds you to will show up here.")
                    )
                }
            }
            .navigationTitle("Chat")
            .searchable(text: $search, prompt: store.isCoach ? "Search chats and athletes" : "Search chats")
            .navigationDestination(for: String.self) { chatID in
                ChatThreadView(chatID: chatID)
            }
            .navigationDestination(for: Destination.self) { destination in
                switch destination {
                case .reports:
                    if let reports { ChatReportsView(model: reports) }
                case .blocked:
                    BlockedPeopleView()
                }
            }
            .toolbar {
                if store.isActive {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            if store.canManageChats {
                                NavigationLink(value: Destination.reports) {
                                    Label(openReportCount > 0 ? "Reports (\(openReportCount))" : "Reports", systemImage: "exclamationmark.bubble")
                                }
                            }
                            NavigationLink(value: Destination.blocked) {
                                Label("Blocked People", systemImage: "hand.raised")
                            }
                        } label: {
                            Image(systemName: openReportCount > 0 ? "exclamationmark.bubble.fill" : "ellipsis.circle")
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(openReportCount > 0 ? Theme.rest : Theme.blue)
                        }
                        .accessibilityLabel(openReportCount > 0 ? "Chat options, \(openReportCount) open reports" : "Chat options")
                    }
                }
                if store.isActive && !store.isParent {
                    ToolbarItem(placement: .primaryAction) {
                        if store.canManageChats {
                            Menu("New", systemImage: "square.and.pencil") {
                                Button("New Group Chat", systemImage: "bubble.left.and.bubble.right") { isAddingChat = true }
                                Button("Message an Athlete", systemImage: "person") { isStartingDirect = true }
                            }
                        } else if store.isCoach {
                            Button("Message an Athlete", systemImage: "square.and.pencil") { isStartingDirect = true }
                        } else if store.isProtected(athleteID: store.uid ?? "") {
                            // Athletes with youth protections message all of their coaches at once.
                            Button("Message Your Coaches", systemImage: "square.and.pencil") { openCoachesChat() }
                        } else {
                            Button("New Message", systemImage: "square.and.pencil") { isStartingDirect = true }
                        }
                    }
                }
            }
            .task {
                // Ask for notifications the first time chat is opened, when they mean something.
                if store.isActive { await NotificationPermission.requestIfNeeded() }
            }
            .onChange(of: NotificationRouter.shared.pendingChatID, initial: true) { _, chatID in
                // A tapped notification opens its chat.
                guard let chatID else { return }
                path = NavigationPath([chatID])
                NotificationRouter.shared.pendingChatID = nil
            }
            .onAppear {
                guard reports == nil, store.canManageChats, let teamID = store.teamID else { return }
                let model = ChatReportsModel(teamID: teamID)
                model.start()
                reports = model
            }
            .sheet(isPresented: $isAddingChat) {
                ChatEditorView(chat: nil)
            }
            .sheet(isPresented: $isStartingDirect) {
                NewDirectMessageView { chatID in
                    isStartingDirect = false
                    path.append(chatID)
                }
            }
        }
    }

    /// An athlete's chat with all of their coaches. Before the first one opens, they're told
    /// every coach will be in it.
    private func openCoachesChat() {
        errorMessage = nil
        Task {
            do {
                if let chatID = try await store.openMyCoachesChat() { path.append(chatID) }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func row(_ chat: Chat) -> some View {
        let fromBlocked = chat.lastSenderID.map(auth.blockedIDs.contains) ?? false
        return NavigationLink(value: chat.id) {
            ChatRow(
                chat: chat,
                title: store.title(of: chat),
                isPinned: store.isPinned(chat),
                isUnread: store.isUnread(chat) && !fromBlocked,
                summary: chat.audienceSummary(eventGroupNames: eventGroupNames),
                isFromBlocked: fromBlocked
            )
        }
        .swipeActions(edge: .leading) {
            Button(store.isPinned(chat) ? "Unpin" : "Pin", systemImage: store.isPinned(chat) ? "pin.slash" : "pin") {
                store.togglePin(chat)
            }
            .tint(Theme.goldText)
        }
    }
}

/// Pick someone to message directly: athletes pick a coach, coaches pick an athlete.
private struct NewDirectMessageView: View {
    let onOpen: (String) -> Void
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var errorMessage: String?
    @State private var isStarting = false

    private var people: [ChatMember] {
        let all = store.directMessagePeople
        guard !search.isEmpty else { return all }
        return all.filter { $0.displayName.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            List { Group {
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
                Section {
                ForEach(people) { person in
                    Button {
                        start(with: person)
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(person.displayName)
                                if store.isCoach && store.isProtected(athleteID: person.id) {
                                    Text("Opens their chat with every coach")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } icon: {
                            Image(systemName: "person.crop.circle")
                        }
                    }
                    .disabled(isStarting)
                }
                } footer: {
                    if store.isCoach && store.coaches.count < 2 && store.level.protectsEveryAthlete {
                        Text("Chats with athletes open once your team has a second coach.")
                    }
                }
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .overlay {
                if store.directMessagePeople.isEmpty {
                    ContentUnavailableView(
                        store.isCoach ? "No Athletes Yet" : "No Coaches Yet",
                        systemImage: "person.2",
                        description: Text(store.isCoach ? "Athletes who join your team show up here." : "Your team's coaches show up here.")
                    )
                }
            }
            .searchable(text: $search)
            .navigationTitle(store.isCoach ? "Message an Athlete" : "Message a Coach")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func start(with person: ChatMember) {
        isStarting = true
        errorMessage = nil
        Task {
            defer { isStarting = false }
            do {
                if let chatID = try await store.startDirectMessage(with: person.id) {
                    onOpen(chatID)
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct ChatRow: View {
    let chat: Chat
    let title: String
    var isPinned = false
    let isUnread: Bool
    let summary: String
    /// The latest message is from someone this person blocked, so its text isn't shown.
    var isFromBlocked = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: chat.isArchived ? "archivebox.fill" : chat.isCoachesChat ? "person.2.fill" : chat.isDirect ? "person.fill" : chat.isAnnouncement ? "megaphone.fill" : "bubble.left.and.bubble.right.fill")
                .font(.body)
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(chat.isArchived ? Color.gray : (chat.isDirect || chat.isCoachesChat) ? Theme.goldText : chat.isAnnouncement ? Theme.navy : Theme.blue, in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption)
                            .foregroundStyle(Theme.goldText)
                            .accessibilityLabel("Pinned")
                    }
                    Text(title)
                        .font(.body.weight(isUnread ? .bold : .semibold))
                        .lineLimit(1)
                    Spacer()
                    if let last = chat.lastMessageAt {
                        Text(last, format: Calendar.current.isDateInToday(last) ? .dateTime.hour().minute() : .dateTime.month(.abbreviated).day())
                            .font(.caption)
                            .foregroundStyle(isUnread ? Theme.blue : .secondary)
                    }
                }
                HStack(alignment: .top) {
                    Group {
                        if isFromBlocked {
                            Text("Message hidden")
                                .italic()
                        } else if let text = chat.lastMessageText {
                            // In a direct message, the other person's name is already the title.
                            Text(chat.isDirect && chat.lastSenderName == title ? text : "\(chat.lastSenderName ?? ""): \(text)")
                        } else {
                            Text(summary)
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(isUnread ? .primary : .secondary)
                    .lineLimit(2)
                    Spacer()
                    if isUnread {
                        Circle()
                            .fill(Theme.blue)
                            .frame(width: 10, height: 10)
                            .padding(.top, 4)
                            .accessibilityLabel("Unread")
                    }
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Making and editing chats

/// The coach's form for a chat: its name, whether athletes can post, and who's in it.
struct ChatEditorView: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \EventGroup.order) private var eventGroups: [EventGroup]

    @State private var draft: Chat
    @State private var isSaving = false
    @State private var isConfirmingDelete = false
    @State private var errorMessage: String?
    private let isNew: Bool

    init(chat: Chat?) {
        _draft = State(initialValue: chat ?? Chat())
        isNew = chat == nil
    }

    private var groups: [TrainingGroup] {
        eventGroups.map { TrainingGroup(id: $0.groupID, name: $0.name) } + [.men, .women]
    }

    private var trimmedName: String {
        draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !trimmedName.isEmpty && (draft.isWholeTeam || !draft.groupIDs.isEmpty || !draft.memberIDs.isEmpty) && !isSaving
    }

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    TextField("Chat Name", text: $draft.name)
                    Picker("Type", selection: $draft.isAnnouncement) {
                        Text("Open").tag(false)
                        Text("Announcements").tag(true)
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(draft.isAnnouncement
                        ? "Only coaches can post. Athletes read along."
                        : "Everyone in the chat can post.")
                }

                Section {
                    Toggle("Whole Team", isOn: $draft.isWholeTeam)
                } footer: {
                    Text("\(store.audience(of: draft).filter { $0.role != .parent }.count) people, including coaches. Coaches are in every chat.")
                }

                if !draft.isWholeTeam {
                    Section {
                        ForEach(groups) { group in
                            CheckRow(title: group.name, isOn: draft.groupIDs.contains(group.id)) {
                                toggle(group.id, in: \.groupIDs)
                            }
                        }
                    } header: {
                        Text("Groups")
                    } footer: {
                        Text("Athletes join or leave automatically when you change their group.")
                    }

                    Section("Athletes") {
                        if store.athletes.isEmpty {
                            Text("No athletes have joined the team yet.")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(store.athletes) { athlete in
                            CheckRow(
                                title: athlete.displayName,
                                isOn: draft.memberIDs.contains(athlete.id),
                                note: inGroup(athlete) ? "In a group above" : nil
                            ) {
                                toggle(athlete.id, in: \.memberIDs)
                            }
                        }
                    }
                }

                if !isNew {
                    Section {
                        if draft.isArchived {
                            Button("Unarchive Chat") { unarchive() }
                        } else {
                            Button(store.keepsRecord(draft) ? "Archive Chat" : "Delete Chat", role: .destructive) { isConfirmingDelete = true }
                        }
                    } footer: {
                        if store.keepsRecord(draft) {
                            Text("Chats with youth protections are archived instead of deleted, so their messages stay on record.")
                        }
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                }
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle(isNew ? "New Chat" : "Edit Chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Create" : "Save", action: save)
                        .disabled(!canSave)
                }
            }
            .confirmationDialog(store.keepsRecord(draft) ? "Archive this chat?" : "Delete this chat?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                Button(store.keepsRecord(draft) ? "Archive Chat" : "Delete Chat", role: .destructive, action: delete)
            } message: {
                Text(store.keepsRecord(draft)
                     ? "No one can post in it anymore. Its messages stay on record under Archived."
                     : "All its messages are deleted for everyone.")
            }
        }
    }

    private func inGroup(_ athlete: ChatMember) -> Bool {
        draft.groupIDs.contains(athlete.eventGroupID) || draft.groupIDs.contains(athlete.genderGroupID)
    }

    private func toggle(_ id: String, in keyPath: WritableKeyPath<Chat, [String]>) {
        if let index = draft[keyPath: keyPath].firstIndex(of: id) {
            draft[keyPath: keyPath].remove(at: index)
        } else {
            draft[keyPath: keyPath].append(id)
        }
    }

    private func save() {
        var chat = draft
        chat.name = trimmedName
        // A whole-team chat doesn't need the groups or names picked before.
        if chat.isWholeTeam {
            chat.groupIDs = []
            chat.memberIDs = []
        }
        isSaving = true
        Task {
            do {
                try await store.save(chat)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
                isSaving = false
            }
        }
    }

    private func unarchive() {
        Task {
            do {
                try await store.archive(draft, false)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func delete() {
        Task {
            do {
                try await store.delete(draft)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct CheckRow: View {
    let title: String
    let isOn: Bool
    var note: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(.primary)
                    if let note {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isOn ? Theme.blue : .secondary)
            }
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

#Preview("Chats") {
    ChatListView()
        .environment(ChatStore.preview())
        .environment(AuthModel())
}

#Preview("New Chat") {
    ChatEditorView(chat: nil)
        .environment(ChatStore.preview())
        .modelContainer(SampleData.previewContainer)
}
