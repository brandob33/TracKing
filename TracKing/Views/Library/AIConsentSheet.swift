import SwiftUI

/// Whether this coach agreed to send imported PDFs to Google's Gemini. Asked once, before the
/// first import (App Review 5.1.2), and changeable on the import screen.
enum AIImportConsent: String {
    case undecided, allowed, declined

    static let storageKey = "AIImportConsent"
}

/// Asks before the first PDF goes to Google's Gemini. Not Now reads on this iPhone instead.
struct AIConsentSheet: View {
    let onAllow: () -> Void
    let onDecline: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.s2) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 44))
                        .foregroundStyle(Theme.blue)
                        .frame(maxWidth: .infinity)
                        .padding(.top, Space.s1)

                    Text("Read PDFs with Google's Gemini?")
                        .font(.title2.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)

                    point("doc.text.magnifyingglass", "To read a plan, TracKing sends the PDF's pages and text to Google's Gemini AI, through Google Firebase.")
                    point("person.text.rectangle", "Everything on the pages is sent, including any names, phone numbers, or email addresses in the plan.")
                    point("lock", "Google uses it only to read the plan for you and doesn't train its AI on it. TracKing doesn't keep the PDF after it's read.")
                    point("iphone", "Not Now reads PDFs on this iPhone instead. That works best with simple sheets and needs Apple Intelligence.")

                    Link("Privacy Policy", destination: LegalLinks.privacyPolicy)
                        .font(.subheadline)
                        .frame(maxWidth: .infinity)
                }
                .padding(Space.s3)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: Space.s1) {
                    Button {
                        onAllow()
                    } label: {
                        Text("Allow")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Not Now", action: onDecline)
                        .frame(minHeight: 44)

                    Text("You can change this anytime on the import screen.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, Space.s3)
                .padding(.bottom, Space.s1)
                .background(.background)
            }
        }
        .interactiveDismissDisabled()
    }

    private func point(_ systemImage: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: Space.s2) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(Theme.blue)
                .frame(width: 28)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

#Preview {
    AIConsentSheet(onAllow: {}, onDecline: {})
}
