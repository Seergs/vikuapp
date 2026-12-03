import Foundation
import SwiftUI
import VikuDesignSystem
import VikunjaCore
import VikuUI

/// The Comments section: the task's comment thread (oldest first, matching
/// Vikunja's order) plus the composer to post a new one. A failure loading
/// comments only replaces the "no comments yet" placeholder — the composer
/// stays available either way, matching the design mockup.
struct CommentsSection: View {
    @Bindable var viewModel: TaskDetailViewModel
    let onEdit: (TaskComment) -> Void
    let onDelete: (TaskComment) -> Void
    var isComposerFocused: FocusState<Bool>.Binding
    @State private var draft = ""
    @State private var isSubmitting = false
    @State private var isRetrying = false

    @Environment(\.vikuPalette) private var palette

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
                        .font(VikuFont.caption)
                        .foregroundStyle(palette.textTertiary)
                    if !isRetrying, viewModel.canRetryCommentsDownload {
                        Button {
                            isRetrying = true
                            Task {
                                await viewModel.retryCommentsDownload()
                                isRetrying = false
                            }
                        } label: {
                            Text("Retry", bundle: .module)
                        }
                        .font(VikuFont.subheadline)
                    }
                }

                if comments.isEmpty, notice == nil {
                    Text("No comments yet.", bundle: .module)
                        .font(VikuFont.subheadline)
                        .foregroundStyle(palette.textTertiary)
                }

                ForEach(comments) { comment in
                    CommentRow(
                        comment: comment,
                        onEdit: { onEdit(comment) },
                        onDelete: { onDelete(comment) },
                    )
                }

                CommentComposer(
                    draft: $draft,
                    isFocused: isComposerFocused,
                    isSubmitting: isSubmitting,
                    onSubmit: submitComment,
                )
            }
        }
        .padding(.bottom, VikuSpacing.md)
    }

    private var visibleNotice: String? {
        if isRetrying {
            return String(localized: "Retrying…", bundle: .module)
        }
        return viewModel.isLoadingComments ? nil : viewModel.commentsNotice
    }

    private func submitComment() {
        let submittedDraft = draft
        guard !isSubmitting, !submittedDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        isSubmitting = true
        Task {
            defer { isSubmitting = false }
            if await viewModel.addComment(submittedDraft), draft == submittedDraft {
                draft = ""
            }
        }
    }
}

private struct CommentRow: View {
    let comment: TaskComment
    let onEdit: () -> Void
    let onDelete: () -> Void

    @Environment(\.vikuPalette) private var palette

    private var displayName: String {
        let name = comment.author.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let name, !name.isEmpty {
            return name
        }
        return comment.author.username
    }

    private var initials: String {
        let letters = displayName.split(separator: " ").prefix(2).compactMap(\.first)
        return String(letters).uppercased()
    }

    var body: some View {
        HStack(alignment: .top, spacing: VikuSpacing.sm) {
            Circle()
                .fill(palette.fieldBackground)
                .frame(width: 30, height: 30)
                .overlay {
                    Text(verbatim: initials)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.textSecondary)
                }

            VStack(alignment: .leading, spacing: VikuSpacing.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: VikuSpacing.xs) {
                    Text(verbatim: displayName)
                        .font(.system(size: 13.5, weight: .bold))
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
                RichTextView(html: comment.comment, baseFont: VikuFont.subheadline)
                    .foregroundStyle(palette.textSecondary)
            }
            .padding(.horizontal, VikuSpacing.sm + VikuSpacing.xxs)
            .padding(.vertical, VikuSpacing.xs + VikuSpacing.xxs)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: VikuRadius.md, style: .continuous))
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button(String(localized: "Edit Comment", bundle: .module), systemImage: "pencil", action: onEdit)
            // `role: .destructive` alone renders blue here, not red: the tab
            // bar's brand tint leaks into the context menu, so an explicit
            // `.tint` is what forces the red, mirroring `ProjectTaskRow`'s
            // context menu in `Features/Projects`.
            Button(
                String(localized: "Delete Comment", bundle: .module),
                systemImage: "trash",
                role: .destructive,
                action: onDelete,
            )
            .tint(palette.semanticDanger)
        }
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
                .onSubmit(onSubmit)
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
