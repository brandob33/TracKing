import SwiftUI

/// A password box with an eye button to show what's typed.
struct PasswordField<Field: Hashable>: View {
    let title: String
    @Binding var text: String
    let contentType: UITextContentType
    let focus: FocusState<Field?>.Binding
    let field: Field

    @State private var isVisible = false

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if isVisible {
                    TextField(title, text: $text)
                } else {
                    SecureField(title, text: $text)
                }
            }
            .textContentType(contentType)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused(focus, equals: field)

            Button(isVisible ? "Hide password" : "Show password", systemImage: isVisible ? "eye.slash" : "eye") {
                let wasFocused = focus.wrappedValue == field
                isVisible.toggle()
                // Swapping the box drops the keyboard, so bring it back.
                if wasFocused {
                    Task { focus.wrappedValue = field }
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
        }
    }
}

/// The password rules, each turning green with a checkmark as it's met.
struct PasswordRequirementsView: View {
    let password: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(PasswordRule.allCases) { rule in
                let isMet = rule.isMet(by: password)
                HStack(spacing: 8) {
                    Image(systemName: isMet ? "checkmark.circle.fill" : "circle")
                        .contentTransition(.symbolEffect(.replace))
                    Text(rule.title)
                }
                .foregroundStyle(isMet ? AnyShapeStyle(Theme.go) : AnyShapeStyle(.secondary))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(rule.title)
                .accessibilityValue(isMet ? "Met" : "Not met")
            }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.snappy, value: PasswordRule.allCases.map { $0.isMet(by: password) })
    }
}

/// Changes the password of someone who's signed in, after checking their current one.
struct ChangePasswordView: View {
    @Environment(AuthModel.self) private var auth
    @Environment(\.dismiss) private var dismiss

    @State private var current = ""
    @State private var new = ""
    @State private var confirmation = ""
    @State private var isWorking = false
    @State private var isDone = false
    @State private var message: String?
    @State private var isError = false
    @FocusState private var focusedField: Field?

    enum Field {
        case current, new, confirmation
    }

    private var canSave: Bool {
        !current.isEmpty && PasswordRule.allMet(by: new) && new == confirmation && new != current && !isWorking
    }

    /// Why Save is off, once the new password itself is fine.
    private var hint: String? {
        guard PasswordRule.allMet(by: new) else { return nil }
        if new == current { return "Pick a password that's different from your current one." }
        if !confirmation.isEmpty, new != confirmation { return "The new passwords don't match." }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    PasswordField(title: "Current password", text: $current, contentType: .password, focus: $focusedField, field: .current)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .new }
                } footer: {
                    Button("Forgot your current password?") { sendReset() }
                        .font(.footnote)
                        .disabled(isWorking)
                }

                Section {
                    PasswordField(title: "New password", text: $new, contentType: .newPassword, focus: $focusedField, field: .new)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .confirmation }
                    PasswordField(title: "New password again", text: $confirmation, contentType: .newPassword, focus: $focusedField, field: .confirmation)
                        .submitLabel(.done)
                        .onSubmit { if canSave { save() } }
                    PasswordRequirementsView(password: new)
                        .padding(.vertical, 4)
                } footer: {
                    if let hint {
                        Text(hint).foregroundStyle(.red)
                    } else if let message {
                        Text(message).foregroundStyle(isError ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    }
                }
            }
            .listRowBackground(Theme.card)
            }
            .themedList()
            .navigationTitle("Change Password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isWorking)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isWorking {
                        ProgressView()
                    } else {
                        Button("Save") { save() }
                            .disabled(!canSave)
                    }
                }
            }
            .interactiveDismissDisabled(isWorking)
            .onAppear { focusedField = .current }
            .alert("Password Changed", isPresented: $isDone) {
                Button("OK") { dismiss() }
            } message: {
                Text("Use your new password the next time you sign in.")
            }
        }
    }

    private func save() {
        focusedField = nil
        run {
            try await auth.changePassword(from: current, to: new)
            isDone = true
        }
    }

    private func sendReset() {
        guard let email = auth.email else { return }
        run {
            try await auth.sendPasswordReset(to: email)
            isError = false
            message = "Check \(email) for a link to reset your password."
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

#Preview {
    ChangePasswordView()
        .environment(AuthModel())
}
