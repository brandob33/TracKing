import Foundation

/// Turns what someone types into the "+15551234567" form Firebase needs.
enum PhoneNumber {
    /// Ten digits are a US number. Anything else needs a + and its country code.
    static func normalized(_ text: String) -> String? {
        let digits = text.filter { $0.isASCII && $0.isNumber }
        if text.trimmingCharacters(in: .whitespaces).hasPrefix("+") {
            return (8...15).contains(digits.count) ? "+\(digits)" : nil
        }
        if digits.count == 10 { return "+1\(digits)" }
        if digits.count == 11, digits.hasPrefix("1") { return "+\(digits)" }
        return nil
    }

    /// "+15551234567" as "(555) 123-4567". Numbers outside the US stay as they are.
    static func display(_ number: String) -> String {
        guard number.hasPrefix("+1"), number.count == 12 else { return number }
        let digits = Array(number.dropFirst(2))
        return "(\(String(digits[0..<3]))) \(String(digits[3..<6]))-\(String(digits[6..<10]))"
    }
}
