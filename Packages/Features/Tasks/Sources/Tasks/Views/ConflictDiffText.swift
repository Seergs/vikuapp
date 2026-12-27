import SwiftUI
import VikuDesignSystem

/// A version of a text, highlighting what it changed from the original:
/// added words in green, removed words in red and struck through.
struct ConflictDiffText: View {
    let text: String
    let diff: TaskConflictTextDiff?

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        if let diff, diff.hasChanges {
            Text(highlighted(diff))
                .accessibilityLabel(Text(verbatim: text))
                .accessibilityValue(Text(verbatim: Self.changeSummary(diff)))
        } else {
            Text(verbatim: text)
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
