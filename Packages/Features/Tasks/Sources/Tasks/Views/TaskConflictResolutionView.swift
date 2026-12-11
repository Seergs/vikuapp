import SwiftUI
import VikuDesignSystem
import VikunjaCore
import VikuUI

/// Lets a person choose, per conflicting field, between their queued change
/// and the server's value. Fields that merged on their own are listed for
/// context. Presented as a sheet above Pending Sync.
public struct TaskConflictResolutionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.vikuPalette) private var palette
    @State private var viewModel: TaskConflictResolutionViewModel
    @State private var checking = LoadingPresentation()
    @State private var saving = LoadingPresentation()
    @State private var loadAttempt = 0

    /// `makeViewModel` runs once, when the sheet's storage is created.
    public init(makeViewModel: @escaping () -> TaskConflictResolutionViewModel) {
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

    private func form(_ conflict: TaskConflict) -> some View {
        List {
            Section {
                Text("This task changed here and on the server. Choose which version to keep.", bundle: .module)
                    .font(VikuFont.subheadline)
                    .foregroundStyle(palette.textSecondary)
                serverStatus
            }
            .listRowBackground(palette.cardBackground)
            ForEach(conflict.conflictingFields, id: \.self) { field in
                Section {
                    option(.local, field: field, conflict: conflict)
                    option(.server, field: field, conflict: conflict)
                } header: {
                    Text(verbatim: TaskConflictFieldDisplay.name(field))
                }
                .listRowBackground(palette.cardBackground)
            }
            if conflict.conflictingFields.count > 1 {
                Section {
                    Button(String(localized: "Keep All My Changes", bundle: .module)) { viewModel.chooseAll(.local) }
                    Button(String(localized: "Use All Server Values", bundle: .module)) { viewModel.chooseAll(.server) }
                }
                .disabled(viewModel.isSaving)
                .listRowBackground(palette.cardBackground)
            }
            mergedSection(conflict)
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #endif
        .scrollContentBackground(.hidden)
        .background(palette.pageBackground)
    }

    @ViewBuilder
    private var serverStatus: some View {
        switch viewModel.serverCheck {
        case .checking:
            if checking.isVisible {
                HStack(spacing: VikuSpacing.sm) {
                    ProgressView()
                    Text("Checking the server…", bundle: .module)
                        .font(VikuFont.footnote)
                        .foregroundStyle(palette.textSecondary)
                }
            }
        case .current:
            EmptyView()
        case .offline:
            note("wifi.slash", Text("You're offline. Showing the last known server version.", bundle: .module))
        case .failed:
            note(
                "exclamationmark.icloud",
                Text("Couldn't check the server. Showing the last known server version.", bundle: .module),
            )
        }
    }

    private func note(_ systemImage: String, _ text: Text) -> some View {
        Label { text } icon: { Image(systemName: systemImage) }
            .font(VikuFont.footnote)
            .foregroundStyle(palette.textSecondary)
    }

    private func option(_ side: TaskConflictSide, field: TaskConflictField, conflict: TaskConflict) -> some View {
        let isSelected = viewModel.choices[field] == side
        let values = side == .local ? conflict.local : conflict.server
        return Button {
            viewModel.choose(side, for: field)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: VikuSpacing.sm) {
                VStack(alignment: .leading, spacing: VikuSpacing.xxs) {
                    Text(side == .local ? "Your change" : "On the server", bundle: .module)
                        .font(VikuFont.caption)
                        .foregroundStyle(palette.textSecondary)
                    Text(verbatim: TaskConflictFieldDisplay.value(field, in: values))
                        .font(VikuFont.body)
                        .foregroundStyle(palette.textPrimary)
                        .lineLimit(field == .description ? 4 : nil)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? palette.brand : palette.textTertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isSaving)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("taskConflict.\(field.rawValue).\(side == .local ? "local" : "server")")
    }

    @ViewBuilder
    private func mergedSection(_ conflict: TaskConflict) -> some View {
        let merged = TaskConflictField.allCases.filter { field in
            [.local, .applied, .server].contains(conflict.change(for: field))
        }
        if !merged.isEmpty {
            Section {
                ForEach(merged, id: \.self) { field in
                    let change = conflict.change(for: field)
                    let values = change == .server ? conflict.server : conflict.local
                    VStack(alignment: .leading, spacing: VikuSpacing.xxs) {
                        Text(verbatim: TaskConflictFieldDisplay.name(field))
                            .font(VikuFont.caption)
                            .foregroundStyle(palette.textSecondary)
                        Text(verbatim: TaskConflictFieldDisplay.value(field, in: values))
                            .font(VikuFont.body)
                            .foregroundStyle(palette.textPrimary)
                            .lineLimit(field == .description ? 4 : nil)
                        Text(Self.mergedSource(change), bundle: .module)
                            .font(VikuFont.caption2)
                            .foregroundStyle(palette.textTertiary)
                    }
                }
            } header: {
                Text("No Conflict", bundle: .module)
            } footer: {
                Text("These changes don't collide and are kept as shown.", bundle: .module)
            }
            .listRowBackground(palette.cardBackground)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(String(localized: "Cancel", bundle: .module)) { dismiss() }
                .disabled(viewModel.isSaving)
        }
        ToolbarItem(placement: .confirmationAction) {
            if saving.isVisible {
                ProgressView()
            } else {
                Button(String(localized: "Save", bundle: .module)) {
                    Task { await viewModel.save() }
                }
                .fontWeight(.bold)
                .disabled(!viewModel.canSave)
                .accessibilityIdentifier("taskConflict.save")
            }
        }
    }

    private static func mergedSource(_ change: TaskConflictFieldChange) -> LocalizedStringKey {
        switch change {
        case .applied: "Your change, already saved"
        case .server: "Server change, kept"
        case .local, .unchanged, .conflict: "Your change, kept"
        }
    }

    /// Waits for a visible spinner's minimum time before closing.
    private func dismissIfFinished() {
        guard viewModel.phase == .finished, !saving.isVisible else { return }
        dismiss()
    }
}
