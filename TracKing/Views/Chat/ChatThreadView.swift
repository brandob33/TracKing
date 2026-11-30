import SwiftUI

/// One chat's messages, with a box to post (unless it's announcements and this is an
/// athlete). Your own messages show who's seen them; tap that for the full list.
struct ChatThreadView: View {
    @Environment(ChatStore.self) private var store
    @State private var model: ChatThreadModel?
    @State private var draft = ""
    @State private var infoMessage: ChatMessage?
    @State private var isShowingMembers = false
    private let chatID: String

    init(chatID: String) {
        self.chatID = chatID
    }

    /// For previews, with messages already loaded.
    init(model: ChatThreadModel) {
        chatID = model.chatID
        _model = State(initialValue: model)
    }

    var body: some View {
        Group {
            if let model, let chat = model.chat {
                thread(model: model, chat: chat)
            } else if model != nil {
                ContentUnavailableView("Chat Deleted", systemImage: "bubble.left.and.exclamationmark.bubble.right")
            } else {
                Color.clear
            }
        }
        .background(Color.screenBackground)
        .onAppear {
            if model == nil {
                model = ChatThreadModel(chatID: chatID, store: store)
            }
            model?.start()
        }
        .onDisappear { model?.stop() }
    }

    private func thread(model: ChatThreadModel, chat: Chat) -> some View {
        let lastMineID = model.messages.last(where: model.isMine)?.id

        return ScrollView {
            LazyVStack(spacing: 2) {
                if model.messages.isEmpty {
                    Text(model.canPost ? "No messages yet. Say hi." : "No announcements yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.top, 40)
                }
                ForEach(Array(model.messages.enumerated()), id: \.element.id) { index, message in
                    let previous = index > 0 ? model.messages[index - 1] : nil
                    if previous.map({ !Calendar.current.isDate($0.sentAt, inSameDayAs: message.sentAt) }) ?? true {
                        Text(message.sentAt, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 10)
                    }
                    MessageBubble(
                        message: message,
                        isMine: model.isMine(message),
                        showsSender: !model.isMine(message) && previous?.senderID != message.senderID,
                        canDelete: model.canDelete(message),
                        onInfo: { infoMessage = message },
                        onDelete: { model.delete(message) }
                    )
                    .padding(.top, previous?.senderID == message.senderID ? 0 : 6)
                    if message.id == lastMineID {
                        SeenCaption(seen: model.seenBy(message).map(\.member), unseenCount: model.notSeenBy(message).count) {
                            infoMessage = message
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .defaultScrollAnchor(.bottom)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if model.canPost {
                composer(model: model)
            } else {
                Label("Only coaches post in this chat.", systemImage: "megaphone")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(.bar)
            }
        }
        .navigationTitle(chat.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Members", systemImage: "person.2") { isShowingMembers = true }
            }
        }
        .navigationDestination(item: $infoMessage) { message in
            MessageInfoView(message: message, model: model)
        }
        .sheet(isPresented: $isShowingMembers) {
            ChatMembersView(chat: chat)
        }
    }

    private func composer(model: ChatThreadModel) -> some View {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(alignment: .bottom, spacing: 8) {
            TextField("Message", text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.fill.tertiary, in: .rect(cornerRadius: 20))
            Button {
                model.send(draft)
                draft = ""
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(trimmed.isEmpty ? Color.secondary : Theme.blue)
            }
            .disabled(trimmed.isEmpty || trimmed.count > ChatThreadModel.maxLength)
            .accessibilityLabel("Send")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }
}

private struct MessageBubble: View {
    let message: ChatMessage
    let isMine: Bool
    let showsSender: Bool
    let canDelete: Bool
    let onInfo: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack {
            if isMine { Spacer(minLength: 48) }
            VStack(alignment: isMine ? .trailing : .leading, spacing: 2) {
                if showsSender {
                    Text(message.senderName.isEmpty ? "Unnamed" : message.senderName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                }
                Text(message.text)
                    .foregroundStyle(isMine ? Color.white : Color.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(isMine ? AnyShapeStyle(Theme.blue) : AnyShapeStyle(.background), in: .rect(cornerRadius: 18))
                    .contextMenu {
                        Button("Copy", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = message.text
                        }
                        Button("Info", systemImage: "info.circle", action: onInfo)
                        if canDelete {
                            Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
                        }
                    }
                    .accessibilityLabel("\(isMine ? "You" : message.senderName): \(message.text)")
                    .accessibilityValue(message.sentAt.formatted(date: .omitted, time: .shortened))
            }
            if !isMine { Spacer(minLength: 48) }
        }
    }
}

/// "Seen by Jordan and Marcus · More", under your latest message.
private struct SeenCaption: View {
    let seen: [ChatMember]
    let unseenCount: Int
    let onMore: () -> Void

    private var text: String {
        if seen.isEmpty { return "Sent" }
        if unseenCount == 0 { return "Seen by everyone" }
        let names = seen.prefix(3).map(\.displayName)
        let extra = seen.count - names.count
        return "Seen by " + (extra > 0 ? names.joined(separator: ", ") + " +\(extra)" : names.formatted(.list(type: .and)))
    }

    var body: some View {
        HStack {
            Spacer()
            Button(action: onMore) {
                HStack(spacing: 4) {
                    Image(systemName: seen.isEmpty ? "checkmark" : "eye")
                    Text(text)
                    Text("· More")
                        .foregroundStyle(Theme.blue)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows who has and hasn't seen it")
        }
        .padding(.top, 2)
        .padding(.horizontal, 4)
    }
}

// MARK: - Message info

/// Who has seen a message and when, and who hasn't yet, like WhatsApp's message info.
struct MessageInfoView: View {
    let message: ChatMessage
    let model: ChatThreadModel

    var body: some View {
        let seen = model.seenBy(message)
        let unseen = model.notSeenBy(message)

        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(message.text)
                    Text("\(message.senderName.isEmpty ? "Unnamed" : message.senderName) · \(message.sentAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }

            Section("Seen by \(seen.count)") {
                if seen.isEmpty {
                    Text("No one yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(seen, id: \.member.id) { entry in
                    MemberRow(member: entry.member) {
                        Text(entry.readAt, format: Calendar.current.isDateInToday(entry.readAt)
                            ? .dateTime.hour().minute()
                            : .dateTime.month(.abbreviated).day().hour().minute())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("Not seen yet \(unseen.count)") {
                if unseen.isEmpty {
                    Text("Everyone has seen it.")
                        .foregroundStyle(.secondary)
                }
                ForEach(unseen) { member in
                    MemberRow(member: member) { EmptyView() }
                }
            }
        }
        .navigationTitle("Message Info")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct MemberRow<Trailing: View>: View {
    let member: ChatMember
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(member.displayName)
                if member.role == .coach {
                    Text("Coach")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            trailing
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Members

/// Everyone in a chat. Coaches can edit who's in it from here.
private struct ChatMembersView: View {
    let chat: Chat
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.eventGroupNames) private var eventGroupNames
    @State private var isEditing = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Type", value: chat.isAnnouncement ? "Announcements" : "Open")
                    LabeledContent("Who's In", value: chat.audienceSummary(eventGroupNames: eventGroupNames))
                }
                Section("\(store.audience(of: chat).count) Members") {
                    ForEach(store.audience(of: chat)) { member in
                        MemberRow(member: member) { EmptyView() }
                    }
                }
            }
            .navigationTitle(chat.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                if store.canManageChats {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Edit") { isEditing = true }
                    }
                }
            }
            .sheet(isPresented: $isEditing) {
                ChatEditorView(chat: chat)
            }
        }
    }
}

#Preview("Thread") {
    let store = ChatStore.preview()
    NavigationStack {
        ChatThreadView(model: .preview(store: store))
    }
    .environment(store)
}

#Preview("Message Info") {
    let store = ChatStore.preview()
    let model = ChatThreadModel.preview(store: store)
    NavigationStack {
        MessageInfoView(message: model.messages[3], model: model)
    }
    .environment(store)
}
