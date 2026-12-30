import SwiftUI
import VikuDesignSystem
import VikunjaCore
import VikuUI

/// A comment's row while it is being edited: the bubble becomes the field and
/// the avatar makes room for Cancel, so the text stays where it was. Vikunja
/// stores the body as HTML; the field edits its plain-text form.
struct CommentEditorRow: View {
    @Bindable var session: CommentEditSession
    let isOwn: Bool
    let onSave: () -> Void
    let onCancel: () -> Void

    @Environment(\.vikuPalette) private var palette
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: VikuSpacing.sm) {
            cancelButton

            VStack(alignment: .leading, spacing: VikuSpacing.xxs) {
                CommentHeader(comment: session.comment, isOwn: isOwn)
                HStack(alignment: .bottom, spacing: VikuSpacing.sm) {
                    TextField(
                        String(localized: "Comment", bundle: .module), text: $session.draft, axis: .vertical,
                    )
                    .textFieldStyle(.plain)
                    .font(VikuFont.subheadline)
                    .foregroundStyle(Color.primary)
                    .tint(palette.brand)
                    .focused($isFocused)
                    .accessibilityIdentifier("taskDetail.commentEditor")
                    saveButton
                        // As tall as a line of text, so a one-line comment doesn't grow.
                        .padding(.vertical, 1 - VikuSpacing.xs)
                }
                if let failure = session.failure {
                    Text(verbatim: failure)
                        .font(VikuFont.footnote)
                        .foregroundStyle(palette.semanticDangerText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, VikuSpacing.sm + VikuSpacing.xxs)
            .padding(.vertical, VikuSpacing.xs + VikuSpacing.xxs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { isFocused = true }
            .vikuInputChrome(isFocused: isFocused, hasError: session.failure != nil)
            // The field color is translucent in some themes and would let the
            // dimmed screen show through.
            .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: VikuRadius.md))
        }
        .task { isFocused = true }
        .onChange(of: session.failure) { _, failure in
            if let failure {
                AccessibilityNotification.Announcement(failure).post()
            }
        }
        .accessibilityAction(.escape, onCancel)
    }

    private var cancelButton: some View {
        Button(action: onCancel) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(palette.textSecondary)
                .frame(width: 30, height: 30)
                .background(palette.cardBackground, in: Circle())
                .commentEditorTapArea(outset: 7)
        }
        .buttonStyle(.plain)
        .disabled(session.isSaving)
        .accessibilityLabel(Text("Cancel", bundle: .module))
        .accessibilityIdentifier("taskDetail.cancelCommentEdit")
    }

    private var saveButton: some View {
        Button(action: onSave) {
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(session.canSave ? palette.brandForeground : palette.textTertiary)
                .frame(width: 26, height: 26)
                .background(session.canSave ? palette.brand : palette.fieldBackground, in: Circle())
                .commentEditorTapArea(outset: 9)
        }
        .buttonStyle(.plain)
        .disabled(!session.canSave)
        .accessibilityLabel(Text("Save", bundle: .module))
        .accessibilityIdentifier("taskDetail.saveCommentEdit")
    }
}

/// Darkens everything around the comment being edited. Drawn behind that row
/// and far past its edges, it covers the scroll view without affecting layout.
struct CommentEditingScrim: View {
    let onTap: () -> Void

    var body: some View {
        VikuColor.focusScrim
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            .padding(-10000)
            .accessibilityHidden(true)
    }
}

private extension View {
    /// Extends a small button to a 44-point target without moving anything.
    func commentEditorTapArea(outset: CGFloat) -> some View {
        contentShape(Rectangle().inset(by: -outset))
    }
}
