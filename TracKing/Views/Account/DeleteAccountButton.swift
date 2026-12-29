import SwiftUI
import AuthenticationServices

/// Opens the screen that deletes the signed-in account.
struct DeleteAccountButton: View {
    @State private var isShowingDelete = false

    var body: some View {
        Button("Delete Account", systemImage: "trash", role: .destructive) {
            isShowingDelete = true
        }
        .sheet(isPresented: $isShowingDelete) { DeleteAccountView() }
    }
}

/// Asks whether someone is sure, says what's deleted and what stays, then has them confirm it's
/// them and deletes the account. `ContentView` then clears this phone's copy of the team's data.
struct DeleteAccountView: View {
    @Environment(AuthModel.self) private var auth
    @Environment(\.dismiss) private var dismiss

    /// Past the question, entering a password or a texted code.
    @State private var isConfirming = false
    @State private var password = ""
    @State private var verificationID = ""
    @State private var code = ""
    @State private var isWorking = false
    @State private var message: String?
    @FocusState private var focusedField: Field?

    private enum Field {
        case password
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if isConfirming { confirmStep } else { questionStep }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.screen.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(isWorking)
                }
            }
        }
        .interactiveDismissDisabled(isWorking)
    }

    // MARK: Are you sure?

    @ViewBuilder private var questionStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .foregroundStyle(.red)
                .accessibilityHidden(true)
            Text("Are you sure you want to delete your account?")
                .font(.system(size: 28, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Text("This can't be undone.")
                .foregroundStyle(.secondary)
        }

        if auth.deletesTeam {
            Text("You're the head coach, so this also deletes \(teamName) for everyone on it.")
                .font(.body.weight(.semibold))
                .foregroundStyle(.red)
        }

        list("What gets deleted", items: deleted, icon: "xmark.circle.fill", color: .red)
        list("What stays", items: kept, icon: "info.circle.fill", color: .secondary)

        VStack(spacing: 12) {
            destructiveButton(questionButtonTitle) { start() }
            Button("Keep My Account") { dismiss() }
                .buttonStyle(SignInButtonStyle(kind: .outlined))
                .disabled(isWorking)
        }
        errorText
        Text(nextStep)
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    private var teamName: String { auth.team?.name ?? "your team" }

    /// Matches what `AuthModel.deleteAccount` does.
    private var deleted: [String] {
        if auth.deletesTeam {
            return [
                "Your account and sign-in",
                "\(teamName), with everyone removed from it",
                "The plan, Library, and roster",
                "Every athlete's logged times and check-ins",
                "The team's invites and team code",
            ]
        }
        guard auth.account?.teamID != nil else { return ["Your account and sign-in"] }
        switch auth.account?.role {
        case .athlete:
            return ["Your account and sign-in", "The times you logged yourself", "Your check-ins", "Your place on \(teamName)"]
        default:
            return ["Your account and sign-in", "Your place on \(teamName)"]
        }
    }

    private var kept: [String] {
        var items: [String] = []
        if auth.deletesTeam {
            items.append(auth.team?.teamLevel.protectsEveryAthlete ?? true
                ? "Chats and reports are kept privately for 1 year for safety. No one on the team can see them."
                : "Chats with athletes under 18 and any reports are kept privately for 1 year for safety. No one on the team can see them. Other chats are deleted.")
            if auth.team?.isOnTeamPlan == true {
                items.append("A TracKing Team subscription keeps billing until you cancel it in your Apple account.")
            }
        } else if auth.account?.teamID != nil {
            switch auth.account?.role {
            case .athlete: items.append("Times your coach logged stay with the team, without your name.")
            case .coach: items.append("The team, its plan, and the times you logged for athletes stay.")
            default: items.append("Your athlete's account, plan, and times stay.")
            }
            items.append("Messages you sent stay in team chats under your name.")
        }
        return items
    }

    private var questionButtonTitle: String {
        switch auth.signInMethod {
        case .email: "Continue"
        case .phone: "Text Me a Code"
        case .apple, .google: "Delete My Account"
        }
    }

    private var nextStep: String {
        switch auth.signInMethod {
        case .email: "Next, you'll enter your password. Nothing is deleted until then."
        case .phone: "Next, you'll enter the code we text you. Nothing is deleted until then."
        case .apple: "You'll confirm with Sign in with Apple first."
        case .google: "You'll confirm with Google first."
        }
    }

    @ViewBuilder private func list(_ title: String, items: [String], icon: String, color: Color) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                ForEach(items, id: \.self) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: icon)
                            .foregroundStyle(color)
                            .accessibilityHidden(true)
                        Text(item)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: 14))
        }
    }

    // MARK: Confirm it's you

    @ViewBuilder private var confirmStep: some View {
        let isPhone = auth.signInMethod == .phone
        VStack(alignment: .leading, spacing: 6) {
            Text(isPhone ? "Enter your code" : "Enter your password")
                .font(.system(size: 28, weight: .bold))
                .accessibilityAddTraits(.isHeader)
            Text(isPhone
                ? "We texted a code to \(PhoneNumber.display(auth.phoneNumber ?? "your phone")). Enter it to delete your account."
                : "Enter it to delete your account. This can't be undone.")
                .foregroundStyle(.secondary)
        }

        Group {
            if isPhone {
                OneTimeCodeField(code: $code)
            } else {
                PasswordField(title: "Password", text: $password, contentType: .password, focus: $focusedField, field: .password)
                    .onAppear { focusedField = .password }
            }
        }
        .padding(16)
        .background(Theme.card, in: .rect(cornerRadius: 14))
        .disabled(isWorking)

        destructiveButton("Delete My Account") { delete() }
            .disabled(isPhone ? code.count < OneTimeCodeField.codeLength : password.isEmpty)
        errorText

        if isPhone {
            Button("Text Me a New Code") { sendCode() }
                .font(.subheadline.weight(.semibold))
                .disabled(isWorking)
        }
    }

    private func destructiveButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(role: .destructive, action: action) {
            Group {
                if isWorking { ProgressView() } else { Text(title) }
            }
            .font(.system(size: 19, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 40)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: SignInButtonStyle.cornerRadius))
        .tint(.red)
        .disabled(isWorking)
    }

    @ViewBuilder private var errorText: some View {
        if let message {
            Text(message)
                .font(.footnote)
                .foregroundStyle(.red)
        }
    }

    // MARK: Actions

    private func start() {
        switch auth.signInMethod {
        case .email:
            message = nil
            isConfirming = true
        case .phone: sendCode()
        case .apple, .google: delete()
        }
    }

    /// Texts a phone account the code that confirms it's really them.
    private func sendCode() {
        guard let number = auth.phoneNumber else { return }
        run {
            verificationID = try await auth.sendPhoneCode(to: number)
            code = ""
            isConfirming = true
        }
    }

    private func delete() {
        run {
            try await auth.deleteAccount(password: password, phoneVerificationID: verificationID, phoneCode: code)
            dismiss()
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        isWorking = true
        message = nil
        Task {
            do {
                try await work()
            } catch let error as ASAuthorizationError where error.code == .canceled {
                // Closing the Apple sheet just cancels; nothing was deleted.
            } catch {
                message = AuthModel.message(for: error, method: auth.signInMethod)
            }
            isWorking = false
        }
    }
}

#Preview {
    DeleteAccountView()
        .environment(AuthModel())
}
