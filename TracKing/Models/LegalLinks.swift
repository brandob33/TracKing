import Foundation

/// Terms, privacy, and support links shown at sign-up and in Profile. The pages live in
/// `legal/` in this repo and are hosted on brandontburns.com.
enum LegalLinks {
    static let termsOfUse = URL(string: "https://brandontburns.com/tracking/terms/")!
    static let privacyPolicy = URL(string: "https://brandontburns.com/tracking/privacy/")!
    static let support = URL(string: "https://brandontburns.com/tracking/support/")!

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
