import SwiftUI
import VikuDesignSystem
import VikunjaCore
import VikuUI
#if canImport(UIKit)
import UIKit
#endif

/// Lets a person choose between their unsent comment edit and the server's
/// text, or copy their text when the comment was deleted on the server.
public struct CommentConflictResolutionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.vikuPalette) private var palette
    @State private var viewModel: CommentConflictResolutionViewModel
    @State private var checking = LoadingPresentation()
    @State private var saving = LoadingPresentation()
    @State private var loadAttempt = 0
    @State private var confirmsDiscard = false

    /// `makeViewModel` runs once, when the sheet's storage is created.
    public init(makeViewModel: @escaping () -> CommentConflictResolutionViewModel) {
        _viewModel = State(initialValue: makeViewModel())
    }

    public var body: some View {
        NavigationStack {
            content
                .navigationTitle(Text("Resolve Conflict", bundle: .module))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar { toolbar }
        }
        .tint(palette.brand)
        .interactiveDismissDisabled(viewModel.isSaving)
        .task(id: loadAttempt) { await viewModel.load() }
        .onChange(of: viewModel.serverCheck == .checking, initial: true) { _, isChecking in
            checking.setLoading(isChecking)
        }
        .onChange(of: viewModel.isSaving) { _, isSaving in
            saving.setLoading(isSaving)
        }
        .task(id: checking.nextUpdate) {
            guard let next = checking.nextUpdate else { return }
            do { try await ContinuousClock().sleep(until: next) } catch { return }
            checking.advance()
        }
        .task(id: saving.nextUpdate) {
            guard let next = saving.nextUpdate else { return }
            do { try await ContinuousClock().sleep(until: next) } catch { return }
            saving.advance()
        }
        .onChange(of: viewModel.phase) { _, _ in dismissIfFinished() }
        .onChange(of: saving.isVisible) { _, _ in dismissIfFinished() }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.phase {
        case .loading, .finished:
            Color.clear
        case let .failure(message):
            VikuStatusView(
                systemImage: "exclamationmark.triangle",
                title: String(localized: "Couldn't load the conflict", bundle: .module),
                message: message,
                retry: { loadAttempt += 1 },
            )
        case let .ready(conflict):
            form(conflict)
        }
    }

    private func form(_ conflict: TaskCommentConflict) -> some View {
        List {
            switch conflict.server {
            case let .text(server):
                intro(Text(
                    "This comment changed here and on the server. Choose which version to keep.", bundle: .module,
                ))
                Section {
                    VStack(spacing: VikuSpacing.sm) {
                        option(.local, text: conflict.local, base: conflict.base)
                        option(.server, text: server, base: conflict.base)
                    }
                    // The list clips each section to its own, larger corner
                    // radius; the inset keeps the selected card's border inside it.
                    .padding(VikuSpacing.xs)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }
            case .deleted:
                intro(Text(
                    "This comment was deleted on the server. Copy your text if you want to keep it.", bundle: .module,
                ))
                savedText(RichText.plainText(from: conflict.local))
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #endif
        .scrollContentBackground(.hidden)
        .background(palette.pageBackground)
    }

    private func intro(_ text: Text) -> some View {
        Section {
            text
                .font(VikuFont.subheadline)
                .foregroundStyle(palette.textSecondary)
            ConflictServerStatus(check: viewModel.serverCheck, showsProgress: checking.isVisible)
        }
        .listRowBackground(palette.cardBackground)
    }

    private func option(_ side: TaskConflictSide, text: String, base: String?) -> some View {
        let shown = RichText.plainText(from: text)
        return ConflictOptionCard(side: side, isSelected: viewModel.choice == side) {
            viewModel.choose(side)
        } value: {
            ConflictDiffText(
                text: shown,
                diff: base.map { TaskConflictTextDiff.compare(shown, to: RichText.plainText(from: $0)) },
            )
        }
        .disabled(viewModel.isSaving)
        .accessibilityIdentifier("commentConflict.\(side == .local ? "local" : "server")")
    }

    @ViewBuilder
    private func savedText(_ text: String) -> some View {
        Section {
            Text(verbatim: text)
                .font(VikuFont.body)
                .foregroundStyle(palette.textPrimary)
                .textSelection(.enabled)
        } header: {
            Text("Your text", bundle: .module)
        }
        .listRowBackground(palette.cardBackground)
        Section {
            Button {
                copy(text)
            } label: {
                Label(String(localized: "Copy Text", bundle: .module), systemImage: "doc.on.doc")
            }
            .accessibilityIdentifier("commentConflict.copy")
            Button(role: .destructive) {
                confirmsDiscard = true
            } label: {
                Label(String(localized: "Discard Text", bundle: .module), systemImage: "trash")
                    .foregroundStyle(palette.semanticDangerText)
            }
            .accessibilityIdentifier("commentConflict.discard")
            .confirmationDialog(
                Text("Discard your text?", bundle: .module), isPresented: $confirmsDiscard, titleVisibility: .visible,
            ) {
                Button(String(localized: "Discard Text", bundle: .module), role: .destructive) {
                    Task { await viewModel.discardText() }
                }
                Button(String(localized: "Cancel", bundle: .module), role: .cancel) {}
            } message: {
                Text("Your text will be permanently removed from this device.", bundle: .module)
            }
        }
        .disabled(viewModel.isSaving)
        .listRowBackground(palette.cardBackground)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
            }
            .accessibilityLabel(Text("Cancel", bundle: .module))
            .disabled(viewModel.isSaving)
        }
        ToolbarItem(placement: .confirmationAction) {
            if saving.isVisible {
                ProgressView()
            } else if viewModel.conflict?.server != .deleted {
                Button {
                    Task { await viewModel.save() }
                } label: {
                    Image(systemName: "checkmark")
                }
                .accessibilityLabel(Text("Save", bundle: .module))
                .disabled(!viewModel.canSave)
                .accessibilityIdentifier("commentConflict.save")
            }
        }
    }

    private func copy(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #endif
        viewModel.confirmCopied()
    }

    /// Waits for a visible spinner's minimum time before closing.
    private func dismissIfFinished() {
        guard viewModel.phase == .finished, !saving.isVisible else { return }
        dismiss()
    }
}
