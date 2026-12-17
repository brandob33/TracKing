import SwiftUI
import SwiftData
import PhotosUI
import AVKit

/// One chat's messages, with a box to post (unless it's announcements and this is an
/// athlete). Your own messages show who's seen them; tap that for the full list.
struct ChatThreadView: View {
    @Environment(ChatStore.self) private var store
    @Environment(AuthModel.self) private var auth
    @State private var model: ChatThreadModel?
    @State private var draft = ""
    @State private var infoMessage: ChatMessage?
    @State private var isShowingMembers = false
    @State private var reporting: ChatMessage?
    @State private var blocking: ChatMessage?
    @State private var pickedItem: PhotosPickerItem?
    @State private var attachment: ChatAttachment?
    @State private var isPreparingMedia = false
    @State private var mediaError: String?
    /// The session the next message is about.
    @State private var workout: WorkoutReference?
    @State private var transcript: ExportedChat?
    @State private var isExporting = false
    @State private var removing: ChatMessage?
    /// A coach's choice to send now during quiet hours.
    @State private var sendsUrgent = false
    /// Recent and upcoming sessions, to attach one to a message.
    @Query(sort: \Workout.date, order: .reverse) private var workouts: [Workout]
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
            // This chat's own messages shouldn't pop up as banners while it's open.
            NotificationRouter.shared.visibleChatID = chatID
            // "Ask Coaches About This" brings the workout along.
            if let pending = NotificationRouter.shared.pendingWorkout {
                workout = pending
                NotificationRouter.shared.pendingWorkout = nil
            }
        }
        .onDisappear {
            model?.stop()
            if NotificationRouter.shared.visibleChatID == chatID {
                NotificationRouter.shared.visibleChatID = nil
            }
        }
    }

    private func thread(model: ChatThreadModel, chat: Chat) -> some View {
        let lastMineID = model.messages.last(where: model.isMine)?.id
        // Messages from people this person blocked are hidden, everywhere.
        let blocked = auth.blockedIDs
        let messages = model.messages.filter { !blocked.contains($0.senderID) }
        let hiddenCount = model.messages.count - messages.count

        return ScrollView {
            LazyVStack(spacing: 2) {
                if chat.isCoachesChat {
                    CoachesChatNote(
                        coachNames: store.coaches.map(\.displayName),
                        includesParents: chat.includeParents,
                        isAthlete: chat.coachesAthleteID == store.uid
                    )
                }
                if hiddenCount > 0 {
                    Label(hiddenCount == 1 ? "1 message from someone you blocked is hidden" : "\(hiddenCount) messages from people you blocked are hidden", systemImage: "eye.slash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, Space.s1)
                }
                if messages.isEmpty {
                    Text(model.canPost ? "No messages yet. Say hi." : "No announcements yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.top, Space.s5)
                }
                ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                    let previous = index > 0 ? messages[index - 1] : nil
                    if previous.map({ !Calendar.current.isDate($0.sentAt, inSameDayAs: message.sentAt) }) ?? true {
                        Text(message.sentAt, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, Space.s1)
                    }
                    MessageBubble(
                        message: message,
                        isMine: model.isMine(message),
                        showsSender: !model.isMine(message) && previous?.senderID != message.senderID,
                        canDelete: model.canDelete(message),
                        removeTitle: model.keepsRecord ? "Remove" : "Delete",
                        onInfo: { infoMessage = message },
                        onDelete: { removing = message },
                        onReport: { reporting = message },
                        onBlock: { blocking = message }
                    )
                    .padding(.top, previous?.senderID == message.senderID ? 0 : 6)
                    if message.id == lastMineID {
                        SeenCaption(seen: model.seenBy(message).map(\.member), unseenCount: model.notSeenBy(message).count) {
                            infoMessage = message
                        }
                    }
                }
                ForEach(model.scheduled) { waiting in
                    ScheduledBubble(message: waiting) { model.cancel(waiting) }
                        .padding(.top, Space.s1)
                }
            }
            .padding(.horizontal, Space.s1 + Space.half)
            .padding(.bottom, Space.s1)
        }
        .defaultScrollAnchor(.bottom)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if model.canPost, let block = model.postingBlock {
                Label(block, systemImage: "lock.shield")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.s1 + Space.half)
                    .background(.bar)
            } else if model.canPost {
                composer(model: model)
            } else {
                Label(closedText(chat), systemImage: chat.isArchived ? "archivebox" : "megaphone")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Space.s1 + Space.half)
                    .background(.bar)
            }
        }
        .navigationTitle(store.title(of: chat))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Chat Options", systemImage: "ellipsis.circle") {
                    Button("Members", systemImage: "person.2") { isShowingMembers = true }
                    Button(store.isPinned(chat) ? "Unpin" : "Pin to Top", systemImage: store.isPinned(chat) ? "pin.slash" : "pin") {
                        store.togglePin(chat)
                    }
                    if chat.isCoachesChat, store.isCoach || chat.coachesAthleteID == store.uid {
                        Button(chat.includeParents ? "Remove Parents" : "Add Parents", systemImage: "figure.and.child.holdinghands") {
                            Task { try? await store.setIncludeParents(!chat.includeParents, in: chat) }
                        }
                    }
                    if store.access.isHeadCoach {
                        Button("Export Chat", systemImage: "square.and.arrow.up") { export(model: model) }
                            .disabled(isExporting)
                    }
                }
            }
        }
        .sheet(item: $transcript) { exported in
            ExportChatView(exported: exported)
        }
        .confirmationDialog(
            model.keepsRecord ? "Remove this message?" : "Delete this message?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing
        ) { message in
            Button(model.keepsRecord ? "Remove" : "Delete", role: .destructive) { model.delete(message) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(model.keepsRecord
                 ? "It's hidden for everyone, with a note that you removed it. It stays on record, so the head coach can still export it."
                 : "It's deleted for everyone.")
        }
        .navigationDestination(item: $infoMessage) { message in
            MessageInfoView(message: message, model: model)
        }
        .sheet(isPresented: $isShowingMembers) {
            ChatMembersView(chat: chat)
        }
        .sheet(item: $reporting) { message in
            ReportMessageView(message: message, chatID: chat.id)
        }
        .confirmationDialog(
            "Block \(blocking?.senderName.isEmpty == false ? blocking!.senderName : "this person")?",
            isPresented: Binding(get: { blocking != nil }, set: { if !$0 { blocking = nil } }),
            titleVisibility: .visible,
            presenting: blocking
        ) { message in
            Button("Block", role: .destructive) {
                Task { try? await auth.setBlocked(message.senderID, true) }
            }
            Button("Block and Report…", role: .destructive) {
                Task { try? await auth.setBlocked(message.senderID, true) }
                reporting = message
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("You won't see their messages in any chat. They aren't told. You can unblock them from Blocked People in the Chat tab.")
        }
    }

    private func composer(model: ChatThreadModel) -> some View {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let canSend = (!trimmed.isEmpty || attachment != nil || workout != nil) && trimmed.count <= ChatThreadModel.maxLength
        return VStack(alignment: .leading, spacing: Space.s1) {
            if model.isQuietHours {
                quietHoursBar(model: model)
            }
            if let mediaError {
                Text(mediaError)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            if isPreparingMedia || model.isSendingMedia {
                Label(model.isSendingMedia ? "Sending…" : "Getting it ready…", systemImage: "arrow.up.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if let attachment {
                AttachmentPreview(attachment: attachment) { self.attachment = nil }
            }
            if let workout {
                HStack {
                    Label(workout.label, systemImage: "figure.run")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.blue)
                        .lineLimit(1)
                    Spacer()
                    Button("Remove Workout", systemImage: "xmark.circle.fill") { self.workout = nil }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .bottom, spacing: Space.s1) {
                workoutMenu
                // Photos and videos are part of the Team plan, like chat itself.
                if auth.isOnTeamPlan {
                    PhotosPicker(selection: $pickedItem, matching: .any(of: [.images, .videos]), photoLibrary: .shared()) {
                        Image(systemName: "photo.on.rectangle")
                            .font(.system(size: 22))
                            .frame(width: 34, height: 38)
                    }
                    .disabled(isPreparingMedia || model.isSendingMedia)
                    .accessibilityLabel("Add Photo or Video")
                }
                TextField("Message", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(.horizontal, Space.s2)
                    .padding(.vertical, Space.s1)
                    .background(Theme.sunken, in: .rect(cornerRadius: 20, style: .continuous))
                Button {
                    send(model: model)
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(canSend ? (model.isQuietHours && sendsUrgent ? Color.red : Theme.blue) : Color.secondary)
                }
                .disabled(!canSend || isPreparingMedia || model.isSendingMedia)
                .accessibilityLabel("Send")
            }
        }
        .padding(.horizontal, Space.s1 + Space.half)
        .padding(.vertical, Space.s1)
        .background(.bar)
        .onChange(of: pickedItem) { _, item in
            guard let item else { return }
            prepare(item)
        }
    }

    /// Quiet hours: what happens to a message sent now, and a coach's urgent switch.
    private func quietHoursBar(model: ChatThreadModel) -> some View {
        let opening = QuietHours.nextOpening().formatted(date: .omitted, time: .shortened)
        return HStack(alignment: .top, spacing: Space.s1) {
            Image(systemName: sendsUrgent ? "exclamationmark.triangle.fill" : "moon.zzz.fill")
                .foregroundStyle(sendsUrgent ? Color.red : Theme.blue)
            Text(sendsUrgent
                 ? "Urgent: sends now, marked urgent for everyone. Use it for things that can't wait, like a change to the bus time."
                 : "Quiet hours. Messages are sent from \(QuietHours.window), so what you send now goes out at \(opening).")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            if model.canSendUrgent {
                Toggle("Urgent", isOn: $sendsUrgent)
                    .toggleStyle(.button)
                    .font(.footnote.weight(.semibold))
                    .tint(.red)
            }
        }
    }

    private func send(model: ChatThreadModel) {
        let text = draft
        let sending = attachment
        let about = workout
        let urgent = sendsUrgent
        draft = ""
        attachment = nil
        workout = nil
        mediaError = nil
        sendsUrgent = false
        Task {
            do {
                try await model.send(text, attachment: sending, workout: about, urgent: urgent)
            } catch {
                // Put it back so nothing typed or picked is lost.
                draft = text
                attachment = sending
                workout = about
                mediaError = "Couldn't send: \(error.localizedDescription)"
            }
        }
    }

    /// Sessions from the last two weeks and the next week, to ask or talk about.
    private var attachableWorkouts: [Workout] {
        let start = Calendar.current.date(byAdding: .day, value: -14, to: .now) ?? .now
        let end = Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now
        return workouts.filter { $0.date >= start && $0.date <= end }.prefix(20).map { $0 }
    }

    /// Attach a session, so the message is about that workout.
    private var workoutMenu: some View {
        Menu {
            if attachableWorkouts.isEmpty {
                Text("No sessions in the last two weeks")
            }
            ForEach(attachableWorkouts) { session in
                Button(WorkoutReference(workout: session).label) {
                    workout = WorkoutReference(workout: session)
                }
            }
        } label: {
            Image(systemName: "figure.run.square.stack")
                .font(.system(size: 22))
                .frame(width: 34, height: 38)
        }
        .accessibilityLabel("Attach a Workout")
    }

    private func closedText(_ chat: Chat) -> String {
        if chat.isArchived { return "This chat is archived. Its messages are kept on record." }
        if store.isParent { return "Parents can read along. Only coaches and athletes post." }
        return "Only coaches post in this chat."
    }

    private func export(model: ChatThreadModel) {
        isExporting = true
        Task {
            defer { isExporting = false }
            if let text = try? await model.transcript() {
                transcript = ExportedChat(text: text, title: store.title(of: model.chat ?? Chat()))
            }
        }
    }

    /// Shrinks a picked photo or video for chat.
    private func prepare(_ item: PhotosPickerItem) {
        isPreparingMedia = true
        mediaError = nil
        Task {
            defer {
                isPreparingMedia = false
                pickedItem = nil
            }
            do {
                if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                    guard let movie = try await item.loadTransferable(type: PickedMovie.self) else { throw ChatAttachment.PrepareError.unreadable }
                    attachment = try await ChatAttachment.video(from: movie.url)
                    try? FileManager.default.removeItem(at: movie.url)
                } else {
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw ChatAttachment.PrepareError.unreadable }
                    attachment = try ChatAttachment.image(from: data)
                }
            } catch {
                mediaError = error.localizedDescription
            }
        }
    }
}

/// The picked photo or video, waiting to send, with a button to remove it.
private struct AttachmentPreview: View {
    let attachment: ChatAttachment
    let onRemove: () -> Void

    private var thumbnail: UIImage? {
        switch attachment.content {
        case .image(let data): UIImage(data: data)
        case .video(_, let thumbnail, _): UIImage(data: thumbnail)
        }
    }

    var body: some View {
        HStack(spacing: Space.s1) {
            if let thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 56, height: 56)
                    .clipShape(.rect(cornerRadius: Theme.smallRadius, style: .continuous))
                    .overlay {
                        if case .video = attachment.content {
                            Image(systemName: "play.fill")
                                .foregroundStyle(.white)
                                .shadow(radius: 2)
                        }
                    }
                    .accessibilityHidden(true)
            }
            Text(isVideo ? "Video ready to send" : "Photo ready to send")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Remove", systemImage: "xmark.circle.fill", action: onRemove)
                .labelStyle(.iconOnly)
                .foregroundStyle(.secondary)
        }
    }

    private var isVideo: Bool {
        if case .video = attachment.content { return true }
        return false
    }
}

/// A photo or video in a message. Tap to see it full screen.
private struct ChatMediaView: View {
    let media: ChatMedia
    @State private var imageURL: URL?
    @State private var isShowingFull = false

    var body: some View {
        let width: CGFloat = 240
        let height = min(320, width / max(media.aspectRatio, 0.5))
        Button {
            isShowingFull = true
        } label: {
            ZStack {
                Rectangle().fill(.fill.tertiary)
                if let imageURL {
                    AsyncImage(url: imageURL) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        ProgressView()
                    }
                } else {
                    ProgressView()
                }
                if media.kind == .video {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(.white)
                        .shadow(radius: 3)
                }
            }
            .frame(width: width, height: height)
            .clipShape(.rect(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(media.kind == .image ? "Photo" : "Video")
        .task(id: media.path) {
            imageURL = await ChatMediaStorage.url(for: media.thumbPath ?? media.path)
        }
        .fullScreenCover(isPresented: $isShowingFull) {
            MediaViewer(media: media)
        }
    }
}

/// A photo or video full screen, on black.
private struct MediaViewer: View {
    let media: ChatMedia
    @Environment(\.dismiss) private var dismiss
    @State private var url: URL?
    @State private var player: AVPlayer?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if media.kind == .video, let player {
                    VideoPlayer(player: player)
                        .ignoresSafeArea(edges: .bottom)
                } else if let url {
                    AsyncImage(url: url) { image in
                        image.resizable().scaledToFit()
                    } placeholder: {
                        ProgressView().tint(.white)
                    }
                } else {
                    ProgressView().tint(.white)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .task {
            url = await ChatMediaStorage.url(for: media.path)
            if media.kind == .video, let url {
                let player = AVPlayer(url: url)
                self.player = player
                player.play()
            }
        }
        .onDisappear { player?.pause() }
    }
}

private struct MessageBubble: View {
    let message: ChatMessage
    let isMine: Bool
    let showsSender: Bool
    let canDelete: Bool
    var removeTitle = "Delete"
    let onInfo: () -> Void
    let onDelete: () -> Void
    let onReport: () -> Void
    let onBlock: () -> Void

    var body: some View {
        HStack {
            if isMine { Spacer(minLength: 48) }
            VStack(alignment: isMine ? .trailing : .leading, spacing: 2) {
                if showsSender {
                    Text(message.senderName.isEmpty ? "Unnamed" : message.senderName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, Space.s1 + Space.half)
                }
                if message.isRemoved {
                    Label("Message removed by \(message.removedByName?.isEmpty == false ? message.removedByName! : "a coach")", systemImage: "archivebox")
                        .font(.footnote.italic())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, Space.s1 + Space.half)
                        .padding(.vertical, Space.s1)
                        .background(Theme.sunken.opacity(0.6), in: .rect(cornerRadius: 18, style: .continuous))
                } else {
                VStack(alignment: isMine ? .trailing : .leading, spacing: Space.half) {
                    if message.isUrgent {
                        Label("Urgent", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.red)
                    }
                    if let workout = message.workout {
                        Label(workout.label, systemImage: "figure.run")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.blue)
                            .padding(.horizontal, Space.s1)
                            .padding(.vertical, Space.s1)
                            .background(Theme.accentWash, in: .capsule)
                    }
                    if let media = message.media {
                        ChatMediaView(media: media)
                    }
                    if !message.text.isEmpty {
                        Text(message.text)
                            .foregroundStyle(isMine ? Color.white : Color.primary)
                            .padding(.horizontal, Space.s1 + Space.half)
                            .padding(.vertical, Space.s1)
                            .background(isMine ? AnyShapeStyle(Theme.blue) : AnyShapeStyle(Theme.card), in: .rect(cornerRadius: 18, style: .continuous))
                    }
                }
                .contextMenu {
                    if !message.text.isEmpty {
                        Button("Copy", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = message.text
                        }
                    }
                    Button("Info", systemImage: "info.circle", action: onInfo)
                    if canDelete {
                        Button(removeTitle, systemImage: "trash", role: .destructive, action: onDelete)
                    }
                    if !isMine {
                        Divider()
                        Button("Report…", systemImage: "exclamationmark.bubble", action: onReport)
                        Button("Block \(message.senderName.isEmpty ? "Sender" : message.senderName)", systemImage: "hand.raised", role: .destructive, action: onBlock)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(isMine ? "You" : message.senderName): \(message.summary)")
                .accessibilityValue(message.sentAt.formatted(date: .omitted, time: .shortened))
                }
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
                HStack(spacing: Space.half) {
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
        .padding(.horizontal, Space.half)
    }
}

// MARK: - Reporting

/// Reports a message, with a reason and an optional note. Reports about a coach's message go
/// only to TracKing; the rest go to the team's chat coaches, and Minor Safety reaches TracKing too.
private struct ReportMessageView: View {
    let message: ChatMessage
    let chatID: String
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var reason = ReportReason.harassment
    @State private var note = ""
    @State private var notifyParents = false
    @State private var isSending = false
    @State private var errorMessage: String?

    private var aboutCoach: Bool { store.members[message.senderID]?.role == .coach }
    private var isAthlete: Bool { store.me?.role == .athlete }

    private var whoSeesIt: String {
        if aboutCoach {
            return "Only TracKing sees this report. Your coaches don't, and the person you report isn't told."
        }
        if reason == .minorSafety {
            return "TracKing and your team's coaches see the report and who sent it. The person you report isn't told."
        }
        return "Your team's coaches see the report and who sent it. The person you report isn't told."
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: Space.half) {
                        Text(message.senderName.isEmpty ? "Unnamed" : message.senderName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(message.summary)
                    }
                    .padding(.vertical, 2)
                }
                Section("Why are you reporting it?") {
                    Picker("Reason", selection: $reason) {
                        ForEach(ReportReason.allCases) { reason in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(reason.rawValue)
                                if let detail = reason.detail {
                                    Text(detail)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .tag(reason)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section {
                    TextField("Anything else (optional)", text: $note, axis: .vertical)
                        .lineLimit(2...5)
                    if isAthlete {
                        Toggle("Also tell my parent", isOn: $notifyParents)
                    }
                } footer: {
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(.red)
                    } else {
                        Text(whoSeesIt + (isAthlete ? " If your parent has a TracKing parent account, they get a notification that you sent a report (not what it says)." : "") + " If someone is in danger, call 911.")
                    }
                }
            }
            .navigationTitle("Report Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send", action: send).disabled(isSending)
                }
            }
        }
    }

    private func send() {
        isSending = true
        Task {
            do {
                try await store.report(message, in: chatID, reason: reason, note: note, notifyParents: notifyParents)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
                isSending = false
            }
        }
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
                VStack(alignment: .leading, spacing: Space.s1) {
                    Text(message.summary)
                    Text("\(message.senderName.isEmpty ? "Unnamed" : message.senderName) · \(message.sentAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, Space.half)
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

/// At the top of a coaches chat: who reads it, so an athlete knows they're never messaging
/// one coach alone.
private struct CoachesChatNote: View {
    let coachNames: [String]
    let includesParents: Bool
    let isAthlete: Bool

    var body: some View {
        let names = coachNames.isEmpty ? "your coaches" : coachNames.formatted(.list(type: .and))
        Label {
            Text(isAthlete
                 ? "Messages here go to all of your coaches: \(names)\(includesParents ? ", and your parents" : ""). You're never messaging one coach alone."
                 : "Every coach is in this chat: \(names)\(includesParents ? ". The athlete's parents can read it" : "").")
        } icon: {
            Image(systemName: "person.2.fill")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(Space.s1 + Space.half)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentWash, in: .rect(cornerRadius: Theme.buttonRadius, style: .continuous))
        .padding(.vertical, Space.s1)
    }
}

/// A chat's transcript, ready to share.
struct ExportedChat: Identifiable {
    let id = UUID()
    let text: String
    let title: String
}

private struct ExportChatView: View {
    let exported: ExportedChat
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(exported.text)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .navigationTitle("Export \(exported.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: exported.text, subject: Text("TracKing chat: \(exported.title)"))
                }
            }
        }
    }
}

private struct MemberRow<Trailing: View>: View {
    let member: ChatMember
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(member.displayName)
                if member.role != .athlete {
                    Text(member.role == .coach ? "Coach" : "Parent")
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
                    if !chat.isDirect && !chat.isCoachesChat {
                        LabeledContent("Type", value: chat.isAnnouncement ? "Announcements" : "Open")
                    }
                    LabeledContent("Who's In", value: chat.audienceSummary(eventGroupNames: eventGroupNames))
                } footer: {
                    if chat.isDirect {
                        Text("The head coach can also read direct messages with athletes.")
                    } else if chat.isCoachesChat {
                        Text("Every coach on the team is in this chat, so no athlete messages a coach alone. The athlete or a coach can add the athlete's parents.")
                    } else if store.isProtected(chat) {
                        Text("Youth protections are on: this chat is open from \(QuietHours.window), and removed messages stay on record.")
                    }
                }
                Section("\(store.audience(of: chat).count) Members") {
                    ForEach(store.audience(of: chat)) { member in
                        MemberRow(member: member) { EmptyView() }
                    }
                }
            }
            .navigationTitle(store.title(of: chat))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                if store.canManageChats && !chat.isDirect && !chat.isCoachesChat {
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
    .environment(AuthModel())
}

#Preview("Message Info") {
    let store = ChatStore.preview()
    let model = ChatThreadModel.preview(store: store)
    NavigationStack {
        MessageInfoView(message: model.messages[3], model: model)
    }
    .environment(store)
    .environment(AuthModel())
}

/// One of your messages waiting for quiet hours to end. Only you see it, and you can take it back.
private struct ScheduledBubble: View {
    let message: ScheduledMessage
    let onCancel: () -> Void

    var body: some View {
        HStack {
            Spacer(minLength: 48)
            VStack(alignment: .trailing, spacing: Space.half) {
                Text(message.summary)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, Space.s1 + Space.half)
                    .padding(.vertical, Space.s1)
                    .background(Theme.accentWash, in: .rect(cornerRadius: 18, style: .continuous))
                Label("Sends at \(message.sendAt.formatted(date: .omitted, time: .shortened))", systemImage: "clock")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .contextMenu {
                Button("Don't Send", systemImage: "xmark.circle", role: .destructive, action: onCancel)
            }
        }
    }
}
