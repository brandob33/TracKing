import SwiftUI

/// Sends a link to the account's email and waits for it to be opened. Shown right after an
/// email account is made, and from Profile until the email is verified.
struct VerifyEmailView: View {
    /// Verified, or skipped for now.
    let onDone: () -> Void

    @Environment(AuthModel.self) private var auth
    @Environment(\.scenePhase) private var scenePhase

    @State private var hasStarted = false
    @State private var isWorking = false
    @State private var message: String?
    @State private var isError = false
    /// Firebase limits how often it sends, so Resend waits a bit between tries.
    @State private var secondsUntilResend = 0

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 8) {
                    Image(systemName: "envelope.badge")
                        .font(.system(size: 44))
                        .foregroundStyle(Theme.blue)
                        .accessibilityHidden(true)
                    Text("Verify Your Email")
                        .font(.system(size: 28, weight: .bold))
                    Text("Open the link we send to \(auth.email ?? "your email"), then come back here. If you don't see it, check your spam folder.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 40)

                Button {
                    check(tellsIfNotVerified: true)
                } label: {
                    Group {
                        if isWorking { ProgressView() } else { Text("I've Verified My Email") }
                    }
                    .font(.cardTitle)
                    .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.blue)
                .disabled(isWorking)

                if let message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(isError ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                        .multilineTextAlignment(.center)
                }

                Button(secondsUntilResend > 0 ? "Resend Email in \(secondsUntilResend)s" : "Resend Email") { send() }
                    .font(.subheadline)
                    .monospacedDigit()
                    .disabled(secondsUntilResend > 0 || isWorking)

                Button("Do This Later", action: onDone)
                    .font(.subheadline)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 32)
        }
        .background(Color.screenBackground)
        .onAppear {
            guard !hasStarted else { return }
            hasStarted = true
            send()
        }
        .onChange(of: scenePhase) { _, phase in
            // Back from the Mail app: move on by itself if the link was opened.
            if phase == .active { check(tellsIfNotVerified: false) }
        }
        .task(id: secondsUntilResend) {
            guard secondsUntilResend > 0 else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { secondsUntilResend -= 1 }
        }
    }

    private func send() {
        run {
            try await auth.sendEmailVerification()
            secondsUntilResend = 30
            isError = false
            message = "Email sent."
        }
    }

    private func check(tellsIfNotVerified: Bool) {
        guard !isWorking else { return }
        run {
            if try await auth.checkEmailVerified() {
                onDone()
            } else if tellsIfNotVerified {
                isError = true
                message = "Your email isn't verified yet. Open the link we sent, then try again."
            }
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        isWorking = true
        message = nil
        Task {
            do {
                try await work()
            } catch {
                isError = true
                message = AuthModel.message(for: error, method: .email)
            }
            isWorking = false
        }
    }
}

/// How this account signs in, for every Profile screen: the email or phone number, a reminder
/// while the email isn't verified, and Change Password for accounts that have one.
struct SignInDetailsRows: View {
    @Environment(AuthModel.self) private var auth
    @State private var sheet: SheetKind?

    private enum SheetKind: Identifiable {
        case verifyEmail, changePassword
        var id: Self { self }
    }

    var body: some View {
        if let phoneNumber = auth.phoneNumber {
            LabeledContent("Phone", value: PhoneNumber.display(phoneNumber))
        }
        if let email = auth.email {
            LabeledContent("Email", value: email)
                // On this row because it stays put when the Verify row goes away.
                .sheet(item: $sheet) { kind in
                    switch kind {
                    case .verifyEmail: VerifyEmailView { sheet = nil }
                    case .changePassword: ChangePasswordView()
                    }
                }
            if auth.needsEmailVerification {
                Button("Verify Your Email", systemImage: "envelope.badge") { sheet = .verifyEmail }
            }
            if auth.hasPassword {
                Button("Change Password", systemImage: "key") { sheet = .changePassword }
            }
        }
    }
}

#Preview {
    VerifyEmailView {}
        .environment(AuthModel())
}
