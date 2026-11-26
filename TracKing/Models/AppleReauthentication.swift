import AuthenticationServices
import CryptoKit
import UIKit

/// Asks Apple to confirm the person once more, for deleting their account. Firebase needs the
/// fresh ID token to allow the delete, and the authorization code lets Firebase revoke the app's
/// Sign in with Apple token, which App Store review requires.
@MainActor
final class AppleReauthentication: NSObject {
    struct Result {
        let idToken: String
        let authorizationCode: String
        /// The unhashed nonce Firebase checks the ID token against.
        let nonce: String
    }

    /// Keeps the request alive while Apple's sheet is up.
    private static var current: AppleReauthentication?

    private var continuation: CheckedContinuation<Result, any Error>?
    private var nonce = ""

    static func run() async throws -> Result {
        let request = AppleReauthentication()
        current = request
        defer { current = nil }
        return try await request.perform()
    }

    private func perform() async throws -> Result {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        nonce = bytes.map { String(format: "%02x", $0) }.joined()

        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = []
        request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()

        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            controller.performRequests()
        }
    }

    private func finish(_ result: Swift.Result<Result, any Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }
}

extension AppleReauthentication: @preconcurrency ASAuthorizationControllerDelegate {
    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let idToken = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) }),
              let code = credential.authorizationCode.flatMap({ String(data: $0, encoding: .utf8) })
        else {
            finish(.failure(AccountError.appleSignInFailed))
            return
        }
        finish(.success(Result(idToken: idToken, authorizationCode: code, nonce: nonce)))
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: any Error) {
        finish(.failure(error))
    }
}

extension AppleReauthentication: @preconcurrency ASAuthorizationControllerPresentationContextProviding {
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        AuthModel.topViewController()?.view.window ?? ASPresentationAnchor()
    }
}
