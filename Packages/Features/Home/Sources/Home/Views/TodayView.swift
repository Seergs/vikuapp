import SwiftUI
import TipKit
import VikuDesignSystem
import VikuNavigation
import VikunjaCore
import VikuUI

/// The Today screen: every project's tasks, grouped by due date into
/// Overdue/Today/Upcoming. Upcoming covers the next seven calendar days.
struct TodayView: View {
    @Bindable var viewModel: TodayViewModel
    let taskSortStore: TaskSortStore
    let favoritesPreference: TodayFavoritesPreference
    @Environment(AppRouter.self) private var router
    @Environment(\.vikuPalette) private var palette
    @Environment(\.vikuReferenceDate) private var referenceDate
    @Environment(\.calendar) private var calendar
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppArrival.self) private var arrival: AppArrival?
    @State private var cascade = VikuCascade()
    @State private var digestDate = Date()
    @State private var loadingPresentation = LoadingPresentation()
    @State private var filter: TodayFilter = .all
    @State private var favoritesExpanded = false
    @State private var searchText = ""
    @State private var taskPendingDelete: VikunjaTask?
    @State private var blockedCompletion = BlockedCompletionGate()
    @State private var taskPendingMove: VikunjaTask?
    @State private var taskPendingDuplicate: VikunjaTask?
    @State private var taskPendingDueDateEdit: VikunjaTask?
    @State private var taskPendingLabelEdit: VikunjaTask?
    @State private var relationEditStep: RelationEditStep?
    /// Set by the relation picker's create row and handed to the app shell once
    /// that picker is gone, so the two sheets never compete to be presented.
    @State private var relatedTaskDraft: RelatedTaskDraft?

    var body: some View {
        content
            .todayListStyle()
            // Animates only the rows a reschedule moves out of Overdue.
            .animation(reduceMotion ? nil : .snappy, value: viewModel.overdueRescheduler.completedCount)
            .scrollContentBackground(.hidden)
            .background(palette.pageBackground)
            .refreshable { await viewModel.refresh() }
            .navigationTitle(Text(verbatim: viewModel.title))
            .searchable(text: $searchText, prompt: Text("Search tasks", bundle: .module))
            .toolbar {
                if !viewModel.bulkSelection.isSelecting {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            TaskBulkSelectionAction(selection: viewModel.bulkSelection)
                                .disabled(
                                    visibleTasks.isEmpty || viewModel.bulkSelection.isPerformingAction
                                        || viewModel.hasPendingCompletionWrites,
                                )
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .accessibilityIdentifier("home.today.actions")
                    }
                }
            }
            .taskBulkSelection(viewModel.bulkSelection, visibleTasks: visibleTasks) {
                await viewModel.deleteSelectedTasks(visibleTasks: visibleTasks)
            } onSetCompletion: { isDone in
                await viewModel.setSelectedCompletion(isDone: isDone, visibleTasks: visibleTasks)
            }
            .onChange(of: filter) { _, _ in viewModel.bulkSelection.reset() }
            .onChange(of: searchText) { _, _ in viewModel.bulkSelection.reset() }
            .onChange(of: viewModel.pinnedSelection?.id) { _, _ in
                favoritesExpanded = false
                viewModel.bulkSelection.reset()
            }
            .onChange(of: favoritesPreference.showsFavoritesInToday) { _, _ in
                favoritesExpanded = false
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active {
                    digestDate = Date()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                digestDate = Date()
            }
            .onChange(of: arrival?.phase ?? .complete, initial: true) { _, phase in cascade.update(for: phase) }
            .task(id: isCascading) {
                guard isCascading else { return }
                do { try await Task.sleep(for: .seconds(VikuCascade.duration)) } catch { return }
                cascade.finish()
            }
            .task { await viewModel.start() }
            .task(id: viewModel.isLoading) {
                loadingPresentation.setLoading(viewModel.isLoading)
                do {
                    while let deadline = loadingPresentation.nextUpdate {
                        try await ContinuousClock().sleep(until: deadline)
                        try Task.checkCancellation()
                        loadingPresentation.advance()
                    }
                } catch is CancellationError {
                    // A load finished, restarted, or the screen disappeared.
                } catch {}
            }
            .task { await viewModel.observeLocalChanges() }
            .blockedCompletionConfirmation($blockedCompletion)
            .confirmationDialog(
                Text("This permanently deletes the task.", bundle: .module),
                isPresented: Binding(
                    get: { taskPendingDelete != nil },
                    set: { isPresented in
                        if !isPresented {
                            taskPendingDelete = nil
                        }
                    },
                ),
                titleVisibility: .visible,
            ) {
                if let taskPendingDelete {
                    Button(role: .destructive) {
                        Task { await viewModel.delete(taskPendingDelete) }
                    } label: {
                        Text("Delete Task", bundle: .module)
                    }
                }
                Button(role: .cancel) {} label: {
                    Text("Cancel", bundle: .module)
                }
            }
            .sheet(item: $taskPendingMove) { task in
                ProjectPickerSheet(
                    title: String(localized: "Move to Project", bundle: .module),
                    projects: viewModel.allProjects,
                    selectedProjectID: nil,
                    disablingSelectionOf: task.projectID,
                ) { destination in
                    guard let destination else { return }
                    Task { await viewModel.move(task, to: destination) }
                }
                .vikuNativeSheetAppearance()
                .task { await viewModel.loadMoveCandidates() }
            }
            .sheet(item: $taskPendingDuplicate) { task in
                DuplicateTaskSheetView(
                    makeViewModel: { viewModel.makeDuplicateTaskViewModel(for: task) },
                )
                .vikuNativeSheetAppearance()
            }
            .sheet(item: $taskPendingDueDateEdit) { task in
                DueDatePickerSheet(initialDate: task.dueDate) { newDate in
                    Task { await viewModel.setDueDate(task, to: newDate) }
                }
                .vikuNativeSheetAppearance()
            }
            .sheet(item: $taskPendingLabelEdit) { task in
                LabelPickerSheet(
                    taskLabels: viewModel.tasks.first(where: { $0.id == task.id })?.labels ?? task.labels,
                    allLabels: viewModel.allLabels,
                    labelAliases: viewModel.labelCatalog.aliases,
                    onLoad: { await viewModel.loadAllLabels() },
                    onToggle: { label in Task { await viewModel.toggleLabel(task, label) } },
                    onCreate: { title, hexColor in
                        await viewModel.createAndAddLabel(task, title: title, hexColor: hexColor)
                    },
                )
                .vikuNativeSheetAppearance()
            }
            .sheet(item: $relationEditStep, onDismiss: createRelatedTaskIfRequested) { step in
                switch step {
                case let .pickKind(task):
                    RelationKindPickerSheet(includesSubtask: true) { kind in
                        relationEditStep = .pickTask(task, kind)
                    }
                    .vikuNativeSheetAppearance()
                case let .pickTask(task, kind):
                    RelationTaskPickerSheet(
                        kind: kind,
                        sourceTask: viewModel.tasks.first { $0.id == task.id } ?? task,
                        results: viewModel.relationSearchResults,
                        projectTitle: { candidate in
                            viewModel.allProjects.first { $0.id == candidate.projectID }?.title
                        },
                        onAppear: {
                            await viewModel.loadMoveCandidates()
                            await viewModel.loadRelationSuggestions(for: task)
                        },
                        onSearch: { query in await viewModel.searchTasksForRelation(for: task, query: query) },
                        onSelect: { candidate in
                            let relation = TaskRelation(
                                id: candidate.id, title: candidate.title,
                                isDone: candidate.isDone, projectID: candidate.projectID,
                            )
                            Task { await viewModel.addRelation(relation, kind: kind, to: task) }
                            relationEditStep = nil
                        },
                        onCreateNew: { title in
                            relatedTaskDraft = RelatedTaskDraft(
                                task: task, project: viewModel.projectsByID[task.projectID], kind: kind, title: title,
                            )
                            relationEditStep = nil
                        },
                    )
                    .vikuNativeSheetAppearance()
                }
            }
    }

    private func createRelatedTaskIfRequested() {
        guard let draft = relatedTaskDraft else { return }
        relatedTaskDraft = nil
        router.push(.createRelatedTask(draft))
    }

    /// The cascade waits for the tasks when they take a while to load.
    private var isCascading: Bool {
        guard cascade.stage == .running, !loadingPresentation.isVisible else { return false }
        if case .loaded = viewModel.displayLoadState {
            return true
        }
        return false
    }

    private var content: some View {
        List {
            switch loadingPresentation.isVisible ? .loading : viewModel.displayLoadState {
            case .idle, .loading:
                ProgressView()
                    .opacity(loadingPresentation.isVisible ? 1 : 0)
                    .frame(maxWidth: .infinity)
                    .padding(.top, VikuSpacing.xxl)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            case let .failure(message):
                VikuStatusView(
                    systemImage: "exclamationmark.triangle.fill",
                    title: String(localized: "Couldn't load your tasks", bundle: .module),
                    message: message,
                ) {
                    Task { await viewModel.refresh() }
                }
                .padding(.top, VikuSpacing.xxl)
                .vikuCascade(cascade.stage, order: 0)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            case .loaded:
                loadedContent
            }
        }
    }

    @ViewBuilder
    private var loadedContent: some View {
        if viewModel.pinnedSelection != nil {
            pinnedContent
        } else {
            todayDigestContent
        }
    }

    /// The default "Today" screen: status filters, Favorites, then tasks
    /// bucketed by due date (Overdue/Today/Upcoming).
    @ViewBuilder
    private var todayDigestContent: some View {
        let favorites = todayFavorites
        let digest = todayDigest
        let pending = favorites.excluding(from: digest).pendingCount + favorites.tasks.count
        // `.plain` list style (see `todayListStyle()`) so every row here is
        // flush with `.navigationTitle` by default — see `ProjectOverviewView`
        // for the same reasoning.
        VStack(alignment: .leading, spacing: VikuSpacing.md) {
            Text("\(pending) tasks pending", bundle: .module)
                .font(VikuFont.subheadline)
                .fontWeight(.medium)
                .foregroundStyle(palette.textSecondary)
                .padding(.horizontal, VikuSpacing.md)

            TodayFilterRow(selection: $filter)
                .padding(.horizontal, VikuSpacing.md)
        }
        .padding(.vertical, VikuSpacing.xs)
        .vikuCascade(cascade.stage, order: 0)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)

        if !favorites.matchingTasks.isEmpty {
            favoritesSection(favorites)
        }

        let visible = todaySections(from: digest, excluding: favorites)
        if visible.isEmpty, favorites.matchingTasks.isEmpty {
            let nothingDue = digest.allTasks.isEmpty
            VikuStatusView(
                systemImage: "checkmark.circle",
                title: nothingDue
                    ? String(localized: "Nothing due", bundle: .module)
                    : String(localized: "Nothing here", bundle: .module),
                message: nothingDue
                    ? String(
                        localized: "Overdue tasks and tasks due in the next seven days appear here.",
                        bundle: .module,
                    )
                    : String(localized: "No tasks match this filter.", bundle: .module),
                iconSize: 28,
            )
            .padding(.top, VikuSpacing.lg)
            .vikuCascade(cascade.stage, order: 1)
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        } else {
            let orders = cascadeOrders(
                for: visible.map(\.tasks.count),
                startingAt: favorites.matchingTasks.isEmpty ? 1 : favoritesExpansionOrder(favorites) + 1,
            )
            ForEach(Array(visible.enumerated()), id: \.element.id) { position, section in
                sectionHeader(section.title, count: section.tasks.count, overdueTasks: section.overdueTasks)
                    .vikuCascade(cascade.stage, order: orders[position])
                ForEach(Array(section.tasks.enumerated()), id: \.element.id) { index, task in
                    taskRow(task, index: index, count: section.tasks.count)
                        .vikuCascade(cascade.stage, order: orders[position] + index + 1)
                }
            }
        }
    }

    @ViewBuilder
    private func favoritesSection(_ favorites: TodayFavorites) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if searchText.isEmpty, !viewModel.bulkSelection.isSelecting {
                TipView(TodayFavoritesTip {
                    withAnimation(reduceMotion ? nil : .snappy) {
                        favoritesPreference.showsFavoritesInToday = false
                    }
                })
                .tipViewStyle(TodayFavoritesTipStyle())
                .tipBackground(Color.clear)
                .padding(.horizontal, VikuSpacing.md)
            }

            sectionHeader(
                String(localized: "Favorites", bundle: .module),
                count: favorites.matchingTasks.count,
                overdueTasks: nil,
                showsFavoritesIcon: true,
            )
            .accessibilityAddTraits(.isHeader)
        }
        .vikuCascade(cascade.stage, order: 1)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)

        ForEach(Array(favorites.visibleTasks.enumerated()), id: \.element.id) { index, task in
            taskRow(task, index: index, count: favorites.visibleTasks.count)
                .vikuCascade(cascade.stage, order: index + 2)
        }

        if favorites.canExpand, searchText.isEmpty {
            Button {
                withAnimation(reduceMotion ? nil : .snappy) {
                    favoritesExpanded.toggle()
                }
            } label: {
                HStack(spacing: VikuSpacing.xs) {
                    if favoritesExpanded {
                        Text("Show less", bundle: .module)
                    } else {
                        Text("Show \(favorites.hiddenCount) more", bundle: .module)
                    }
                    Image(systemName: favoritesExpanded ? "chevron.up" : "chevron.down")
                        .accessibilityHidden(true)
                }
                .font(VikuFont.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("home.today.favorites.expansion")
            .padding(.horizontal, VikuSpacing.md)
            .padding(.vertical, VikuSpacing.sm)
            .vikuCascade(cascade.stage, order: favoritesExpansionOrder(favorites))
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }
    }

    /// The expansion button's turn in the cascade: after the Favorites header
    /// and its rows. The due date sections follow it.
    private func favoritesExpansionOrder(_ favorites: TodayFavorites) -> Int {
        favorites.visibleTasks.count + 2
    }

    /// The pinned-selection screen: a single project or saved filter's own
    /// tasks (every one, not just dated ones), bucketed into
    /// Overdue/Pending/Completed — no status filter row or due-date-only
    /// restriction, since those are specific to the Today digest above.
    @ViewBuilder
    private var pinnedContent: some View {
        let sections = pinnedSections
        if sections.isEmpty {
            VikuStatusView(
                systemImage: "checkmark.circle",
                title: String(localized: "Nothing here", bundle: .module),
                message: String(localized: "Tasks will show up here as you add them.", bundle: .module),
                iconSize: 28,
            )
            .padding(.top, VikuSpacing.lg)
            .vikuCascade(cascade.stage, order: 1)
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        } else {
            let orders = cascadeOrders(for: sections.map(\.tasks.count))
            ForEach(Array(sections.enumerated()), id: \.element.id) { position, section in
                sectionHeader(section.title, count: section.tasks.count, overdueTasks: section.overdueTasks)
                    .vikuCascade(cascade.stage, order: orders[position])
                ForEach(Array(section.tasks.enumerated()), id: \.element.id) { index, task in
                    taskRow(task, index: index, count: section.tasks.count)
                        .vikuCascade(cascade.stage, order: orders[position] + index + 1)
                }
            }
        }
    }

    /// Each section header's turn in the cascade: after every row above it.
    /// The status filters always come first.
    private func cascadeOrders(for taskCounts: [Int], startingAt first: Int = 1) -> [Int] {
        var next = first
        return taskCounts.map { count in
            defer { next += count + 1 }
            return next
        }
    }

    /// `viewModel.tasks` narrowed to the in-flight search text, by title only
    /// — local filtering over whatever's already loaded, not a server
    /// round-trip (that's what the global Search tab is for).
    private var filteredTasks: [VikunjaTask] {
        guard !searchText.isEmpty else { return viewModel.tasks }
        return viewModel.tasks.filter { $0.title.localizedStandardContains(searchText) }
    }

    private var now: Date {
        referenceDate ?? Date()
    }

    private var todayDigest: TodayDigest {
        TodayDigest(tasks: viewModel.tasks, now: referenceDate ?? digestDate, calendar: calendar)
    }

    private var todayFavorites: TodayFavorites {
        TodayFavorites(
            pendingTasks: favoritesPreference.showsFavoritesInToday ? viewModel.pendingFavorites : [],
            sort: taskSortStore.taskSort,
            now: now,
            searchText: searchText,
            isExpanded: favoritesExpanded,
        )
    }

    private func todaySections(from digest: TodayDigest, excluding favorites: TodayFavorites) -> [TodaySection] {
        let matching = searchText.isEmpty ? digest : TodayDigest(
            tasks: filteredTasks, now: referenceDate ?? digestDate, calendar: calendar,
        )
        return TodaySection.sections(from: favorites.excluding(from: matching), filter: filter)
    }

    private var pinnedSections: [PinnedTaskSection] {
        PinnedTaskSection.sections(from: filteredTasks, now: now)
    }

    private var visibleTasks: [VikunjaTask] {
        guard viewModel.pinnedSelection == nil else { return pinnedSections.flatMap(\.tasks) }
        let favorites = todayFavorites
        return favorites.visibleTasks + todaySections(from: todayDigest, excluding: favorites).flatMap(\.tasks)
    }

    /// `overdueTasks` is non-nil only for an Overdue section, which then
    /// offers to reschedule those tasks.
    private func sectionHeader(
        _ title: String,
        count: Int,
        overdueTasks: [VikunjaTask]?,
        showsFavoritesIcon: Bool = false,
    ) -> some View {
        HStack(spacing: VikuSpacing.sm) {
            HStack(spacing: VikuSpacing.xs) {
                if showsFavoritesIcon {
                    Image(systemName: "star.fill")
                        .font(VikuFont.caption)
                        .foregroundStyle(VikuColor.ProjectBadge.favorite)
                        .accessibilityHidden(true)
                }
                HStack(spacing: VikuSpacing.xs) {
                    Text(verbatim: title)
                        .fontWeight(.bold)
                    Text(verbatim: "\(count)")
                        .fontWeight(.regular)
                }
                .vikuSectionHeader()
            }
            if let overdueTasks, !viewModel.bulkSelection.isSelecting {
                Spacer(minLength: 0)
                RescheduleOverdueMenu { shortcut in
                    Task { await viewModel.rescheduleOverdue(overdueTasks, to: shortcut) }
                }
                .disabled(
                    viewModel.overdueRescheduler.isRescheduling || viewModel.hasPendingCompletionWrites,
                )
            }
        }
        .padding(.horizontal, VikuSpacing.md)
        .padding(.top, VikuSpacing.md + VikuSpacing.xs)
        .padding(.bottom, VikuSpacing.sm)
        .listRowInsets(EdgeInsets())
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }

    private func toggleDone(_ task: VikunjaTask) {
        blockedCompletion.toggleDone(task) {
            Task { await viewModel.toggleDone(task) }
        }
    }

    /// Shared by both `todayDigestContent` and `pinnedContent`: a task's row
    /// plus its long-press menu is identical regardless of where the task
    /// list came from — every `viewModel` mutation (`toggleDone`,
    /// `setPriority`, etc.) already works the same either way.
    @ViewBuilder
    private func taskRow(_ task: VikunjaTask, index: Int, count: Int) -> some View {
        let project = viewModel.projectsByID[task.projectID]
        VikuTaskRow(
            task: task,
            project: project,
            showsDueTime: true,
            isSelected: viewModel.bulkSelection.isSelecting
                ? viewModel.bulkSelection.selectedIDs.contains(task.id) : nil,
            onToggle: { toggleDone(task) },
            onOpen: {
                if viewModel.bulkSelection.isSelecting {
                    viewModel.bulkSelection.toggle(task.id)
                } else if let project {
                    router.push(.taskDetail(task, project))
                }
            },
            contextMenu: { taskContextMenu(task) },
        )
        .vikuCardRow(
            index: index, count: count,
            isSelected: viewModel.bulkSelection.selectedIDs.contains(task.id),
        )
    }

    @ViewBuilder
    private func taskContextMenu(_ task: VikunjaTask) -> some View {
        Button(
            task.isDone
                ? String(localized: "Mark as Not Done", bundle: .module)
                : String(localized: "Mark as Done", bundle: .module),
            systemImage: task.isDone ? "circle" : "checkmark.circle",
        ) {
            toggleDone(task)
        }
        Divider()
        DueDateMenu(
            currentDueDate: task.dueDate,
            onSelect: { date in Task { await viewModel.setDueDate(task, to: date) } },
            onCustom: { taskPendingDueDateEdit = task },
        )
        Menu(String(localized: "Priority", bundle: .module), systemImage: "flag") {
            ForEach(VikunjaTask.Priority.selectable, id: \.self) { priority in
                Button {
                    Task { await viewModel.setPriority(task, to: priority) }
                } label: {
                    HStack {
                        Text(verbatim: priority.localizedMenuLabel)
                        if task.priority == priority {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        }
        Button(String(localized: "Labels", bundle: .module), systemImage: "tag") {
            taskPendingLabelEdit = task
        }
        Divider()
        Button(String(localized: "Add Relation", bundle: .module), systemImage: "link") {
            relationEditStep = .pickKind(task)
        }
        Button(
            String(localized: "Duplicate Task", bundle: .module),
            systemImage: "plus.square.on.square",
        ) {
            taskPendingDuplicate = task
        }
        Button(String(localized: "Move to Project", bundle: .module), systemImage: "folder") {
            taskPendingMove = task
        }
        Divider()
        Button(
            String(localized: "Delete Task", bundle: .module),
            systemImage: "trash",
            role: .destructive,
        ) {
            taskPendingDelete = task
        }
        .tint(palette.semanticDanger)
    }
}

/// Status filter for the Today screen's due-date buckets.
enum TodayFilter: String, CaseIterable {
    case all
    case overdue
    case today
    case upcoming

    var title: String {
        switch self {
        case .all: String(localized: "All", bundle: .module)
        case .overdue: String(localized: "Overdue", bundle: .module)
        case .today: String(localized: "Today", bundle: .module)
        case .upcoming: String(localized: "Upcoming", bundle: .module)
        }
    }
}

private struct TodayFilterRow: View {
    @Binding var selection: TodayFilter

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: VikuSpacing.sm) {
                ForEach(TodayFilter.allCases, id: \.self) { option in
                    TodayFilterChip(title: option.title, isSelected: selection == option) {
                        selection = option
                    }
                    .accessibilityIdentifier("home.filter.\(option.rawValue)")
                }
            }
        }
        // Without this, the first chip sits further right than the row it's
        // in — same nested-ScrollView quirk `ProjectOverviewView` works around.
        .contentMargins(.horizontal, 0, for: .scrollContent)
    }
}

private struct TodayFilterChip: View {
    let title: String
    let isSelected: Bool
    let onSelect: () -> Void

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        Button(action: onSelect) {
            Text(verbatim: title)
                .font(VikuFont.subheadline)
                .fontWeight(.semibold)
                .padding(.horizontal, VikuSpacing.sm + VikuSpacing.xxs)
                .padding(.vertical, VikuSpacing.sm - VikuSpacing.xxs)
                .foregroundStyle(isSelected ? palette.brandForeground : palette.textSecondary)
                .background(
                    Capsule().fill(isSelected ? palette.brand : palette.fieldBackground),
                )
        }
        .buttonStyle(.plain)
    }
}

/// One due-date bucket within the filtered list — Overdue/Today/Upcoming,
/// only showing the ones the current filter and data actually produce.
struct TodaySection: Identifiable {
    let title: String
    let tasks: [VikunjaTask]
    var isOverdue = false
    var id: String {
        title
    }

    /// The tasks a reschedule applies to, or nil for a non-overdue section.
    var overdueTasks: [VikunjaTask]? {
        isOverdue ? tasks : nil
    }

    static func sections(from digest: TodayDigest, filter: TodayFilter) -> [TodaySection] {
        let overdueTitle = String(localized: "Overdue", bundle: .module)
        let todayTitle = String(localized: "Today", bundle: .module)
        let upcomingTitle = String(localized: "Upcoming", bundle: .module)

        let overdue = TodaySection(title: overdueTitle, tasks: digest.overdue, isOverdue: true)
        let today = TodaySection(title: todayTitle, tasks: digest.today)
        let upcoming = TodaySection(title: upcomingTitle, tasks: digest.upcoming)

        let sections = switch filter {
        case .all: [overdue, today, upcoming]
        case .overdue: [overdue]
        case .today: [today]
        case .upcoming: [upcoming]
        }

        return sections.filter { !$0.tasks.isEmpty }
    }
}

/// One status bucket within a pinned project/filter's own task list —
/// Overdue/Pending/Completed. Every one of its tasks, not just dated ones
/// (unlike `TodaySection`, which only ever shows dated tasks). Mirrors
/// `Projects`' own `ProjectTaskSection`, duplicated rather than shared: a
/// Feature package can't import another Feature package (see
/// `AccountTaskLoader`'s dependency rule), so `Home` and `Projects` each own
/// their version of this same small bucketing rule.
struct PinnedTaskSection: Identifiable {
    let title: String
    let tasks: [VikunjaTask]
    var isOverdue = false
    var id: String {
        title
    }

    /// The tasks a reschedule applies to, or nil for a non-overdue section.
    var overdueTasks: [VikunjaTask]? {
        isOverdue ? tasks : nil
    }

    static func sections(from tasks: [VikunjaTask], now: Date = Date()) -> [PinnedTaskSection] {
        func isOverdue(_ task: VikunjaTask) -> Bool {
            guard let dueDate = task.dueDate, !task.isDone else { return false }
            return dueDate < now
        }

        let overdue = tasks.filter(isOverdue)
        let pending = tasks.filter { !$0.isDone && !isOverdue($0) }
        let completed = tasks.filter(\.isDone)

        let overdueTitle = String(localized: "Overdue", bundle: .module)
        let pendingTitle = String(localized: "Pending", bundle: .module)
        let completedTitle = String(localized: "Completed", bundle: .module)

        return [
            PinnedTaskSection(title: overdueTitle, tasks: TaskSort.default.sorted(overdue), isOverdue: true),
            PinnedTaskSection(title: pendingTitle, tasks: TaskSort.default.sorted(pending)),
            PinnedTaskSection(title: completedTitle, tasks: TaskSort.default.sorted(completed)),
        ].filter { !$0.tasks.isEmpty }
    }
}

private extension VikunjaTask.Priority {
    /// `displayName` (`VikunjaCore`) is plain English; this screen's priority
    /// menu needs a localized label, so it owns its own translation here
    /// rather than reaching into Core, mirroring `PriorityOption.all` in
    /// `VikuDesignSystem`'s `TaskFormControls.swift`.
    var localizedMenuLabel: String {
        switch self {
        case .unset: String(localized: "None", bundle: .module)
        case .low: String(localized: "Low", bundle: .module)
        case .medium: String(localized: "Medium", bundle: .module)
        case .high: String(localized: "High", bundle: .module)
        case .urgent, .doNow: String(localized: "Urgent", bundle: .module)
        }
    }
}

private extension View {
    /// `.plain`, not `.insetGrouped` — see `ProjectOverviewView.projectsListStyle()`
    /// for why: `.insetGrouped` always floats its content in from the screen
    /// edges by a fixed system margin that can't be tuned away.
    ///
    /// `listRowSpacing(0)` and a zeroed `defaultMinListRowHeight` stop `List`
    /// from adding its own content-independent spacing/height floor on top of
    /// `vikuCardRow`'s own padding — without them the gap between two rows
    /// varied with row content instead of always being exactly that padding.
    /// `listRowSpacing` is iOS-only; this package also builds for macOS to
    /// run its tests.
    func todayListStyle() -> some View {
        #if os(iOS)
        listStyle(.plain)
            .listRowSpacing(0)
            .environment(\.defaultMinListRowHeight, 0)
        #else
        listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 0)
        #endif
    }
}
