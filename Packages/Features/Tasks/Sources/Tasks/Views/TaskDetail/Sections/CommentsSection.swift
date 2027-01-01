import Foundation
import SwiftUI
import VikuDesignSystem
import VikunjaCore
import VikuUI
#if canImport(UIKit)
import UIKit
#endif

/// The Comments section: the task's comment thread (oldest first, matching
/// Vikunja's order) plus the composer to post a new one. A failure loading
/// comments only replaces the "no comments yet" placeholder — the composer
/// stays available either way, matching the design mockup.
struct CommentsSection: View {
    static let composerID = "comment-composer"
    static let editorID = "comment-editor"

    @Bindable var viewModel: TaskDetailViewModel
    /// The comment being edited in place, if any.
    @Binding var editSession: CommentEditSession?
    /// Lets the screen follow the field as its text grows.
    @Binding var editorHeight: CGFloat
    let onDelete: (TaskComment) -> Void
    let onReviewConflict: (TaskCommentConflictReference) -> Void
    var isComposerFocused: FocusState<Bool>.Binding
    /// Counts the comments posted from this screen, so the screen can tell them
    /// apart from comments that arrive through a sync.
    @Binding var postedCommentCount: Int
    @State private var draft = ""
    @State private var isSubmitting = false
    @FocusState private var isEditorFocused: Bool
    /// Keeps the last edited row above its neighbors while the scrim fades out.
    @State private var raisedCommentID: EntityID?

    @Environment(\.vikuPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let comments = viewModel.comments
        let notice = visibleNotice

        SectionBlock(
            title: String(localized: "Comments", bundle: .module),
            count: comments.isEmpty ? nil : "\(comments.count)",
        ) {
            VStack(alignment: .leading, spacing: VikuSpacing.md - VikuSpacing.xxs) {
                if let notice {
                    Text(verbatim: notice)
                        .font(VikuFont.caption2)
                        .foregroundStyle(palette.textTertiary)
                }

                if comments.isEmpty, notice == nil {
                    Text("No comments yet.", bundle: .module)
                        .font(VikuFont.subheadline)
                        .foregroundStyle(palette.textTertiary)
                }

                ForEach(viewModel.commentItems(editing: editSession?.comment)) { item in
                    row(for: item)
                }

                CommentComposer(
                    draft: $draft,
                    isFocused: isComposerFocused,
                    isSubmitting: isSubmitting,
                    onSubmit: submitComment,
                )
                // Inside the scroll target, so revealing it leaves a gap above the keyboard.
                .padding(.bottom, VikuSpacing.md)
                .id(Self.composerID)
            }
        }
        .animation(reduceMotion ? nil : .default, value: viewModel.commentConflicts)
        // Matches the scroll that keeps the composer in view, so both move together.
        .animation(reduceMotion ? nil : .default, value: postedCommentCount)
    }

    private func row(for item: CommentListItem) -> some View {
        let session = editSession.flatMap { $0.comment.id == item.id ? $0 : nil }
        return Group {
            if let session {
                CommentEditorRow(
                    session: session,
                    isOwn: viewModel.isOwnComment(session.comment),
                    isFocused: $isEditorFocused,
                    onSave: { save(session) },
                    onCancel: { finishEditing(session) },
                )
                // Taller than the row, so revealing it clears the focus border.
                .background {
                    Color.clear
                        .id(Self.editorID)
                        .padding(.vertical, -VikuSpacing.md)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { editorHeight = $0 }
                .onDisappear { editorHeight = 0 }
            } else {
                let conflict = viewModel.commentConflicts[item.comment.id]
                CommentRow(
                    comment: item.comment,
                    isOwn: viewModel.isOwnComment(item.comment),
                    conflict: conflict?.conflict,
                    taskLinks: viewModel.taskLinks,
                    onReviewConflict: { conflict.map(onReviewConflict) },
                    onCopy: copy,
                    onEdit: { beginEditing(item.comment) },
                    onDelete: { onDelete(item.comment) },
                )
            }
        }
        .transition(.opacity)
        .background {
            if let session {
                CommentEditingScrim {
                    // A stray tap must not throw away what was typed.
                    if !session.hasChanges {
                        finishEditing(session)
                    }
                }
                .transition(.opacity)
            }
        }
        .zIndex(session != nil || item.id == raisedCommentID ? 1 : 0)
    }

    private func beginEditing(_ comment: TaskComment) {
        raisedCommentID = comment.id
        withAnimation(reduceMotion ? nil : .default) {
            editSession = CommentEditSession(comment: comment)
        }
    }

    private func save(_ session: CommentEditSession) {
        Task {
            if await session.save(using: { await viewModel.editComment($0, newText: $1) }) {
                finishEditing(session)
            }
        }
    }

    private func finishEditing(_ session: CommentEditSession) {
        guard !session.isSaving, editSession?.id == session.id else { return }
        // A field that is fading out would hold the keyboard until it is gone,
        // and hiding it only then moves the content a second time.
        isEditorFocused = false
        withAnimation(reduceMotion ? nil : .default) {
            editSession = nil
        }
    }

    private var visibleNotice: String? {
        viewModel.isLoadingComments ? nil : viewModel.commentsNotice
    }

    private func copy(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #endif
        viewModel.confirmCommentCopied()
    }

    private func submitComment() {
        let submittedDraft = draft
        guard !isSubmitting, !submittedDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        isSubmitting = true
        Task {
            defer { isSubmitting = false }
            guard await viewModel.addComment(submittedDraft) else { return }
            postedCommentCount += 1
            if draft == submittedDraft {
                draft = ""
            }
        }
    }
}

private struct CommentRow: View {
    let comment: TaskComment
    let isOwn: Bool
    let conflict: TaskCommentConflict?
    let taskLinks: [String: RichTextTaskLink]
    let onReviewConflict: () -> Void
    let onCopy: (String) -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @Environment(\.vikuPalette) private var palette

    private var initials: String {
        let words = comment.author.commentDisplayName.split(separator: " ")
        // Matches the signed-in user's avatar in Settings.
        if isOwn, words.count == 1 {
            return String(words[0].prefix(2)).uppercased()
        }
        let letters = words.prefix(2).compactMap(\.first)
        return String(letters).uppercased()
    }

    var body: some View {
        let blocks = RichText.parse(comment.comment)

        HStack(alignment: .top, spacing: VikuSpacing.sm) {
            Circle()
                .fill(isOwn ? palette.brand : palette.fieldBackground)
                .frame(width: 30, height: 30)
                .overlay {
                    Text(verbatim: initials)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(isOwn ? palette.brandForeground : palette.textSecondary)
                }

            VStack(alignment: .leading, spacing: VikuSpacing.xxs) {
                CommentHeader(comment: comment, isOwn: isOwn)
                RichTextView(blocks: blocks, baseFont: VikuFont.subheadline, taskLinks: taskLinks)
                    .foregroundStyle(palette.textSecondary)
                if let conflict {
                    CommentConflictNotice(conflict: conflict, onReview: onReviewConflict)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, VikuSpacing.sm + VikuSpacing.xxs)
            .padding(.vertical, VikuSpacing.xs + VikuSpacing.xxs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: VikuRadius.md, style: .continuous))
        }
        .contentShape(Rectangle())
        .contextMenu {
            let text = RichText.plainText(from: blocks)
            // An image-only comment has no text to copy.
            if !text.isEmpty {
                Button(String(localized: "Copy", bundle: .module), systemImage: "doc.on.doc") {
                    onCopy(text)
                }
            }
            if isOwn {
                ownCommentActions
            }
        }
    }

    /// Only the author may edit or delete a comment, whatever their access to
    /// the project.
    @ViewBuilder
    private var ownCommentActions: some View {
        if conflict == nil {
            Button(String(localized: "Edit", bundle: .module), systemImage: "pencil", action: onEdit)
                .accessibilityIdentifier("taskDetail.editComment")
        } else {
            // Editing now would replace the saved text unseen.
            Button(
                String(localized: "Review", bundle: .module),
                systemImage: "arrow.triangle.branch",
                action: onReviewConflict,
            )
        }
        // `role: .destructive` alone renders blue here, not red: the tab
        // bar's brand tint leaks into the context menu, so an explicit
        // `.tint` is what forces the red, mirroring `ProjectTaskRow`'s
        // context menu in `Features/Projects`.
        Button(
            String(localized: "Delete", bundle: .module),
            systemImage: "trash",
            role: .destructive,
            action: onDelete,
        )
        .tint(palette.semanticDanger)
    }
}

/// Who wrote a comment and when, shared by the bubble and its editor.
struct CommentHeader: View {
    static let nameFont = Font.system(size: 13.5, weight: .bold)

    let comment: TaskComment
    let isOwn: Bool

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: VikuSpacing.xs) {
            Text(verbatim: isOwn ? String(localized: "You", bundle: .module) : comment.author.commentDisplayName)
                .font(Self.nameFont)
                .foregroundStyle(Color.primary)
            Text(verbatim: RelativeTimeFormatter.string(for: comment.created))
                .font(VikuFont.caption)
                .foregroundStyle(palette.textTertiary)
            if comment.isEdited {
                Text("Edited", bundle: .module)
                    .font(VikuFont.caption)
                    .foregroundStyle(palette.textTertiary)
            }
        }
    }
}

private extension User {
    var commentDisplayName: String {
        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let name, !name.isEmpty {
            return name
        }
        return username
    }
}

/// Says that a comment's local edit wasn't sent and where that text is.
private struct CommentConflictNotice: View {
    let conflict: TaskCommentConflict
    let onReview: () -> Void

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if conflict.server == .deleted {
                    Text("Deleted on the server. Your text is saved.", bundle: .module)
                } else {
                    Text("Also changed on the server. Your text is saved.", bundle: .module)
                }
            }
            .font(VikuFont.footnote)
            .foregroundStyle(VikuColor.ConflictBanner.icon)
            .fixedSize(horizontal: false, vertical: true)
            Button(action: onReview) {
                Text("Review", bundle: .module)
                    .font(VikuFont.footnote.weight(.semibold))
                    .foregroundStyle(palette.brand)
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("taskDetail.reviewCommentConflict")
        }
        .padding(.top, VikuSpacing.xs)
    }
}

private struct CommentComposer: View {
    @Binding var draft: String
    var isFocused: FocusState<Bool>.Binding
    let isSubmitting: Bool
    let onSubmit: () -> Void

    @Environment(\.vikuPalette) private var palette

    private var canSubmit: Bool {
        !isSubmitting && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(spacing: VikuSpacing.xs) {
            TextField(String(localized: "Write a comment...", bundle: .module), text: $draft)
                .font(VikuFont.subheadline)
                .accessibilityIdentifier("taskDetail.commentDraft")
                .foregroundStyle(Color.primary)
                .submitLabel(.send)
                .onSubmit {
                    // Return ends editing by default. Keep the keyboard up so
                    // several comments can be written in a row.
                    if canSubmit {
                        isFocused.wrappedValue = true
                    }
                    onSubmit()
                }
                .focused(isFocused)
                .padding(.leading, VikuSpacing.sm)
                .padding(.vertical, VikuSpacing.sm + VikuSpacing.xxs)

            Button(action: onSubmit) {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(canSubmit ? .white : palette.textTertiary)
                    .frame(width: 34, height: 34)
                    .background(
                        canSubmit ? palette.brand : palette.fieldBackground,
                        in: RoundedRectangle(cornerRadius: VikuRadius.sm, style: .continuous),
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Send Comment", bundle: .module))
            .disabled(!canSubmit)
        }
        .padding(.trailing, VikuSpacing.xxs)
        .padding(.vertical, VikuSpacing.xxs)
        .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: VikuRadius.md, style: .continuous))
    }
}
