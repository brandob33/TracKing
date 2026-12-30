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
    /// People this person blocked in chat, by account ID. Their messages are hidden from them.
    var blockedIDs: [String]?
    /// Birthday, asked at sign-up: no one under 13, coaches and parents 18 or older, and youth
    /// protections for athletes under 18. Accounts made before it was asked set it once, and it
    /// can't be changed afterward.
    var birthYear: Int?
    var birthMonth: Int?
    var birthDay: Int?

    var birthDate: BirthDate? {
        guard let birthYear, let birthMonth, let birthDay else { return nil }
        return BirthDate(year: birthYear, month: birthMonth, day: birthDay)
    }

    /// Whether youth protections apply to this person. Unknown counts as yes.
    var isMinor: Bool { birthDate?.isMinor ?? true }
}

/// `teams/{teamID}`: a team, and the code athletes type to join it.
struct Team: Codable, Equatable {
    var name: String
    var joinCode: String
    /// The coach who made the team.
    var createdBy: String
    var createdAt: Date = .now
    /// The coach in charge, who manages the other coaches. Teams made before there were
    /// assistant coaches don't have one, and their creator is head coach.
    var headCoachID: String?
    /// Whether the join code lets athletes straight in. When off, they wait for approval.
    var autoAcceptAthletes: Bool?
    /// When the join code stops working, if the head coach set a limit.
    var joinCodeExpiresAt: Date?
    /// When the paid Team plan runs out. Only the server sets it, after checking Apple's receipt.
    var planExpiresAt: Date?
    /// Athletes on the team or waiting for approval, counted by the server.
    var athleteCount: Int?
    /// High school, college, or personal training (`TeamLevel`). Teams made before it was
    /// asked count as high school, which has the most protections.
    var level: String?
    /// The event group new athletes start in, picked by the head coach. Missing means the first group.
    var newAthleteGroupID: String?

    var teamLevel: TeamLevel { level.flatMap(TeamLevel.init) ?? .highSchool }

    /// The group a new athlete starts in: the head coach's pick, or the first group if that's gone
    /// or was never picked. Empty when the team has no groups.
    func newAthleteGroup(from groupIDs: [String]) -> String {
        if let newAthleteGroupID, groupIDs.contains(newAthleteGroupID) { return newAthleteGroupID }
        return groupIDs.first ?? ""
    }

    /// Free teams have up to this many athletes.
    static let freeAthleteLimit = 5

    var headCoach: String { headCoachID ?? createdBy }

    /// Whether the team is on the paid Team plan: unlimited athletes, assistant coaches, and chat.
    var isOnTeamPlan: Bool {
        planExpiresAt.map { $0 > .now } ?? false
    }

    /// A Free team that already has as many athletes as it can.
    var isFull: Bool {
        !isOnTeamPlan && (athleteCount ?? 0) >= Self.freeAthleteLimit
    }
    var acceptsAthletesAutomatically: Bool { autoAcceptAthletes ?? true }

    var isJoinCodeExpired: Bool {
        joinCodeExpiresAt.map { $0 <= .now } ?? false
    }
}

/// `joinCodes/{code}`: points a join code at its team, with what an athlete needs to know
/// before joining. The team document is what the security rules check.
struct JoinCodeLookup: Codable {
    var teamID: String
    var autoAcceptAthletes: Bool?
    var expiresAt: Date?
}

/// `teams/{teamID}/members/{uid}`: someone on the team. Coaches assign the groups.
struct TeamMember: Codable, Hashable {
    var name: String
    var role: AppRole
    var eventGroupID: String = ""
    var genderGroupID: String = ""
    /// The code an athlete joined with. The security rules check it against the team's code.
    var joinCode: String?
    /// "pending" while an athlete waits for a coach to approve them. Missing means on the team.
    var status: String?
    /// What an assistant coach may do, as `CoachPermission` raw values. The head coach has all.
    var permissions: [String]?
    /// The coach invite an assistant joined with, or the parent invite a parent joined with.
    var inviteCode: String?
    /// For an athlete: the day they turn 18, "YYYY-MM-DD". Until then youth protections apply
    /// to them on any team. The security rules check it against their birthday.
    var adultOn: String?
    /// For a parent: the athlete they're looking at now. Parents see that athlete's plan and
    /// times, and can't change anything.
    var athleteID: String?
    /// For a parent: every athlete they follow (siblings on the same team), up to 4.
    var athleteIDs: [String]?
    /// For an athlete: the name their coach added before they joined, once they've claimed it.
    /// Set by the server.
    var rosterID: String?
    /// For an athlete: that roster name, to show the coach what they're linked to. Set by the server.
    var rosterName: String?
    /// For an athlete: they picked their own event group when they joined. A coach can change it.
    var choseOwnGroup: Bool?

    var isPending: Bool { status == TeamMember.pending }

    static let pending = "pending"
}

/// What the head coach can let an assistant coach do. The raw values are what the security
/// rules check, so they must not change.
enum CoachPermission: String, CaseIterable, Identifiable, Codable {
    case timing
    case plan
    case roster
    case chats
    case results

    var id: Self { self }

    var title: String {
        switch self {
        case .timing: "Time & Log Results"
        case .plan: "Edit the Plan"
        case .roster: "Manage Roster"
        case .chats: "Manage Chats"
        case .results: "View Results & Analytics"
        }
    }

    var detail: String {
        switch self {
        case .timing: "Run the Workout tab, and log or fix anyone's times."
        case .plan: "Sessions, weeks, event groups, the Library, and PDF import."
        case .roster: "Assign groups, approve new athletes, and remove athletes."
        case .chats: "Make, edit, and delete chats, and delete any message."
        case .results: "See every athlete's times in Results and Analytics."
        }
    }

    var systemImage: String {
        switch self {
        case .timing: "stopwatch"
        case .plan: "calendar"
        case .roster: "person.3"
        case .chats: "bubble.left.and.bubble.right"
        case .results: "chart.xyaxis.line"
        }
    }

    /// A common starting point for a new assistant.
    static let assistantPreset: Set<CoachPermission> = [.timing, .chats, .results]
}

/// What the person using this phone can do on their team, for the tabs, the screens, and sync.
struct TeamAccess: Equatable {
    var role: AppRole
    var isHeadCoach: Bool
    var permissions: Set<CoachPermission>

    func can(_ permission: CoachPermission) -> Bool {
        role == .coach && (isHeadCoach || permissions.contains(permission))
    }

    var isCoach: Bool { role == .coach }

    static let athlete = TeamAccess(role: .athlete, isHeadCoach: false, permissions: [])
    /// A parent: sees their athlete's plan, times, and announcements, and changes nothing.
    static let parent = TeamAccess(role: .parent, isHeadCoach: false, permissions: [])

    var isParent: Bool { role == .parent }
    /// Full access, for previews and teams made before assistant coaches.
    static let headCoach = TeamAccess(role: .coach, isHeadCoach: true, permissions: Set(CoachPermission.allCases))
}

enum AccountError: LocalizedError {
    case noTeamForCode
    case joinCodeExpired
    case teamFull
    case noInviteForCode
    case inviteUsed
    case inviteExpired
    case noParentInviteForCode
    case siblingOnOtherTeam
    case alreadyFollowing
    case tooYoung
    case adultsOnly
    case notSignedIn
    case wrongCurrentPassword
    case wrongPasswordToDelete
    case appleSignInFailed
    case googleSignInFailed

    var errorDescription: String? {
        switch self {
        case .noTeamForCode: "No team uses that code. Check it with your coach."
        case .joinCodeExpired: "That code has expired. Ask your coach for the new one."
        case .teamFull: "Couldn't join. The team may be full: Free teams have up to \(Team.freeAthleteLimit) athletes. Ask your coach."
        case .noInviteForCode: "No coach invite uses that code. Check it with your head coach."
        case .inviteUsed: "That invite has already been used. Ask your head coach for a new one."
        case .inviteExpired: "That invite has expired. Ask your head coach for a new one."
        case .noParentInviteForCode: "No parent invite uses that code. Ask your athlete or their coach for a new one."
        case .siblingOnOtherTeam: "That invite is for an athlete on another team. For now, one parent account follows athletes on one team."
        case .alreadyFollowing: "You already follow this athlete."
        case .tooYoung: "TracKing is for ages \(BirthDate.minimumAge) and up."
        case .adultsOnly: "Coach and parent accounts are for adults 18 and older. Athletes can pick I'm an athlete."
        case .notSignedIn: "You're signed out. Sign in and try again."
        case .wrongCurrentPassword: "Your current password isn't right. Check it and try again."
        case .wrongPasswordToDelete: "That password isn't right, so nothing was deleted. Check it and try again."
        case .appleSignInFailed: "Sign in with Apple didn't finish. Try again."
        case .googleSignInFailed: "Google sign-in didn't finish. Try again."
        }
    }
}

// MARK: - Error messages

/// How someone tried to sign in, so an error can say what to do next.
enum SignInMethod {
    case email, apple, google, phone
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
            case .phone:
                return "That code couldn't be verified. Ask for a new one and try again."
            }
        case .emailAlreadyInUse:
            return "There's already an account with this email. Switch to Sign In."
        case .accountExistsWithDifferentCredential:
            return "This email is already used with a different sign-in method. Try Apple, Google, or email instead."
        case .invalidEmail:
            return "That doesn't look like an email address."
        case .weakPassword:
            return "Choose a stronger password: at least \(PasswordRule.minimumLength) characters, with a capital letter, a number, and a special character."
        case .passwordDoesNotMeetRequirements:
            return "That password doesn't meet the rules: at least \(PasswordRule.minimumLength) characters, with a capital letter, a number, and a special character."
        case .invalidPhoneNumber, .missingPhoneNumber:
            return "That doesn't look like a phone number. Outside the US, start with + and the country code."
        case .invalidVerificationCode, .missingVerificationCode:
            return "That code isn't right. Check the text and try again."
        case .sessionExpired, .invalidVerificationID:
            return "That code has expired. Ask for a new one."
        case .quotaExceeded:
            return "We can't send more texts right now. Try again later, or sign in another way."
        case .operationNotAllowed where method == .phone:
            // Phone sign-in or this country is turned off in the Firebase console.
            return "We can't text that number. Sign in with Apple, Google, or email instead."
        case .captchaCheckFailed, .appNotVerified, .missingAppCredential, .invalidAppCredential, .missingAppToken,
             .notificationNotForwarded, .webContextCancelled, .webNetworkRequestFailed:
            return "We couldn't check this phone, so no code was sent. Try again, or sign in another way."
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
    /// This person's place on the team: their groups, approval, and coach permissions.
    private(set) var member: TeamMember?
    /// The name Sign in with Apple gave us, offered on the account screen.
    var suggestedName = ""

    private(set) var email: String?
    /// The number of an account that signs in by text.
    private(set) var phoneNumber: String?
    /// Whether this account signs in with an email and password, so it has a password to change.
    private(set) var hasPassword = false
    private(set) var isEmailVerified = false
    /// An email account was just made and hasn't been asked to verify its email yet.
    private(set) var isAskingToVerifyEmail = false

    /// Only email and password accounts: Apple and Google have already checked theirs.
    var needsEmailVerification: Bool { hasPassword && email != nil && !isEmailVerified }
    /// Goes up when an account is deleted, so the app clears this phone's copy of its data.
    private(set) var deletedAccountCount = 0

    @ObservationIgnored private var listener: AuthStateDidChangeListenerHandle?
    /// True until the first answer at launch about who was already signed in.
    @ObservationIgnored private var isRestoringSignIn = true
    /// Who was signed in when the app was last open: empty after signing out, `nil` if it was
    /// never saved. A saved sign-in that doesn't match isn't used, so signing out always sticks.
    private var lastSignedInUID: String? {
        get { UserDefaults.standard.string(forKey: "LastSignedInUID") }
        set { UserDefaults.standard.set(newValue, forKey: "LastSignedInUID") }
    }
    /// Keep the team and this person's member document current, so a promotion, approval, or
    /// removal shows up without reopening the app.
    @ObservationIgnored private var teamListeners: [any ListenerRegistration] = []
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
            Task {
                self?.updateSignInDetails(from: user)
                await self?.userChanged(user?.uid)
            }
        }
    }

    /// Copies what the screens show about how this person signs in.
    private func updateSignInDetails(from user: User?) {
        email = user?.email
        phoneNumber = user?.phoneNumber
        hasPassword = user?.providerData.contains { $0.providerID == EmailAuthProvider.id } ?? false
        isEmailVerified = user?.isEmailVerified ?? false
    }

    private func userChanged(_ uid: String?) async {
        if isRestoringSignIn {
            isRestoringSignIn = false
            // The app was signed out of this account, but the phone still had it saved.
            if let uid, let last = lastSignedInUID, last != uid {
                try? Auth.auth().signOut()
                await userChanged(nil)
                return
            }
        }
        lastSignedInUID = uid ?? ""
        guard let uid else {
            isAskingToVerifyEmail = false
            self.uid = nil
            account = nil
            stopListeningToTeam()
            team = nil
            member = nil
            state = .signedOut
            return
        }
        self.uid = uid
        // Lets chat notifications reach this phone for this account.
        PushTokenStore.shared.saveIfPossible()
        await loadAccount()
    }

    func loadAccount() async {
        guard let uid else { return }
        do {
            let snapshot = try await db.collection("users").document(uid).getDocument()
            if snapshot.exists {
                let account = try snapshot.data(as: UserAccount.self)
                guard await loadTeam(for: account, uid: uid) else { return }
                state = .ready
            } else {
                state = .needsAccount
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// What this person can do on their team, for the tabs, screens, and sync.
    /// Whether this team has the Team plan's features. Demo mode has everything.
    var isOnTeamPlan: Bool {
        SampleData.isDemo || team?.isOnTeamPlan == true
    }

    var access: TeamAccess {
        if account?.role == .parent { return .parent }
        guard account?.role == .coach else { return .athlete }
        // A coach not on a team yet plans on their own phone, with everything.
        guard account?.teamID != nil else { return .headCoach }
        let permissions = Set((member?.permissions ?? []).compactMap(CoachPermission.init))
        return TeamAccess(role: .coach, isHeadCoach: team.map { $0.headCoach == uid } ?? false, permissions: permissions)
    }

    /// An athlete who asked to join and is waiting for a coach.
    var isPendingApproval: Bool {
        member?.isPending ?? false
    }

    /// For a parent: the athlete they follow, once they've joined with an invite.
    var linkedAthleteID: String? {
        account?.role == .parent ? member?.athleteID : nil
    }

    /// For a parent: the name of the athlete they're looking at.
    var linkedAthleteName: String? {
        linkedAthleteID.flatMap { linkedAthleteNames[$0] }
    }

    /// For a parent: every athlete they follow, in the order they were added.
    var linkedAthleteIDs: [String] {
        guard account?.role == .parent, let member else { return [] }
        return member.athleteIDs ?? member.athleteID.map { [$0] } ?? []
    }

    /// For a parent: the names of the athletes they follow, by ID.
    private(set) var linkedAthleteNames: [String: String] = [:]

    /// The account was made before sign-up asked for a full birthday.
    var needsBirthDate: Bool {
        account != nil && account?.birthDate == nil
    }

    /// Loads the team and this person's member document, then keeps them current. The account,
    /// team, and member are set together, so nothing sees an account without its team.
    /// - Returns: False if someone else signed in, or they signed out, while it loaded.
    private func loadTeam(for account: UserAccount, uid: String) async -> Bool {
        stopListeningToTeam()
        guard let teamID = account.teamID else {
            guard self.uid == uid else { return false }
            self.account = account
            team = nil
            member = nil
            return true
        }
        let teamRef = db.collection("teams").document(teamID)
        let memberRef = teamRef.collection("members").document(uid)
        let team = try? await teamRef.getDocument().data(as: Team.self)
        let member = try? await memberRef.getDocument().data(as: TeamMember.self)
        guard self.uid == uid else { return false }
        self.account = account
        self.team = team
        self.member = member
        // Another load may have finished while this one waited.
        stopListeningToTeam()

        teamListeners.append(teamRef.addSnapshotListener { [weak self] snapshot, _ in
            guard let snapshot else { return }
            MainActor.assumeIsolated {
                if snapshot.exists {
                    self?.team = try? snapshot.data(as: Team.self)
                } else if !snapshot.metadata.isFromCache {
                    self?.leftTeam(teamID)
                }
            }
        })
        teamListeners.append(memberRef.addSnapshotListener { [weak self] snapshot, _ in
            guard let snapshot else { return }
            MainActor.assumeIsolated {
                if snapshot.exists {
                    self?.member = try? snapshot.data(as: TeamMember.self)
                    self?.loadLinkedAthleteName()
                } else if !snapshot.metadata.isFromCache {
                    // Removed by a coach, or a join request was declined.
                    self?.leftTeam(teamID)
                }
            }
        })
        return true
    }

    /// Moves to a team this person just made or joined.
    private func joined(_ teamID: String) async {
        guard let uid, var account else { return }
        account.teamID = teamID
        _ = await loadTeam(for: account, uid: uid)
    }

    /// A parent's screens are titled with their athlete's name.
    private func loadLinkedAthleteName() {
        let ids = linkedAthleteIDs
        guard let teamID = account?.teamID, !ids.isEmpty else {
            linkedAthleteNames = [:]
            return
        }
        Task {
            var names: [String: String] = [:]
            for athleteID in ids {
                let snapshot = try? await db.collection("teams").document(teamID).collection("members").document(athleteID).getDocument()
                names[athleteID] = snapshot?.data()?["name"] as? String ?? "Athlete"
            }
            linkedAthleteNames = names
        }
    }

    /// For a parent following siblings: which one the app shows.
    func switchLinkedAthlete(to athleteID: String) async throws {
        guard let uid, let teamID = account?.teamID, linkedAthleteIDs.contains(athleteID) else { return }
        try await db.collection("teams").document(teamID).collection("members").document(uid).updateData(["athleteID": athleteID])
        member?.athleteID = athleteID
    }

    private func stopListeningToTeam() {
        teamListeners.forEach { $0.remove() }
        teamListeners = []
    }

    /// Forgets a team this person is no longer on, so they can join or make another.
    private func leftTeam(_ teamID: String) {
        guard let uid, account?.teamID == teamID else { return }
        stopListeningToTeam()
        account?.teamID = nil
        team = nil
        member = nil
        db.collection("users").document(uid).updateData(["teamID": FieldValue.delete()])
    }

    /// Takes back a join request that's still waiting for approval.
    func cancelJoinRequest() async throws {
        guard let uid, let teamID = account?.teamID else { return }
        try await db.collection("teams").document(teamID).collection("members").document(uid).delete()
        leftTeam(teamID)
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

    /// Changes the password of the account that's signed in. The current password is checked
    /// first, so someone who picks up an unlocked phone can't take over the account.
    func changePassword(from current: String, to new: String) async throws {
        guard let user = Auth.auth().currentUser, let email = user.email else { throw AccountError.notSignedIn }
        do {
            try await user.reauthenticate(with: EmailAuthProvider.credential(withEmail: email, password: current))
        } catch let error as NSError where error.domain == AuthErrorDomain
                    && [AuthErrorCode.wrongPassword.rawValue, AuthErrorCode.invalidCredential.rawValue].contains(error.code) {
            throw AccountError.wrongCurrentPassword
        }
        try await user.updatePassword(to: new)
    }

    /// Emails the link that proves this address is theirs.
    func sendEmailVerification() async throws {
        guard let user = Auth.auth().currentUser else { throw AccountError.notSignedIn }
        try await user.sendEmailVerification()
    }

    /// Asks Firebase whether the link in the email has been opened.
    func checkEmailVerified() async throws -> Bool {
        guard let user = Auth.auth().currentUser else { throw AccountError.notSignedIn }
        try await user.reload()
        updateSignInDetails(from: Auth.auth().currentUser)
        return isEmailVerified
    }

    /// Verified, or skipped for now: sign-up moves on to the team.
    func finishAskingToVerifyEmail() {
        isAskingToVerifyEmail = false
    }

    // MARK: Phone

    /// Texts a code to a "+15551234567" number. Returns the ID to send back with the code.
    /// Firebase first checks the request comes from the real app, with a silent push or, if
    /// that doesn't arrive, a web page.
    func sendPhoneCode(to number: String) async throws -> String {
        try await PhoneAuthProvider.provider().verifyPhoneNumber(number, uiDelegate: nil)
    }

    /// Signs in with the texted code, making the sign-in if the number is new.
    func signInWithPhone(verificationID: String, code: String) async throws {
        try await Auth.auth().signIn(with: PhoneAuthProvider.provider().credential(withVerificationID: verificationID, verificationCode: code))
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

    /// Someone turned away by the age check at sign-up: deletes the sign-in they just made, so
    /// their email or phone number isn't kept. Accounts already set up are only signed out.
    func signOutAfterAgeCheck() {
        guard account == nil, let user = Auth.auth().currentUser else {
            signOut()
            return
        }
        Task {
            try? await db.collection("users").document(user.uid).collection("private").document("push").delete()
            do {
                try await user.delete()
                GIDSignIn.sharedInstance.signOut()
            } catch {
                signOut()
            }
        }
    }

    func signOut() {
        // Stop this phone getting the account's chat notifications.
        if let uid { PushTokenStore.shared.removeToken(for: uid) }
        lastSignedInUID = ""
        do {
            try Auth.auth().signOut()
        } catch {
            // The phone couldn't remove the saved sign-in. Leave the account anyway;
            // `lastSignedInUID` keeps it from coming back at the next launch.
            Task { await userChanged(nil) }
        }
        GIDSignIn.sharedInstance.signOut()
    }

    // MARK: Account and team

    /// Saves the account type, name, and birthday. Team setup comes next, or later from Team
    /// or Profile. No one under 13 can make an account, and coaches and parents must be adults.
    func createAccount(name: String, role: AppRole, birthDate: BirthDate) async throws {
        guard let uid else { throw AccountError.notSignedIn }
        try Self.check(birthDate: birthDate, role: role)
        let account = UserAccount(name: name, role: role, birthYear: birthDate.year, birthMonth: birthDate.month, birthDay: birthDate.day)
        let batch = db.batch()
        try batch.setData(from: account, forDocument: db.collection("users").document(uid))
        try await batch.commit()
        isAskingToVerifyEmail = needsEmailVerification
        self.account = account
    }

    /// The sign-up age rules: 13 and up, and 18 and up for coaches and parents.
    static func check(birthDate: BirthDate, role: AppRole) throws {
        if birthDate.isTooYoung { throw AccountError.tooYoung }
        if role != .athlete, !birthDate.isAdult { throw AccountError.adultsOnly }
    }

    /// For accounts made before sign-up asked: saves the birthday once, and tells the team when
    /// youth protections end.
    func setBirthDate(_ birthDate: BirthDate) async throws {
        guard let uid, let account else { throw AccountError.notSignedIn }
        try Self.check(birthDate: birthDate, role: account.role)
        let batch = db.batch()
        batch.setData([
            "birthYear": birthDate.year,
            "birthMonth": birthDate.month,
            "birthDay": birthDate.day,
        ], forDocument: db.collection("users").document(uid), merge: true)
        if let teamID = account.teamID, account.role == .athlete {
            batch.setData(["adultOn": birthDate.adultOn], forDocument: db.collection("teams").document(teamID).collection("members").document(uid), merge: true)
        }
        try await batch.commit()
        self.account?.birthYear = birthDate.year
        self.account?.birthMonth = birthDate.month
        self.account?.birthDay = birthDate.day
    }

    /// Changes whether the team is high school, college, or personal training. Head coach only.
    func setTeamLevel(_ level: TeamLevel) async throws {
        guard let teamID = account?.teamID else { throw AccountError.notSignedIn }
        try await db.collection("teams").document(teamID).updateData(["level": level.rawValue])
        team?.level = level.rawValue
    }

    /// Makes a team with this coach on it, and a join code for their athletes.
    func createTeam(named name: String, level: TeamLevel) async throws {
        guard let uid, let account else { throw AccountError.notSignedIn }
        let code = try await Self.unusedCode(in: "joinCodes")
        let teamRef = db.collection("teams").document()
        var team = Team(name: name, joinCode: code, createdBy: uid, headCoachID: uid)
        team.level = level.rawValue
        // New teams approve athletes who join, so a forwarded link can't let a stranger in.
        team.autoAcceptAthletes = false
        let coach = TeamMember(name: account.name, role: .coach)

        // All at once, so the security rules see the team, the coach, and the code together.
        let batch = db.batch()
        try batch.setData(from: team, forDocument: teamRef)
        try batch.setData(from: coach, forDocument: teamRef.collection("members").document(uid))
        try batch.setData(from: JoinCodeLookup(teamID: teamRef.documentID, autoAcceptAthletes: false), forDocument: db.collection("joinCodes").document(code))
        batch.setData(["teamID": teamRef.documentID], forDocument: db.collection("users").document(uid), merge: true)
        try await batch.commit()

        await joined(teamRef.documentID)
    }

    /// Joins the team that uses this code, as an athlete.
    func joinTeam(code: String) async throws {
        guard let uid, let account else { throw AccountError.notSignedIn }
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty else { throw AccountError.noTeamForCode }
        let snapshot = try await db.collection("joinCodes").document(code).getDocument()
        guard snapshot.exists, let lookup = try? snapshot.data(as: JoinCodeLookup.self) else { throw AccountError.noTeamForCode }
        if let expiresAt = lookup.expiresAt, expiresAt <= .now { throw AccountError.joinCodeExpired }
        let teamID = lookup.teamID

        // If the team approves new athletes, they wait as pending until a coach does.
        var member = TeamMember(name: account.name, role: .athlete, joinCode: code)
        member.adultOn = account.birthDate?.adultOn
        if lookup.autoAcceptAthletes == false {
            member.status = TeamMember.pending
        }
        let batch = db.batch()
        try batch.setData(from: member, forDocument: db.collection("teams").document(teamID).collection("members").document(uid))
        batch.setData(["teamID": teamID], forDocument: db.collection("users").document(uid), merge: true)
        do {
            try await batch.commit()
        } catch let error as NSError where error.domain == FirestoreErrorDomain
                    && error.code == FirestoreErrorCode.permissionDenied.rawValue {
            // The code was right and open, so the rules turned it down for the athlete limit.
            throw AccountError.teamFull
        }

        await joined(teamID)
    }

    /// Joins a team as an assistant coach with an invite from its head coach. The invite is
    /// marked used in the same write, so it works only once.
    func joinTeamAsCoach(code: String) async throws {
        guard let uid, let account else { throw AccountError.notSignedIn }
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty else { throw AccountError.noInviteForCode }
        let lookup = try await db.collection("coachInviteCodes").document(code).getDocument()
        guard let teamID = lookup.data()?["teamID"] as? String else { throw AccountError.noInviteForCode }
        let teamRef = db.collection("teams").document(teamID)
        let inviteRef = teamRef.collection("coachInvites").document(code)
        guard let invite = try await inviteRef.getDocument().data() else { throw AccountError.noInviteForCode }
        if invite["usedBy"] is String { throw AccountError.inviteUsed }
        if let expiresAt = (invite["expiresAt"] as? Timestamp)?.dateValue(), expiresAt <= .now { throw AccountError.inviteExpired }

        let member = TeamMember(name: account.name, role: .coach, permissions: invite["permissions"] as? [String] ?? [], inviteCode: code)
        let batch = db.batch()
        try batch.setData(from: member, forDocument: teamRef.collection("members").document(uid))
        batch.updateData(["usedBy": uid, "usedAt": FieldValue.serverTimestamp()], forDocument: inviteRef)
        batch.setData(["teamID": teamID], forDocument: db.collection("users").document(uid), merge: true)
        try await batch.commit()

        await joined(teamID)
    }

    /// Joins a team as a parent with an invite from an athlete or a coach. The invite names the
    /// athlete, works once, and is marked used in the same write.
    func joinTeamAsParent(code: String) async throws {
        guard let uid, let account, account.role == .parent else { throw AccountError.notSignedIn }
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty else { throw AccountError.noParentInviteForCode }
        let lookup = try await db.collection("parentInviteCodes").document(code).getDocument()
        guard let teamID = lookup.data()?["teamID"] as? String else { throw AccountError.noParentInviteForCode }
        let teamRef = db.collection("teams").document(teamID)
        let inviteRef = teamRef.collection("parentInvites").document(code)
        guard let invite = try await inviteRef.getDocument().data(),
              let athleteID = invite["athleteID"] as? String else { throw AccountError.noParentInviteForCode }
        if invite["usedBy"] is String { throw AccountError.inviteUsed }
        if let expiresAt = (invite["expiresAt"] as? Timestamp)?.dateValue(), expiresAt <= .now { throw AccountError.inviteExpired }

        // Already a parent on this team: add a sibling.
        if let currentTeam = account.teamID, self.member != nil {
            guard currentTeam == teamID else { throw AccountError.siblingOnOtherTeam }
            let following = linkedAthleteIDs
            guard !following.contains(athleteID) else { throw AccountError.alreadyFollowing }
            let batch = db.batch()
            batch.updateData([
                "athleteIDs": following + [athleteID],
                "athleteID": athleteID,
                "inviteCode": code,
            ], forDocument: teamRef.collection("members").document(uid))
            batch.updateData(["usedBy": uid, "usedAt": FieldValue.serverTimestamp()], forDocument: inviteRef)
            try await batch.commit()
            return
        }

        var member = TeamMember(name: account.name, role: .parent, inviteCode: code)
        member.athleteID = athleteID
        member.athleteIDs = [athleteID]
        let batch = db.batch()
        try batch.setData(from: member, forDocument: teamRef.collection("members").document(uid))
        batch.updateData(["usedBy": uid, "usedAt": FieldValue.serverTimestamp()], forDocument: inviteRef)
        batch.setData(["teamID": teamID], forDocument: db.collection("users").document(uid), merge: true)
        try await batch.commit()

        await joined(teamID)
    }

    /// Makes a single-use parent invite for an athlete, good for 7 days. Athletes make their
    /// own; coaches who manage the roster can make one for any athlete. Returns the code.
    func makeParentInvite(for athleteID: String) async throws -> String {
        guard let uid, let teamID = account?.teamID else { throw AccountError.notSignedIn }
        let code = try await Self.unusedCode(in: "parentInviteCodes", length: 8)
        let teamRef = db.collection("teams").document(teamID)
        let batch = db.batch()
        batch.setData([
            "athleteID": athleteID,
            "createdBy": uid,
            "createdAt": FieldValue.serverTimestamp(),
            "expiresAt": Timestamp(date: .now.addingTimeInterval(7 * 86_400)),
            "usedBy": NSNull(),
        ], forDocument: teamRef.collection("parentInvites").document(code))
        batch.setData(["teamID": teamID], forDocument: db.collection("parentInviteCodes").document(code))
        try await batch.commit()
        return code
    }

    /// A parent's switch to stop coach messages to their athlete. Announcements still come.
    func setCoachMessagesOff(_ isOff: Bool) async throws {
        guard let uid, let teamID = account?.teamID, let athleteID = linkedAthleteID else { throw AccountError.notSignedIn }
        try await db.collection("teams").document(teamID).collection("contactPrefs").document(athleteID).setData([
            "noCoachMessages": isOff,
            "updatedBy": uid,
            "updatedAt": FieldValue.serverTimestamp(),
        ])
    }

    /// People this person has blocked in chat.
    var blockedIDs: Set<String> {
        Set(account?.blockedIDs ?? [])
    }

    /// Blocks or unblocks someone in chat. Saved on the account, so it follows them to any phone.
    func setBlocked(_ personID: String, _ isBlocked: Bool) async throws {
        guard let uid, account != nil, personID != uid else { return }
        try await db.collection("users").document(uid).updateData([
            "blockedIDs": isBlocked ? FieldValue.arrayUnion([personID]) : FieldValue.arrayRemove([personID]),
        ])
        var blocked = blockedIDs
        if isBlocked { blocked.insert(personID) } else { blocked.remove(personID) }
        account?.blockedIDs = blocked.sorted()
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
        if providers.contains(PhoneAuthProvider.id), !providers.contains(EmailAuthProvider.id) { return .phone }
        return .email
    }

    /// Whether deleting this account also deletes the team: true for the head coach.
    var deletesTeam: Bool {
        guard let uid, account?.role == .coach, let team else { return false }
        return team.headCoach == uid
    }

    /// Deletes the account and everything that belongs only to it, as App Review requires.
    ///
    /// Signing in again comes first (Firebase only deletes a recently signed-in user), so if
    /// that's cancelled nothing has been deleted yet. Then:
    /// - The head coach deletes the whole team: plan, Library, times, chats, members, names added to the roster, and codes.
    /// - An assistant coach removes only their place on the team.
    /// - An athlete deletes their own logged times and their place on the team. Times their
    ///   coach logged stay with the team, without a name.
    /// - The account document, the Sign in with Apple token, and the sign-in itself go last.
    ///
    /// - Parameters:
    ///   - password: Needed for email accounts.
    ///   - phoneVerificationID: Needed for phone accounts, from `sendPhoneCode(to:)`.
    ///   - phoneCode: The code texted to a phone account.
    func deleteAccount(password: String = "", phoneVerificationID: String = "", phoneCode: String = "") async throws {
        guard let user = Auth.auth().currentUser, let uid else { throw AccountError.notSignedIn }

        var appleAuthorizationCode: String?
        switch signInMethod {
        case .email:
            guard let email = user.email else { throw AccountError.notSignedIn }
            do {
                try await user.reauthenticate(with: EmailAuthProvider.credential(withEmail: email, password: password))
            } catch let error as NSError where error.domain == AuthErrorDomain
                        && [AuthErrorCode.wrongPassword.rawValue, AuthErrorCode.invalidCredential.rawValue].contains(error.code) {
                throw AccountError.wrongPasswordToDelete
            }
        case .phone:
            try await user.reauthenticate(with: PhoneAuthProvider.provider().credential(withVerificationID: phoneVerificationID, verificationCode: phoneCode))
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
        try? await db.collection("users").document(uid).collection("private").document("push").delete()
        try await db.collection("users").document(uid).delete()

        // Apple asks apps to revoke the token so the app no longer shows under the person's
        // Apple ID settings.
        if let appleAuthorizationCode {
            try? await Auth.auth().revokeToken(withAuthorizationCode: appleAuthorizationCode)
        }
        try await user.delete()
        GIDSignIn.sharedInstance.signOut()
        deletedAccountCount += 1
    }

    /// Deletes a team and everything under it. Only its creator can, per the security rules.
    private func deleteTeam(_ teamID: String) async throws {
        let teamRef = db.collection("teams").document(teamID)
        // Members last, since the rules check the coach's member document for every other delete.
        // Reports and chats kept on record stay: the server keeps them for a set time after the
        // team is gone, in case of an incident, and no one on the team can see them anymore.
        for collection in ["results", "checkIns", "workouts", "weeks", "eventGroups", "series", "templates", "importGuide", "notices", "contactPrefs"] {
            try await deleteAll(try await teamRef.collection(collection).getDocuments().documents.map(\.reference))
        }
        // Names an athlete is claiming are left out: the rules don't let anyone delete those, and
        // one refused delete would stop the rest. The server removes them.
        let roster = try await teamRef.collection("roster").getDocuments().documents
        try await deleteAll(roster.filter { $0.get("claimedBy") as? String == nil }.map(\.reference))
        let level = team?.teamLevel ?? .highSchool
        for chat in try await teamRef.collection("chats").getDocuments().documents {
            if level.protectsEveryAthlete { break }
            // On other teams, chats with athletes under 18 are kept too; the rules refuse those.
            try? await ChatStore.deleteChat(chat.reference)
        }
        for invite in try await teamRef.collection("coachInvites").getDocuments().documents {
            try await deleteIfPresent(db.collection("coachInviteCodes").document(invite.documentID))
            try await invite.reference.delete()
        }
        for invite in try await teamRef.collection("parentInvites").getDocuments().documents {
            try await deleteIfPresent(db.collection("parentInviteCodes").document(invite.documentID))
            try await invite.reference.delete()
        }
        if let code = team?.joinCode {
            try await deleteIfPresent(db.collection("joinCodes").document(code))
        }
        let members = try await teamRef.collection("members").getDocuments().documents.map(\.reference)
        try await deleteAll(members.filter { $0.documentID != uid })
        try await teamRef.delete()
        if let uid {
            try await teamRef.collection("members").document(uid).delete()
        }
    }

    /// Removes an athlete's own times, check-ins, and their place on the team.
    private func leaveTeam(_ teamID: String, uid: String) async throws {
        let teamRef = db.collection("teams").document(teamID)
        let member = try await teamRef.collection("members").document(uid).getDocument()
        // Already removed from the team: there's nothing left there they're allowed to delete.
        guard member.exists else { return }
        // Waiting for approval: they couldn't log anything, and the rules won't let them search.
        if member.get("status") as? String == "pending" {
            try await member.reference.delete()
            return
        }
        let ownTimes = try await teamRef.collection("results")
            .whereField("athleteID", isEqualTo: uid)
            .whereField("loggedByCoach", isEqualTo: false)
            .getDocuments()
        try await deleteAll(ownTimes.documents.map(\.reference))
        let ownCheckIns = try await teamRef.collection("checkIns")
            .whereField("athleteID", isEqualTo: uid)
            .getDocuments()
        try await deleteAll(ownCheckIns.documents.map(\.reference))
        try await teamRef.collection("members").document(uid).delete()
    }

    /// Deletes a code lookup if it's still there. The rules check the lookup's team, so deleting
    /// one that's already gone is refused.
    private func deleteIfPresent(_ reference: DocumentReference) async throws {
        if try await reference.getDocument().exists {
            try await reference.delete()
        }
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
    /// A random code that isn't in use yet in `collection`, without look-alike characters.
    static func unusedCode(in collection: String, length: Int = 6) async throws -> String {
        let characters = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
        for _ in 0..<5 {
            let code = String((0..<length).map { _ in characters.randomElement()! })
            let existing = try await Firestore.firestore().collection(collection).document(code).getDocument()
            if !existing.exists {
                return code
            }
        }
        throw AccountError.noTeamForCode
    }
}
