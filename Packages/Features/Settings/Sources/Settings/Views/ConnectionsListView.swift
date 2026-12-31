import SwiftUI
import VikuDesignSystem
import VikunjaCore
import VikuUI

/// Lists saved connections and lets the user choose which one is active.
public struct ConnectionsListView: View {
    @State private var viewModel: ConnectionsListViewModel
    @State private var deletion: ConnectionFormViewModel?
    @State private var isConfirmingDeletion = false
    @State private var isDeleting = false
    @State private var reloadRevision = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.vikuPalette) private var palette
    @ScaledMetric(relativeTo: .caption) private var checkSize = VikuImageSize.settingsRowIconSide / 2

    private let nameRevision: Int
    private let makeConnectionFormViewModel: (ConnectionFormMode) -> ConnectionFormViewModel
    private let onAdd: () -> Void
    private let onEdit: (InstanceAccount) -> Void

    public init(
        makeViewModel: () -> ConnectionsListViewModel,
        nameRevision: Int,
        makeConnectionFormViewModel: @escaping (ConnectionFormMode) -> ConnectionFormViewModel,
        onAdd: @escaping () -> Void,
        onEdit: @escaping (InstanceAccount) -> Void,
    ) {
        _viewModel = State(initialValue: makeViewModel())
        self.nameRevision = nameRevision
        self.makeConnectionFormViewModel = makeConnectionFormViewModel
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
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                connectionActions(account)
                            }
                    }
                } footer: {
                    Text("Swipe left on a connection to edit or delete it.", bundle: .module)
                }
            }

            Section {
                Button {
                    guard !isBusy else { return }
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
        .allowsHitTesting(!isBusy)
        .interactiveDismissDisabled(isBusy)
        .navigationTitle(Text("Connections", bundle: .module))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(String(localized: "Done", bundle: .module)) { dismiss() }
                    .disabled(isBusy)
            }
        }
        .task(id: nameRevision + reloadRevision) { await viewModel.load() }
        .alert(
            Text("Remove this connection?", bundle: .module),
            isPresented: $isConfirmingDeletion,
            presenting: deletion,
        ) { form in
            Button(role: .destructive) {
                Task {
                    guard !isBusy else { return }
                    isDeleting = true
                    defer {
                        isDeleting = false
                        deletion = nil
                    }
                    // The list goes away with the last connection. Reloading
                    // would flash it empty on the way out.
                    if await form.deleteConnection(), !form.isLastConnection {
                        reloadRevision += 1
                    }
                }
            } label: {
                Text("Remove Connection", bundle: .module)
            }
            Button(role: .cancel) { deletion = nil } label: {
                Text("Cancel", bundle: .module)
            }
        } message: { form in
            ConnectionRemovalMessage(viewModel: form)
        }
    }

    private var isBusy: Bool {
        viewModel.isSwitching || isDeleting
    }

    @ViewBuilder
    private func connectionActions(_ account: InstanceAccount) -> some View {
        Button {
            guard !isBusy else { return }
            let form = makeConnectionFormViewModel(.edit(account))
            Task {
                await form.prepareDeletion()
                deletion = form
                isConfirmingDeletion = true
            }
        } label: {
            Label {
                Text("Delete", bundle: .module)
            } icon: {
                Image(systemName: "trash")
            }
        }
        .tint(palette.semanticDanger)

        Button {
            edit(account)
        } label: {
            Label {
                Text("Edit", bundle: .module)
            } icon: {
                Image(systemName: "pencil")
            }
        }
        .tint(.gray)
    }

    private func edit(_ account: InstanceAccount) {
        guard !isBusy else { return }
        onEdit(account)
    }

    private var rowBackground: Color {
        colorScheme == .light ? palette.fieldBackground : palette.cardBackground
    }

    private func connectionRow(_ account: InstanceAccount) -> some View {
        let isActive = account.id == viewModel.activeAccountID
        let name = viewModel.profileNames[account.id] ?? account.username
        return VStack(alignment: .leading, spacing: VikuSpacing.xxs) {
            Button {
                guard !isBusy else { return }
                if isActive {
                    dismiss()
                } else {
                    Task { await viewModel.setActive(account, presentSelection: presentSelection) }
                }
            } label: {
                HStack(spacing: VikuSpacing.sm) {
                    AccountAvatarView(
                        userDisplayName: name ?? account.displayName,
                        avatar: viewModel.avatars[account.id],
                        style: .switcher,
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
                        .imageScale(.small)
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

            if account.needsReauthentication {
                HStack(spacing: VikuSpacing.sm) {
                    Text("Session expired", bundle: .module)
                        .foregroundStyle(VikuColor.Semantic.warningText)
                    Button {
                        edit(account)
                    } label: {
                        Text("Sign In", bundle: .module)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .font(VikuFont.caption.weight(.semibold))
            }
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
