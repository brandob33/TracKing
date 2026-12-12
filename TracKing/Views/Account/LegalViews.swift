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
    var body: some View {
        Section {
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
            Text("Email \(LegalLinks.supportEmail) for help, or to report abuse or a safety concern. We reply within 24 hours.")
        }
    }
}

#Preview {
    List {
        LegalSupportSection()
    }
    .safeAreaInset(edge: .bottom) {
        LegalAgreementText().padding()
    }
}
