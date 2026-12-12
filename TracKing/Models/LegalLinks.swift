import Foundation

/// Terms, privacy, and support links shown at sign-up and in Profile. The pages live in the
/// TracKing-site repo and are hosted at trackingreps.com.
enum LegalLinks {
    static let termsOfUse = URL(string: "https://trackingreps.com/terms/")!
    static let privacyPolicy = URL(string: "https://trackingreps.com/privacy/")!
    static let support = URL(string: "https://trackingreps.com/support/")!
    /// Asking us to remove an intimate image shared without consent (TAKE IT DOWN Act).
    static let removalRequest = URL(string: "https://trackingreps.com/report/")!
    /// Apple's standard license agreement, which covers subscriptions alongside our Terms.
    static let appleEULA = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

    /// Where support questions and reports of abuse go (also on the support page).
    static let supportEmail = "brandonburnsdev@gmail.com"

    /// A new email to support, with a subject filled in.
    static func supportMail(subject: String = "TracKing support") -> URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = supportEmail
        components.queryItems = [URLQueryItem(name: "subject", value: subject)]
        return components.url
    }
}
