import SwiftUI

/// "By continuing, you agree to…" under the sign-in buttons, so everyone accepts the Terms of
/// Use (including the chat rules) and Privacy Policy when they make an account.
struct LegalAgreementText: View {
    private var text: AttributedString {
        let markdown = "By continuing, you confirm you're 13 or older (with a parent's or guardian's permission if you're under 18) and agree to the [Terms of Use](\(LegalLinks.termsOfUse.absoluteString)) and [Privacy Policy](\(LegalLinks.privacyPolicy.absoluteString))."
        return (try? AttributedString(markdown: markdown))
            ?? AttributedString("By continuing, you confirm you're 13 or older and agree to the Terms of Use and Privacy Policy.")
    }

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
    }
}

/// Terms, privacy, and a way to reach support, for the athlete and coach Profile tabs.
struct LegalSupportSection: View {
    @State private var isContactingSafety = false

    var body: some View {
        Section {
            Button {
                isContactingSafety = true
            } label: {
                Label("Contact TracKing Safety", systemImage: "exclamationmark.shield")
            }
            Link(destination: LegalLinks.termsOfUse) {
                Label("Terms of Use", systemImage: "doc.text")
            }
            Link(destination: LegalLinks.privacyPolicy) {
                Label("Privacy Policy", systemImage: "hand.raised")
            }
            Link(destination: LegalLinks.support) {
                Label("Help & Support", systemImage: "questionmark.circle")
            }
            if let mail = LegalLinks.supportMail(subject: "TracKing: report a problem or concern") {
                Link(destination: mail) {
                    Label("Report a Problem or Concern", systemImage: "envelope")
                }
            }
            Link(destination: LegalLinks.removalRequest) {
                Label("Request Image Removal", systemImage: "eye.slash")
            }
        } header: {
            Text("Legal & Support")
        } footer: {
            Text("Contact TracKing Safety goes straight to TracKing, not your coaches. Email \(LegalLinks.supportEmail) for help. We reply within 24 hours.")
        }
        .sheet(isPresented: $isContactingSafety) {
            ContactSafetyView()
        }
    }
}

/// A safety concern sent straight to TracKing (not the team's coaches), for when there's no one
/// message to report, or the problem is a coach.
struct ContactSafetyView: View {
    @Environment(AuthModel.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State private var reason = ReportReason.minorSafety
    @State private var note = ""
    @State private var notifyParents = false
    @State private var isSending = false
    @State private var errorMessage: String?

    private var isAthlete: Bool { auth.account?.role == .athlete }
    private var canSend: Bool {
        !isSending && !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    Text("Tell TracKing about something that worries you: a coach, a teammate, or anything in the app. Your coaches don't see this. If someone is in danger right now, call 911.")
                        .font(.subheadline)
                }
                Section("What's it about?") {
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
                    TextField("What happened? Who was involved, and when?", text: $note, axis: .vertical)
                        .lineLimit(4...10)
                    if isAthlete {
                        Toggle("Also tell my parent", isOn: $notifyParents)
                    }
                } footer: {
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(.red)
                    } else {
                        Text("TracKing gets your name and what you write, and may reply by email."
                             + (isAthlete ? " If your parent has a TracKing parent account, they get a notification that you contacted TracKing (not what you wrote)." : ""))
                    }
                }
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle("Contact TracKing Safety")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send", action: send).disabled(!canSend)
                }
            }
        }
    }

    private func send() {
        guard let uid = auth.uid, let account = auth.account else {
            errorMessage = "Sign in to contact TracKing, or email \(LegalLinks.supportEmail)."
            return
        }
        isSending = true
        Task {
            do {
                try await SafetyReports.contact(uid: uid, name: account.name, role: account.role, teamID: account.teamID,
                                                reason: reason, note: note, notifyParents: notifyParents)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
                isSending = false
            }
        }
    }
}

#Preview {
    List { Group {
        LegalSupportSection()
    }
    .listRowBackground(Theme.card)
    }
    .themedList()
    .safeAreaInset(edge: .bottom) {
        LegalAgreementText().padding()
    }
}
