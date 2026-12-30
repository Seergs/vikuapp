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
    var isFocused: FocusState<Bool>.Binding
    let onSave: () -> Void
    let onCancel: () -> Void

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        HStack(alignment: .top, spacing: VikuSpacing.sm) {
            cancelButton

            HStack(alignment: .bottom, spacing: VikuSpacing.sm) {
                VStack(alignment: .leading, spacing: VikuSpacing.xxs) {
                    CommentHeader(comment: session.comment, isOwn: isOwn)
                    TextField(
                        String(localized: "Comment", bundle: .module), text: $session.draft, axis: .vertical,
                    )
                    .textFieldStyle(.plain)
                    .font(VikuFont.subheadline)
                    .foregroundStyle(Color.primary)
                    .tint(palette.brand)
                    .focused(isFocused)
                    .accessibilityIdentifier("taskDetail.commentEditor")
                    if let failure = session.failure {
                        Text(verbatim: failure)
                            .font(VikuFont.footnote)
                            .foregroundStyle(palette.semanticDangerText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                singleLineSpace
                    .overlay { saveButton }
            }
            .padding(.horizontal, VikuSpacing.sm + VikuSpacing.xxs)
            .padding(.vertical, VikuSpacing.xs + VikuSpacing.xxs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { isFocused.wrappedValue = true }
            .vikuInputChrome(isFocused: isFocused.wrappedValue, hasError: session.failure != nil)
            // The field color is translucent in some themes and would let the
            // dimmed screen show through.
            .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: VikuRadius.md))
        }
        .task { isFocused.wrappedValue = true }
        .onChange(of: session.failure) { _, failure in
            if let failure {
                AccessibilityNotification.Announcement(failure).post()
            }
        }
        .accessibilityAction(.escape, onCancel)
    }

    /// As tall as the content of a one-line comment at any text size. Centered
    /// in it, Save sits in the middle of a short bubble and keeps that same
    /// distance from the bottom of a longer one.
    private var singleLineSpace: some View {
        VStack(spacing: VikuSpacing.xxs) {
            Text(verbatim: " ")
                .font(CommentHeader.nameFont)
            Text(verbatim: " ")
                .font(VikuFont.subheadline)
        }
        .frame(width: 26)
        .hidden()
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
