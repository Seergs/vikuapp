#if os(iOS)
import SwiftUI
import UIKit

/// A single system keyboard and AutoFill target. The visible boxes handle taps,
/// and the field keeps a caret instead of selecting text behind those boxes.
struct OnboardingCodeTextField: UIViewRepresentable {
    @Binding var code: String
    @Binding var isFocused: Bool
    @Binding var requestedDigit: Int?
    @Binding var selectedDigit: Int?
    let length: Int
    let canEdit: Bool
    let onSubmit: () -> Void

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.delegate = context.coordinator
        field.keyboardType = .numberPad
        field.textContentType = .oneTimeCode
        field.textColor = .clear
        field.tintColor = .clear
        field.accessibilityIdentifier = "onboarding.verificationCode"
        field.accessibilityLabel = String(localized: "Verification code", bundle: .module)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        coordinator.update(field)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: OnboardingCodeTextField
        private var pendingDigit: Int?

        init(parent: OnboardingCodeTextField) {
            self.parent = parent
        }

        func update(_ field: UITextField) {
            if field.text != parent.code {
                field.text = parent.code
                pendingDigit = nil
                moveCaret(in: field, to: parent.code.count)
            }

            guard field.isFirstResponder != parent.isFocused || parent.requestedDigit != nil else { return }
            Task { @MainActor [weak self, weak field] in
                guard let self, let field else { return }
                if parent.isFocused, !field.isFirstResponder {
                    field.becomeFirstResponder()
                } else if !parent.isFocused, field.isFirstResponder {
                    field.resignFirstResponder()
                }
                if let digit = parent.requestedDigit, field.isFirstResponder {
                    pendingDigit = digit < parent.code.count ? digit : nil
                    moveCaret(in: field, to: min(digit + 1, parent.code.count))
                    parent.requestedDigit = nil
                }
            }
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            if !parent.isFocused {
                parent.isFocused = true
            }
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            if parent.isFocused {
                parent.isFocused = false
            }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onSubmit()
            return false
        }

        func textField(
            _ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String,
        ) -> Bool {
            guard parent.canEdit, let oldRange = Range(range, in: parent.code) else { return false }
            let incoming = string.compactMap(\.wholeNumberValue).filter { (0 ... 9).contains($0) }
            guard string.isEmpty || !incoming.isEmpty else { return false }

            var digits = Array(parent.code)
            let start: Int
            if incoming.count >= parent.length {
                digits = Array(incoming.prefix(parent.length)).map { Character(String($0)) }
                start = 0
            } else {
                let typedDigit = string.isEmpty ? nil : pendingDigit
                start = typedDigit ?? range.location
                let end = typedDigit == nil
                    ? parent.code.distance(from: parent.code.startIndex, to: oldRange.upperBound)
                    : min(start + incoming.count, digits.count)
                digits.replaceSubrange(start ..< end, with: incoming.map { Character(String($0)) })
                digits = Array(digits.prefix(parent.length))
            }
            pendingDigit = nil
            let updatedCode = String(digits)
            guard updatedCode != parent.code else { return false }

            textField.text = updatedCode
            let next = min(start + incoming.count, updatedCode.count)
            moveCaret(in: textField, to: next)
            parent.code = updatedCode
            parent.selectedDigit = next
            return false
        }

        private func moveCaret(in field: UITextField, to offset: Int) {
            guard let position = field.position(from: field.beginningOfDocument, offset: offset) else { return }
            field.selectedTextRange = field.textRange(from: position, to: position)
        }
    }
}
#endif
