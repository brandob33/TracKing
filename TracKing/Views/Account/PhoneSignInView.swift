import SwiftUI

/// Signs in or signs up with a phone number: type the number, then the code that's texted to it.
/// A new number goes on to account setup like every other sign-in, with the same age check.
struct PhoneSignInView: View {
    @Environment(AuthModel.self) private var auth
    @Environment(\.dismiss) private var dismiss

    @State private var number = ""
    @State private var code = ""
    /// Set once a code has been texted.
    @State private var verificationID: String?
    @State private var isWorking = false
    @State private var message: String?
    @State private var secondsUntilResend = 0
    @FocusState private var focusedField: Field?

    enum Field {
        case number, code
    }

    static let codeLength = 6

    private var normalizedNumber: String? { PhoneNumber.normalized(number) }
    private var isEnteringCode: Bool { verificationID != nil }

    private var canSubmit: Bool {
        !isWorking && (isEnteringCode ? code.count == Self.codeLength : normalizedNumber != nil)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(isEnteringCode ? "Enter your code" : "What's your number?")
                            .font(.system(size: 32, weight: .bold))
                        Text(isEnteringCode
                            ? "We texted a \(Self.codeLength)-digit code to \(PhoneNumber.display(normalizedNumber ?? number))."
                            : "We'll text you a code to sign in or make an account.")
                            .foregroundStyle(.secondary)
                    }

                    Group {
                        if isEnteringCode {
                            TextField("Code", text: $code)
                                .textContentType(.oneTimeCode)
                                .keyboardType(.numberPad)
                                .font(.system(.title2, design: .monospaced).weight(.semibold))
                                .focused($focusedField, equals: .code)
                                .onChange(of: code) { _, newValue in codeChanged(newValue) }
                        } else {
                            TextField("Phone number", text: $number)
                                .textContentType(.telephoneNumber)
                                .keyboardType(.phonePad)
                                .font(.title3)
                                .focused($focusedField, equals: .number)
                        }
                    }
                    .padding(16)
                    .background(.background, in: .rect(cornerRadius: 14))

                    Button {
                        submit()
                    } label: {
                        Group {
                            if isWorking {
                                ProgressView().tint(.white)
                            } else {
                                Text(isEnteringCode ? "Continue" : "Text Me a Code")
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SignInButtonStyle(kind: .filled))
                    .disabled(!canSubmit)

                    if let message {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    if isEnteringCode {
                        HStack {
                            Button(secondsUntilResend > 0 ? "Resend in \(secondsUntilResend)s" : "Resend Code") { sendCode() }
                                .monospacedDigit()
                                .disabled(secondsUntilResend > 0)
                            Spacer()
                            Button("Change Number") { changeNumber() }
                        }
                        .font(.subheadline.weight(.semibold))
                        .disabled(isWorking)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Already use TracKing with Apple, Google, or email? Go back and sign in that way. A phone number makes a separate account.")
                            Text("Message and data rates may apply. Google sends the text for us and uses your number to prevent spam and abuse.")
                        }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.screenBackground)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onAppear { focusedField = .number }
            .task(id: secondsUntilResend) {
                guard secondsUntilResend > 0 else { return }
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { secondsUntilResend -= 1 }
            }
        }
    }

    private func submit() {
        if isEnteringCode { signIn() } else { sendCode() }
    }

    private func codeChanged(_ newValue: String) {
        let digits = String(newValue.filter { $0.isASCII && $0.isNumber }.prefix(Self.codeLength))
        guard digits == newValue else {
            code = digits
            return
        }
        // Continue by itself once the whole code is in, typed or filled in from Messages.
        if canSubmit { signIn() }
    }

    private func sendCode() {
        guard let normalizedNumber else { return }
        run {
            verificationID = try await auth.sendPhoneCode(to: normalizedNumber)
            code = ""
            secondsUntilResend = 30
            focusedField = .code
        }
    }

    private func signIn() {
        guard let verificationID else { return }
        run {
            try await auth.signInWithPhone(verificationID: verificationID, code: code)
            // Signed in: the app moves on to account setup or the tabs.
            dismiss()
        }
    }

    private func changeNumber() {
        verificationID = nil
        code = ""
        message = nil
        secondsUntilResend = 0
        focusedField = .number
    }

    private func run(_ work: @escaping () async throws -> Void) {
        isWorking = true
        message = nil
        Task {
            do {
                try await work()
            } catch {
                message = AuthModel.message(for: error, method: .phone)
            }
            isWorking = false
        }
    }
}

#Preview {
    PhoneSignInView()
        .environment(AuthModel())
}
