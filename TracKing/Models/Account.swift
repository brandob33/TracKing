import Foundation
import Observation
import CryptoKit
import FirebaseCore
import FirebaseAuth
import FirebaseFirestore
import GoogleSignIn
import AuthenticationServices
import UIKit

// MARK: - Firestore documents

/// `users/{uid}`: the signed-in person. The account type is picked when the account is made
/// and decides whether they get the coach's tabs or the athlete's.
struct UserAccount: Codable, Equatable {
    var name: String
    var role: AppRole
    /// The team they coach or belong to, once they've created or joined one.
    var teamID: String?
    var createdAt: Date = .now
}

/// `teams/{teamID}`: a team, and the code athletes type to join it.
struct Team: Codable, Equatable {
    var name: String
    var joinCode: String
    /// The coach who made the team.
    var createdBy: String
    var createdAt: Date = .now
}

/// `teams/{teamID}/members/{uid}`: someone on the team. Coaches assign the groups.
struct TeamMember: Codable, Equatable {
    var name: String
    var role: AppRole
    var eventGroupID: String = ""
    var genderGroupID: String = ""
    /// The code an athlete joined with. The security rules check it against the team's code.
    var joinCode: String?
}

enum AccountError: LocalizedError {
    case noTeamForCode
    case notSignedIn
    case appleSignInFailed
    case googleSignInFailed

    var errorDescription: String? {
        switch self {
        case .noTeamForCode: "No team uses that code. Check it with your coach."
        case .notSignedIn: "You're signed out. Sign in and try again."
        case .appleSignInFailed: "Sign in with Apple didn't finish. Try again."
        case .googleSignInFailed: "Google sign-in didn't finish. Try again."
        }
    }
}

// MARK: - Error messages

/// How someone tried to sign in, so an error can say what to do next.
enum SignInMethod {
    case email, apple, google
}

extension AuthModel {
    /// Turns Firebase's errors into something a coach or athlete can act on. The full error
    /// is printed to the Xcode console, since Firebase's detailed reason lives there.
    static func message(for error: Error, method: SignInMethod) -> String {
        let nsError = error as NSError
        print("Sign-in error (\(method)): \(nsError.domain) \(nsError.code) \(nsError.userInfo)")

        guard nsError.domain == AuthErrorDomain, let code = AuthErrorCode(rawValue: nsError.code) else {
            return error.localizedDescription
        }
        switch code {
        case .invalidCredential, .wrongPassword, .userNotFound:
            switch method {
            case .email:
                // With email enumeration protection on, a wrong password and an email with no
                // account both come back as an invalid credential.
                return "That email and password don't match an account. Check them, or tap Create an account if you're new."
            case .apple:
                return "Sign in with Apple couldn't be verified. Try again, or use email."
            case .google:
                return "Google sign-in couldn't be verified. Try again, or use email."
            }
        case .emailAlreadyInUse:
            return "There's already an account with this email. Switch to Sign In."
        case .accountExistsWithDifferentCredential:
            return "This email is already used with a different sign-in method. Try Apple, Google, or email instead."
        case .invalidEmail:
            return "That doesn't look like an email address."
        case .weakPassword:
            return "Choose a password with at least 6 characters."
        case .networkError:
            return "No connection. Check your internet and try again."
        case .tooManyRequests:
            return "Too many tries. Wait a minute and try again."
        case .userDisabled:
            return "This account has been turned off."
        default:
            return error.localizedDescription
        }
    }
}

// MARK: - Sign in with Apple, again

/// Asks for Sign in with Apple outside the sign-in screen, to confirm it's really the account
/// holder before deleting the account.
@MainActor
final class AppleReauthentication: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var continuation: CheckedContinuation<ASAuthorizationAppleIDCredential, any Error>?
    /// Keeps the request alive until Apple answers.
    private static var current: AppleReauthentication?

    static func request(hashedNonce: String) async throws -> ASAuthorizationAppleIDCredential {
        let handler = AppleReauthentication()
        current = handler
        defer { current = nil }
        return try await withCheckedThrowingContinuation { continuation in
            handler.continuation = continuation
            let request = ASAuthorizationAppleIDProvider().createRequest()
            request.nonce = hashedNonce
            let controller = ASAuthorizationController(authorizationRequests: [request])
            controller.delegate = handler
            controller.presentationContextProvider = handler
            controller.performRequests()
        }
    }

    nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        let credential = authorization.credential as? ASAuthorizationAppleIDCredential
        MainActor.assumeIsolated {
            if let credential {
                continuation?.resume(returning: credential)
            } else {
                continuation?.resume(throwing: AccountError.appleSignInFailed)
            }
            continuation = nil
        }
    }

    nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: any Error) {
        MainActor.assumeIsolated {
            continuation?.resume(throwing: error)
            continuation = nil
        }
    }

    nonisolated func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .first { $0.isKeyWindow } ?? ASPresentationAnchor()
        }
    }
}

// MARK: - Auth model

/// Who's signed in, their account, and their team. Watches Firebase Auth and loads the
/// matching Firestore documents, so the app can show sign-in, account setup, or the tabs.
@MainActor
@Observable
final class AuthModel {
    enum State: Equatable {
        case loading
        case signedOut
        /// Signed in, but hasn't picked an account type yet.
        case needsAccount
        case ready
        /// The account couldn't be loaded, e.g. offline on first launch.
        case failed(String)
    }

    private(set) var state: State = .loading
    private(set) var uid: String?
    private(set) var account: UserAccount?
    private(set) var team: Team?
    /// The name Sign in with Apple gave us, offered on the account screen.
    var suggestedName = ""

    private(set) var email: String?

    @ObservationIgnored private var listener: AuthStateDidChangeListenerHandle?
    @ObservationIgnored private var db: Firestore { Firestore.firestore() }
    /// The random value for the Sign in with Apple request in progress.
    @ObservationIgnored private var appleNonce: String?

    func start() {
        guard listener == nil else { return }
        // Xcode previews don't run the app's startup, so Firebase isn't configured there.
        guard FirebaseApp.app() != nil else {
            state = .signedOut
            return
        }
        listener = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            let email = user?.email
            Task {
                self?.email = email
                await self?.userChanged(user?.uid)
            }
        }
    }

    private func userChanged(_ uid: String?) async {
        guard let uid else {
            self.uid = nil
            account = nil
            team = nil
            state = .signedOut
            return
        }
        self.uid = uid
        await loadAccount()
    }

    func loadAccount() async {
        guard let uid else { return }
        do {
            let snapshot = try await db.collection("users").document(uid).getDocument()
            if snapshot.exists {
                account = try snapshot.data(as: UserAccount.self)
                await loadTeam()
                state = .ready
            } else {
                state = .needsAccount
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private func loadTeam() async {
        guard let teamID = account?.teamID else {
            team = nil
            return
        }
        team = try? await db.collection("teams").document(teamID).getDocument().data(as: Team.self)
    }

    // MARK: Email

    func signIn(email: String, password: String) async throws {
        try await Auth.auth().signIn(withEmail: email, password: password)
    }

    func createUser(email: String, password: String) async throws {
        try await Auth.auth().createUser(withEmail: email, password: password)
    }

    func sendPasswordReset(to email: String) async throws {
        try await Auth.auth().sendPasswordReset(withEmail: email)
    }

    // MARK: Apple

    /// A fresh random value for a Sign in with Apple request. The request carries its hash,
    /// and Firebase checks the original, so a stolen Apple token can't be replayed.
    func prepareAppleNonce() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let nonce = bytes.map { String(format: "%02x", $0) }.joined()
        appleNonce = nonce
        return SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func signInWithApple(idToken: Data?, fullName: PersonNameComponents?) async throws {
        guard let idToken, let token = String(data: idToken, encoding: .utf8), let nonce = appleNonce else {
            throw AccountError.appleSignInFailed
        }
        if let fullName {
            suggestedName = PersonNameComponentsFormatter().string(from: fullName)
        }
        let credential = OAuthProvider.appleCredential(withIDToken: token, rawNonce: nonce, fullName: fullName)
        try await Auth.auth().signIn(with: credential)
        appleNonce = nil
    }

    // MARK: Google

    /// Shows Google's sign-in sheet, then signs in to Firebase with the Google account.
    func signInWithGoogle() async throws {
        try await Auth.auth().signIn(with: googleCredential())
    }

    /// Shows Google's sign-in sheet and returns the Firebase credential for the account picked.
    private func googleCredential() async throws -> AuthCredential {
        guard let clientID = FirebaseApp.app()?.options.clientID, let presenter = Self.topViewController() else {
            throw AccountError.googleSignInFailed
        }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
        guard let idToken = result.user.idToken?.tokenString else {
            throw AccountError.googleSignInFailed
        }
        if let name = result.user.profile?.name {
            suggestedName = name
        }
        return GoogleAuthProvider.credential(withIDToken: idToken, accessToken: result.user.accessToken.tokenString)
    }

    /// The screen Google's sign-in sheet is shown over.
    private static func topViewController() -> UIViewController? {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }

    func signOut() {
        try? Auth.auth().signOut()
        GIDSignIn.sharedInstance.signOut()
    }

    // MARK: Account and team

    /// Saves the account type and name. Team setup comes next, or later from Team or Profile.
    func createAccount(name: String, role: AppRole) async throws {
        guard let uid else { throw AccountError.notSignedIn }
        let account = UserAccount(name: name, role: role)
        let batch = db.batch()
        try batch.setData(from: account, forDocument: db.collection("users").document(uid))
        try await batch.commit()
        self.account = account
    }

    /// Makes a team with this coach on it, and a join code for their athletes.
    func createTeam(named name: String) async throws {
        guard let uid, let account else { throw AccountError.notSignedIn }
        let code = try await unusedJoinCode()
        let teamRef = db.collection("teams").document()
        let team = Team(name: name, joinCode: code, createdBy: uid)
        let coach = TeamMember(name: account.name, role: .coach)

        // All at once, so the security rules see the team, the coach, and the code together.
        let batch = db.batch()
        try batch.setData(from: team, forDocument: teamRef)
        try batch.setData(from: coach, forDocument: teamRef.collection("members").document(uid))
        batch.setData(["teamID": teamRef.documentID], forDocument: db.collection("joinCodes").document(code))
        batch.setData(["teamID": teamRef.documentID], forDocument: db.collection("users").document(uid), merge: true)
        try await batch.commit()

        self.account?.teamID = teamRef.documentID
        self.team = team
    }

    /// Joins the team that uses this code, as an athlete.
    func joinTeam(code: String) async throws {
        guard let uid, let account else { throw AccountError.notSignedIn }
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty else { throw AccountError.noTeamForCode }
        let lookup = try await db.collection("joinCodes").document(code).getDocument()
        guard let teamID = lookup.data()?["teamID"] as? String else { throw AccountError.noTeamForCode }

        let member = TeamMember(name: account.name, role: .athlete, joinCode: code)
        let batch = db.batch()
        try batch.setData(from: member, forDocument: db.collection("teams").document(teamID).collection("members").document(uid))
        batch.setData(["teamID": teamID], forDocument: db.collection("users").document(uid), merge: true)
        try await batch.commit()

        self.account?.teamID = teamID
        await loadTeam()
    }

    /// Changes the account's name, and the name the team sees.
    func updateName(_ name: String) async throws {
        guard let uid, account != nil else { throw AccountError.notSignedIn }
        let batch = db.batch()
        batch.setData(["name": name], forDocument: db.collection("users").document(uid), merge: true)
        if let teamID = account?.teamID {
            batch.setData(["name": name], forDocument: db.collection("teams").document(teamID).collection("members").document(uid), merge: true)
        }
        try await batch.commit()
        account?.name = name
    }

    // MARK: Deleting the account

    /// How this account signs in, which decides how it confirms before being deleted.
    var signInMethod: SignInMethod {
        let providers = Auth.auth().currentUser?.providerData.map(\.providerID) ?? []
        if providers.contains("apple.com") { return .apple }
        if providers.contains("google.com") { return .google }
        return .email
    }

    /// Whether deleting this account also deletes the team: true for the coach who made it.
    var deletesTeam: Bool {
        guard let uid, account?.role == .coach, let team else { return false }
        return team.createdBy == uid
    }

    /// Deletes the account and everything that belongs only to it, as App Review requires.
    ///
    /// Signing in again comes first (Firebase only deletes a recently signed-in user), so if
    /// that's cancelled nothing has been deleted yet. Then:
    /// - A coach who made the team deletes the whole team: plan, Library, times, members, and code.
    /// - An athlete deletes their own logged times and their place on the team. Times their
    ///   coach logged stay with the team, without a name.
    /// - The account document, the Sign in with Apple token, and the sign-in itself go last.
    ///
    /// - Parameter password: Needed for email accounts.
    func deleteAccount(password: String = "") async throws {
        guard let user = Auth.auth().currentUser, let uid else { throw AccountError.notSignedIn }

        var appleAuthorizationCode: String?
        switch signInMethod {
        case .email:
            guard let email = user.email else { throw AccountError.notSignedIn }
            try await user.reauthenticate(with: EmailAuthProvider.credential(withEmail: email, password: password))
        case .google:
            try await user.reauthenticate(with: googleCredential())
        case .apple:
            let nonce = prepareAppleNonce()
            let credential = try await AppleReauthentication.request(hashedNonce: nonce)
            guard let tokenData = credential.identityToken, let token = String(data: tokenData, encoding: .utf8), let rawNonce = appleNonce else {
                throw AccountError.appleSignInFailed
            }
            try await user.reauthenticate(with: OAuthProvider.appleCredential(withIDToken: token, rawNonce: rawNonce, fullName: nil))
            appleNonce = nil
            appleAuthorizationCode = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
        }

        TeamSync.shared.stop()
        if let teamID = account?.teamID {
            if deletesTeam {
                try await deleteTeam(teamID)
            } else {
                try await leaveTeam(teamID, uid: uid)
            }
        }
        try await db.collection("users").document(uid).delete()

        // Apple asks apps to revoke the token so the app no longer shows under the person's
        // Apple ID settings.
        if let appleAuthorizationCode {
            try? await Auth.auth().revokeToken(withAuthorizationCode: appleAuthorizationCode)
        }
        try await user.delete()
        GIDSignIn.sharedInstance.signOut()
    }

    /// Deletes a team and everything under it. Only its creator can, per the security rules.
    private func deleteTeam(_ teamID: String) async throws {
        let teamRef = db.collection("teams").document(teamID)
        // Members last, since the rules check the coach's member document for every other delete.
        for collection in ["results", "workouts", "weeks", "eventGroups", "series", "templates"] {
            try await deleteAll(try await teamRef.collection(collection).getDocuments().documents.map(\.reference))
        }
        for chat in try await teamRef.collection("chats").getDocuments().documents {
            try await ChatStore.deleteChat(chat.reference)
        }
        if let code = team?.joinCode {
            try await db.collection("joinCodes").document(code).delete()
        }
        let members = try await teamRef.collection("members").getDocuments().documents.map(\.reference)
        try await deleteAll(members.filter { $0.documentID != uid })
        try await teamRef.delete()
        if let uid {
            try await teamRef.collection("members").document(uid).delete()
        }
    }

    /// Removes an athlete's own times and their place on the team.
    private func leaveTeam(_ teamID: String, uid: String) async throws {
        let teamRef = db.collection("teams").document(teamID)
        let ownTimes = try await teamRef.collection("results")
            .whereField("athleteID", isEqualTo: uid)
            .whereField("loggedByCoach", isEqualTo: false)
            .getDocuments()
        try await deleteAll(ownTimes.documents.map(\.reference))
        try await teamRef.collection("members").document(uid).delete()
    }

    /// Deletes documents in batches, within Firestore's 500-writes-per-batch limit.
    private func deleteAll(_ references: [DocumentReference]) async throws {
        for start in stride(from: 0, to: references.count, by: 400) {
            let batch = db.batch()
            references[start..<min(start + 400, references.count)].forEach { batch.deleteDocument($0) }
            try await batch.commit()
        }
    }

    /// Done with setup: show the tabs.
    func finishSetup() {
        if account != nil {
            state = .ready
        }
    }

    /// Six letters and numbers, leaving out ones that are easy to mix up (0/O, 1/I/L).
    private func unusedJoinCode() async throws -> String {
        let characters = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
        for _ in 0..<5 {
            let code = String((0..<6).map { _ in characters.randomElement()! })
            let existing = try await db.collection("joinCodes").document(code).getDocument()
            if !existing.exists {
                return code
            }
        }
        throw AccountError.noTeamForCode
    }
}
