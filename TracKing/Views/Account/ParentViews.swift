import SwiftUI

/// A parent's Profile: whose athlete they follow, the switch to turn off coach messages to them,
/// and their account.
struct ParentProfileView: View {
    @Environment(AuthModel.self) private var auth
    @Environment(ChatStore.self) private var chats
    @State private var errorMessage: String?
    @State private var isSaving = false

    private var athleteName: String { auth.linkedAthleteName ?? "your athlete" }

    private var coachMessagesOff: Bool {
        guard let athleteID = auth.linkedAthleteID else { return false }
        return chats.noCoachMessages.contains(athleteID)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(auth.account?.name ?? "Parent")
                            .font(.title2.weight(.bold))
                        Text("Following \(athleteName)\(auth.team.map { " on \($0.name)" } ?? "")")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                } footer: {
                    Text("You see \(athleteName)'s plan, times, and analytics, and the team's announcements. You can't change anything, and teammates don't see that you joined.")
                }

                Section {
                    Toggle("Turn Off Coach Messages", isOn: Binding(
                        get: { coachMessagesOff },
                        set: { setOff($0) }
                    ))
                    .disabled(isSaving || auth.linkedAthleteID == nil)
                } header: {
                    Text("Messages")
                } footer: {
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(.red)
                    } else {
                        Text("Stops coaches from messaging \(athleteName) in their coaches chat. Team announcements and group workout chats still reach them. \(athleteName) can add you to their coaches chat from that chat's menu.")
                    }
                }

                AppearanceSection()

                LegalSupportSection()

                Section("Account") {
                    if let email = auth.email {
                        LabeledContent("Email", value: email)
                    }
                    Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                        auth.signOut()
                    }
                    DeleteAccountButton()
                }
            }
            .navigationTitle("Profile")
        }
    }

    private func setOff(_ isOff: Bool) {
        isSaving = true
        errorMessage = nil
        Task {
            defer { isSaving = false }
            do { try await auth.setCoachMessagesOff(isOff) } catch { errorMessage = error.localizedDescription }
        }
    }
}

/// Makes a single-use parent invite for an athlete and shows the code to share.
struct InviteParentView: View {
    let athleteID: String
    let athleteName: String

    @Environment(AuthModel.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var code: String?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if let code {
                        Text(code)
                            .font(.system(.largeTitle, design: .monospaced).weight(.bold))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                        ShareLink(item: shareText(code)) {
                            Label("Share Invite", systemImage: "square.and.arrow.up")
                        }
                    } else if let errorMessage {
                        Text(errorMessage).foregroundStyle(.red)
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    }
                } footer: {
                    Text("Your parent or guardian downloads TracKing, picks I'm a parent, and enters this code. It works once and expires in 7 days. They'll see \(athleteName == "you" ? "your" : athleteName + "'s") workouts, times, and team announcements, and can't change anything.")
                }
            }
            .navigationTitle("Invite a Parent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                guard code == nil else { return }
                do { code = try await auth.makeParentInvite(for: athleteID) } catch { errorMessage = error.localizedDescription }
            }
        }
    }

    private func shareText(_ code: String) -> String {
        "Follow \(athleteName == "you" ? "my" : athleteName + "'s") training on TracKing: download the app, choose I'm a parent, and enter the code \(code). It works once and expires in 7 days."
    }
}
