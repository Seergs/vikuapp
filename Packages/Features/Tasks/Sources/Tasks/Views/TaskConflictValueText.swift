import SwiftUI
import VikuDesignSystem
import VikunjaCore

/// One version of a conflicting field's value. Text fields highlight what
/// that side changed from the original: added words in green, removed words
/// in red and struck through. A long description shows only the text around
/// its changes.
struct TaskConflictValueText: View {
    let field: TaskConflictField
    let values: TaskConflictValues
    let base: TaskConflictValues

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        if let diff = TaskConflictFieldDisplay.textDiff(field, in: values, base: base), diff.hasChanges {
            Text(highlighted(diff))
                .accessibilityLabel(Text(verbatim: TaskConflictFieldDisplay.value(field, in: values)))
                .accessibilityValue(Text(verbatim: Self.changeSummary(diff)))
        } else {
            Text(verbatim: TaskConflictFieldDisplay.value(field, in: values))
        }
    }

    private func highlighted(_ diff: TaskConflictTextDiff) -> AttributedString {
        var result = AttributedString()
        for segment in diff.segments {
            var part = AttributedString(segment.text)
            switch segment.kind {
            case .same:
                break
            case .added:
                part.foregroundColor = palette.semanticSuccessText
                part.backgroundColor = palette.semanticSuccess.opacity(0.2)
            case .removed:
                part.foregroundColor = palette.semanticDangerText
                part.backgroundColor = palette.semanticDanger.opacity(0.2)
                part.strikethroughStyle = .single
            case .omitted:
                part.foregroundColor = palette.textTertiary
            }
            result += part
        }
        return result
    }

    /// The highlight is visual only; VoiceOver hears the changed words.
    private static func changeSummary(_ diff: TaskConflictTextDiff) -> String {
        var parts: [String] = []
        let added = diff.words(.added)
        if !added.isEmpty {
            parts.append(String(localized: "Added: \(added)", bundle: .module))
        }
        let removed = diff.words(.removed)
        if !removed.isEmpty {
            parts.append(String(localized: "Removed: \(removed)", bundle: .module))
        }
        return parts.joined(separator: ". ")
    }
}
