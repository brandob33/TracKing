import SwiftUI
import SwiftData
import AuthenticationServices

/// Deletes the signed-in account after a clear warning and a fresh sign-in, then clears this
/// phone's copy of the team's data.
struct DeleteAccountButton: View {
    @Environment(AuthModel.self) private var auth
    @Environment(\.modelContext) private var modelContext

    @State private var isConfirming = false
    @State private var isAskingPassword = false
    @State private var password = ""
    @State private var isAskingCode = false
    @State private var phoneVerificationID = ""
    @State private var phoneCode = ""
    @State private var isDeleting = false
    @State private var errorMessage: String?

    var body: some View {
        Button(role: .destructive) {
            isConfirming = true
        } label: {
            HStack {
                Label("Delete Account", systemImage: "trash")
                if isDeleting {
                    Spacer()
                    ProgressView()
                }
            }
        }
        .disabled(isDeleting)
        .confirmationDialog("Delete Your Account?", isPresented: $isConfirming, titleVisibility: .visible) {
            Button("Delete Account", role: .destructive) {
                switch auth.signInMethod {
                case .email:
                    password = ""
                    isAskingPassword = true
                case .phone:
                    sendCode()
                case .apple, .google:
                    delete()
                }
            }
        } message: {
            Text(warning)
        }
        .alert("Enter Your Password", isPresented: $isAskingPassword) {
            SecureField("Password", text: $password)
            Button("Delete Account", role: .destructive) { delete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Confirm it's you to delete your account.")
        }
        .alert("Enter Your Code", isPresented: $isAskingCode) {
            TextField("Code", text: $phoneCode)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
            Button("Delete Account", role: .destructive) { delete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("We texted a code to \(PhoneNumber.display(auth.phoneNumber ?? "your phone")). Enter it to delete your account.")
        }
        .alert("Couldn't Delete Your Account", isPresented: Binding { errorMessage != nil } set: { if !$0 { errorMessage = nil } }) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var warning: String {
        let confirm = switch auth.signInMethod {
        case .apple: "You'll confirm with Sign in with Apple first."
        case .google: "You'll confirm with Google first."
        case .email: "You'll enter your password first."
        case .phone: "We'll text you a code to enter first."
        }
        if auth.deletesTeam {
            return "This deletes your account and your team, \(auth.team?.name ?? "your team"), for everyone: the plan, Library, roster, and every logged time. This can't be undone. \(confirm)"
        }
        return "This deletes your account and the times you logged. Times your coach logged stay with the team without your name. This can't be undone. \(confirm)"
    }

    /// Texts a phone account the code that confirms it's really them.
    private func sendCode() {
        guard let number = auth.phoneNumber else { return }
        isDeleting = true
        Task {
            defer { isDeleting = false }
            do {
                phoneVerificationID = try await auth.sendPhoneCode(to: number)
                phoneCode = ""
                isAskingCode = true
            } catch {
                errorMessage = AuthModel.message(for: error, method: .phone)
            }
        }
    }

    private func delete() {
        isDeleting = true
        Task {
            defer { isDeleting = false }
            do {
                try await auth.deleteAccount(password: password, phoneVerificationID: phoneVerificationID, phoneCode: phoneCode)
                eraseLocalData()
            } catch let error as ASAuthorizationError where error.code == .canceled {
                // Closing the Apple sheet just cancels; nothing was deleted.
            } catch {
                errorMessage = AuthModel.message(for: error, method: auth.signInMethod)
            }
        }
    }

    /// Clears the team's plan, Library, roster, and times from this phone, leaving it like a new install.
    private func eraseLocalData() {
        LocalTeamData.erase(in: modelContext, forgetDeviceAthlete: true)
    }
}
