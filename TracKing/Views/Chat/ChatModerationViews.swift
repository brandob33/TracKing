import SwiftUI

/// Open reports of chat messages, for coaches with chat permission: delete the message or
/// dismiss the report.
struct ChatReportsView: View {
    let model: ChatReportsModel
    @Environment(ChatStore.self) private var store
    @State private var errorMessage: String?

    var body: some View {
        List { Group {
            if let errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }
            ForEach(model.reports) { report in
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(report.messageText)
                        Text("Sent by \(report.senderName.isEmpty ? "Unnamed" : report.senderName) in \(chatName(report.chatID))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                    LabeledContent("Reason", value: report.reason)
                    if !report.note.isEmpty {
                        LabeledContent("Note", value: report.note)
                    }
                    LabeledContent("Reported by", value: "\(report.reporterName.isEmpty ? "Unnamed" : report.reporterName) · \(report.createdAt.formatted(date: .abbreviated, time: .shortened))")
                    if store.canDeleteMessage(from: report.senderID) {
                        Button("Remove Message", systemImage: "trash", role: .destructive) {
                            run { try await model.deleteMessage(report, store: store) }
                        }
                    } else {
                        Label("A coach sent this. Only the head coach can remove it.", systemImage: "lock")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button("Dismiss Report", systemImage: "checkmark") {
                        run { try await model.dismiss(report) }
                    }
                }
            }
        }
        .listRowBackground(Theme.card)
        }
        .themedList()
        .overlay {
            if model.reports.isEmpty {
                ContentUnavailableView("No Open Reports", systemImage: "checkmark.shield", description: Text("Messages your athletes or coaches report show up here."))
            }
        }
        .navigationTitle("Reports")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func chatName(_ id: String) -> String {
        store.chats.first { $0.id == id }.map(store.title) ?? "a chat"
    }

    private func run(_ action: @escaping () async throws -> Void) {
        errorMessage = nil
        Task {
            do { try await action() } catch { errorMessage = error.localizedDescription }
        }
    }
}

/// People this person blocked in chat, to unblock.
struct BlockedPeopleView: View {
    @Environment(AuthModel.self) private var auth
    @Environment(ChatStore.self) private var store

    var body: some View {
        List { Group {
            ForEach(auth.blockedIDs.sorted(), id: \.self) { id in
                HStack {
                    Text(store.members[id]?.displayName ?? "Someone no longer on the team")
                    Spacer()
                    Button("Unblock") {
                        Task { try? await auth.setBlocked(id, false) }
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .listRowBackground(Theme.card)
        }
        .themedList()
        .overlay {
            if auth.blockedIDs.isEmpty {
                ContentUnavailableView("No One Blocked", systemImage: "hand.raised", description: Text("Long-press someone's message in a chat to block them. You won't see their messages, and they aren't told."))
            }
        }
        .navigationTitle("Blocked People")
        .navigationBarTitleDisplayMode(.inline)
    }
}
