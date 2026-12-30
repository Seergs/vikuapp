import SwiftUI
import VikuDesignSystem
import VikunjaCore
import VikuUI

/// Lists saved connections and lets the user choose which one is active.
public struct ConnectionsListView: View {
    @State private var viewModel: ConnectionsListViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.vikuPalette) private var palette
    @ScaledMetric(relativeTo: .caption) private var checkSize = VikuImageSize.settingsRowIconSide / 2

    private let nameRevision: Int
    private let isPresentedAsSheet: Bool
    private let onAdd: () -> Void
    private let onEdit: (InstanceAccount) -> Void

    public init(
        makeViewModel: () -> ConnectionsListViewModel,
        nameRevision: Int,
        isPresentedAsSheet: Bool = false,
        onAdd: @escaping () -> Void,
        onEdit: @escaping (InstanceAccount) -> Void,
    ) {
        _viewModel = State(initialValue: makeViewModel())
        self.nameRevision = nameRevision
        self.isPresentedAsSheet = isPresentedAsSheet
        self.onAdd = onAdd
        self.onEdit = onEdit
    }

    public var body: some View {
        List {
            switch viewModel.loadState {
            case .idle, .loading:
                ProgressView().frame(maxWidth: .infinity)
            case let .failure(message):
                VikuStatusView(
                    systemImage: "exclamationmark.triangle.fill",
                    title: String(localized: "Couldn't load connections", bundle: .module),
                    message: message,
                    fillsHeight: false,
                ) {
                    Task { await viewModel.load() }
                }
            case .loaded:
                Section {
                    ForEach(viewModel.accounts) { account in
                        connectionRow(account)
                            .listRowBackground(rowBackground)
                    }
                }
            }

            Section {
                Button {
                    guard !viewModel.isSwitching else { return }
                    onAdd()
                } label: {
                    Label {
                        Text("Add Connection", bundle: .module).fontWeight(.bold)
                    } icon: {
                        SettingsRowIcon(systemName: "plus")
                            .clipShape(Circle())
                    }
                }
                .listRowBackground(rowBackground)
            }
        }
        .settingsListStyle()
        .scrollContentBackground(.hidden)
        .background {
            if !isPresentedAsSheet {
                palette.pageBackground
            }
        }
        .allowsHitTesting(!viewModel.isSwitching)
        .interactiveDismissDisabled(viewModel.isSwitching)
        .navigationTitle(Text("Connections", bundle: .module))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if isPresentedAsSheet {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Done", bundle: .module)) { dismiss() }
                        .disabled(viewModel.isSwitching)
                }
            }
        }
        .task(id: nameRevision) { await viewModel.load() }
    }

    private var rowBackground: Color {
        colorScheme == .light ? palette.fieldBackground : palette.cardBackground
    }

    private func connectionRow(_ account: InstanceAccount) -> some View {
        let isActive = account.id == viewModel.activeAccountID
        let name = viewModel.profileNames[account.id] ?? account.username
        return HStack(spacing: VikuSpacing.sm) {
            Button {
                guard !viewModel.isSwitching else { return }
                if isPresentedAsSheet, isActive {
                    dismiss()
                } else {
                    Task { await viewModel.setActive(account, presentSelection: presentSelection) }
                }
            } label: {
                HStack(spacing: VikuSpacing.sm) {
                    AccountAvatarView(
                        userDisplayName: name ?? account.displayName,
                        avatar: viewModel.avatars[account.id],
                    )
                    .padding(VikuSpacing.xs)
                    .overlay {
                        Circle()
                            .strokeBorder(palette.brand, lineWidth: VikuSpacing.xxs)
                            .opacity(isActive ? 1 : 0)
                    }
                    VStack(alignment: .leading, spacing: VikuSpacing.xxs) {
                        Text(verbatim: account.displayName).font(VikuFont.body.weight(.semibold))
                        Text(verbatim: name.map { "\($0) · \(account.displayHost)" } ?? account.displayHost)
                            .font(VikuFont.footnote)
                            .foregroundStyle(palette.textSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Image(systemName: "checkmark")
                        .font(VikuFont.caption2.weight(.bold))
                        .foregroundStyle(palette.brandForeground)
                        .frame(width: checkSize, height: checkSize)
                        .background(palette.brand, in: Circle())
                        .opacity(isActive ? 1 : 0)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isActive ? .isSelected : [])
            .accessibilityValue(isActive ? Text("ACTIVE", bundle: .module) : Text(verbatim: ""))

            Button {
                guard !viewModel.isSwitching else { return }
                onEdit(account)
            } label: {
                Image(systemName: "pencil")
                    .font(VikuFont.footnote.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Edit \(account.displayName)", bundle: .module))
        }
    }

    private func presentSelection(_ select: @MainActor () -> Void) async {
        if reduceMotion {
            select()
        } else {
            await withCheckedContinuation { continuation in
                withAnimation(.smooth(duration: 0.35)) {
                    select()
                } completion: {
                    continuation.resume()
                }
            }
        }
        try? await Task.sleep(for: .milliseconds(200))
    }
}
