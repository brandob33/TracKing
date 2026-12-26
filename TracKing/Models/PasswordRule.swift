import Foundation

/// What a new password needs. Checked when someone makes an account or changes their password,
/// never when they sign in, so accounts made under the old 6-character rule keep working.
enum PasswordRule: CaseIterable, Identifiable {
    case length, capital, number, special

    static let minimumLength = 8

    /// The characters Firebase's password policy counts as special, so the app and the server
    /// agree when that policy is on. Includes the hyphen iPhone's suggested passwords use.
    private static let specialCharacters = Set("^$*.[]{}()?\"!@#%&/\\,><':;|_~`-")

    var id: Self { self }

    var title: String {
        switch self {
        case .length: "At least \(Self.minimumLength) characters"
        case .capital: "One capital letter"
        case .number: "One number"
        case .special: "One special character, like ! or ?"
        }
    }

    func isMet(by password: String) -> Bool {
        switch self {
        case .length: password.count >= Self.minimumLength
        case .capital: password.contains { $0.isASCII && $0.isUppercase }
        case .number: password.contains { $0.isASCII && $0.isNumber }
        case .special: password.contains { Self.specialCharacters.contains($0) }
        }
    }

    static func allMet(by password: String) -> Bool {
        allCases.allSatisfy { $0.isMet(by: password) }
    }
}
