import SwiftUI
import VikuDesignSystem
import VikunjaCore

/// Searches for the other side of a new relation of the given `kind`.
/// Driven entirely by closures/values rather than a concrete view model —
/// `results` is whatever the caller's most recent search/suggestions call
/// produced, `onAppear` primes it (suggestions + project names) and
/// `onSearch` reruns it as the query changes — so it lives in `VikuUI`
/// rather than `Features/Tasks`, mirroring `LabelPickerSheet`: every screen
/// that lists tasks (Today, a project's task list, the task detail overflow
/// menu) can offer "add relation" without importing another feature.
public struct RelationTaskPickerSheet: View {
    let kind: RelationKind
    let linkedKindsByTaskID: [EntityID: [RelationKind]]
    let orderedResults: [VikunjaTask]
    let projectTitle: (VikunjaTask) -> String?
    let onAppear: () async -> Void
    let onSearch: (String) async -> Void
    let onSelect: (VikunjaTask) -> Void
    /// Fired with the trimmed search text when the user taps the "Create as
    /// new task" row. `nil` hides that row entirely, so callers that don't
    /// support inline creation yet see no change.
    let onCreateNew: ((String) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.vikuPalette) private var palette
    @State private var query = ""

    public init(
        kind: RelationKind,
        sourceTask: VikunjaTask,
        results: [VikunjaTask],
        projectTitle: @escaping (VikunjaTask) -> String?,
        onAppear: @escaping () async -> Void,
        onSearch: @escaping (String) async -> Void,
        onSelect: @escaping (VikunjaTask) -> Void,
        onCreateNew: ((String) -> Void)? = nil,
    ) {
        self.kind = kind
        self.linkedKindsByTaskID = Self.linkedKinds(for: sourceTask)
        self.orderedResults = results.openTasksFirst
        self.projectTitle = projectTitle
        self.onAppear = onAppear
        self.onSearch = onSearch
        self.onSelect = onSelect
        self.onCreateNew = onCreateNew
    }

    private static func linkedKinds(for task: VikunjaTask) -> [EntityID: [RelationKind]] {
        var kindsByTaskID: [EntityID: [RelationKind]] = [:]
        for kind in RelationKind.allCases {
            let relations = switch kind {
            case .subtask: task.subtasks
            case .blocked: task.dependsOn
            case .blocking: task.blocks
            default: task.otherRelations[kind] ?? []
            }
            for id in Set(relations.map(\.id)) {
                kindsByTaskID[id, default: []].append(kind)
            }
        }
        return kindsByTaskID
    }

    private static func linkedNote(for kinds: [RelationKind]) -> String? {
        guard !kinds.isEmpty else { return nil }
        let names = kinds.map(\.localizedDisplayName).formatted(.list(type: .and))
        return String(localized: "Already linked (\(names))", bundle: .module)
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearching: Bool {
        !trimmedQuery.isEmpty
    }

    /// Shown once the user has typed something to create — there's nothing
    /// to prefill a new task's title with otherwise, so the empty-query
    /// suggestions list behaves exactly as it did before this row existed.
    private var showsCreateRow: Bool {
        onCreateNew != nil && isSearching
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TaskPickerList(
                    tasks: orderedResults,
                    emptyMessage: isSearching
                        ? String(localized: "No results", bundle: .module)
                        : String(localized: "No other tasks in this project", bundle: .module),
                ) { candidate in
                    let linkedKinds = linkedKindsByTaskID[candidate.id] ?? []
                    let isAlreadyLinked = linkedKinds.contains(kind)
                    TaskPickerRow(
                        task: candidate,
                        projectTitle: projectTitle(candidate),
                        note: Self.linkedNote(for: linkedKinds),
                        systemImage: isAlreadyLinked ? "link" : "plus",
                        isEnabled: !isAlreadyLinked,
                    ) {
                        onSelect(candidate)
                    }
                }
                if showsCreateRow {
                    Divider()
                    createNewRow
                }
            }
            .searchable(
                text: $query,
                prompt: onCreateNew == nil
                    ? Text("Search tasks...", bundle: .module)
                    : Text("Search or create task...", bundle: .module),
            )
            .onChange(of: query) { _, newValue in
                Task { await onSearch(newValue) }
            }
            .navigationTitle(kind.localizedDisplayName)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel", bundle: .module)) { dismiss() }
                }
            }
        }
        .presentationDetents([.fraction(0.75), .large])
        .presentationDragIndicator(.visible)
        .task { await onAppear() }
    }

    private var createNewRow: some View {
        Button {
            onCreateNew?(trimmedQuery)
        } label: {
            HStack(spacing: VikuSpacing.sm) {
                Image(systemName: "plus.circle")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(palette.brand)
                Text(String(localized: "Create \"\(trimmedQuery)\" as new task", bundle: .module))
                    .font(VikuFont.subheadline)
                    .foregroundStyle(palette.brand)
                Spacer()
            }
            .padding(.horizontal, VikuSpacing.md)
            .padding(.vertical, VikuSpacing.sm + VikuSpacing.xxs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
