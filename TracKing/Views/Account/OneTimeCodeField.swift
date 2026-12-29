import SwiftUI
import UIKit

/// A box for a texted code. Tapping the code the keyboard suggests from Messages fills it in.
///
/// This uses UIKit's text field because that suggestion doesn't always send the "text changed"
/// event a SwiftUI `TextField` waits for, and the code then disappears. This one reads the box
/// itself after every edit, however the text got there. It opens the keyboard when it appears.
struct OneTimeCodeField: UIViewRepresentable {
    static let codeLength = 6

    @Binding var code: String

    func makeCoordinator() -> Coordinator { Coordinator(code: $code) }

    func makeUIView(context: Context) -> CodeTextField {
        let field = CodeTextField()
        field.placeholder = "Code"
        field.textContentType = .oneTimeCode
        field.keyboardType = .numberPad
        let size = UIFont.preferredFont(forTextStyle: .title2).pointSize
        field.font = UIFontMetrics(forTextStyle: .title2).scaledFont(for: .monospacedDigitSystemFont(ofSize: min(size, 22), weight: .semibold))
        field.adjustsFontForContentSizeCategory = true
        field.accessibilityLabel = "Code"
        field.setContentHuggingPriority(.required, for: .vertical)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.textChanged), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: CodeTextField, context: Context) {
        context.coordinator.code = $code
        // Only when the app changed the code (such as clearing it for a new text). A redraw in
        // the middle of filling one in mustn't put the old text back.
        if code != context.coordinator.lastCode {
            context.coordinator.lastCode = code
            field.text = code
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var code: Binding<String>
        /// The code as this box and the app last agreed on it.
        var lastCode: String

        init(code: Binding<String>) {
            self.code = code
            lastCode = code.wrappedValue
        }

        func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
            // Always let the edit through (refusing one can cancel the whole suggestion), then
            // read the result once it's in.
            Task { [weak self, weak textField] in
                if let textField { self?.textChanged(textField) }
            }
            return true
        }

        @objc func textChanged(_ field: UITextField) {
            let text = field.text ?? ""
            let digits = String(text.filter { $0.isASCII && $0.isNumber }.prefix(OneTimeCodeField.codeLength))
            if digits != text { field.text = digits }
            guard digits != lastCode else { return }
            lastCode = digits
            code.wrappedValue = digits
        }
    }

    final class CodeTextField: UITextField {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            Task { [weak self] in _ = self?.becomeFirstResponder() }
        }
    }
}
