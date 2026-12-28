import Foundation
import SwiftUI
import VikuDesignSystem
import VikuNavigation
import VikunjaCore
import VikuUI

/// The Calendar screen: every project's dated tasks laid out on a month grid,
/// with the tapped day's tasks listed below. Tasks with no due date never
/// appear here — only inside their own project (same rule as Today).
struct CalendarView: View {
    let viewModel: CalendarViewModel
    @Environment(\.vikuReferenceDate) private var referenceDate
    @Environment(\.calendar) private var calendar

    var body: some View {
        CalendarContent(viewModel: viewModel, calendar: calendar, referenceDate: referenceDate)
            .id(calendar)
    }
}

private struct CalendarContent: View {
    @Bindable var viewModel: CalendarViewModel
    @Environment(AppRouter.self) private var router
    @Environment(\.vikuPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let calendar: Calendar
    private let referenceDate: Date?
    @State private var selection: CalendarSelection
    @State private var todayTapped = false
    @State private var blockedCompletion = BlockedCompletionGate()

    init(viewModel: CalendarViewModel, calendar: Calendar, referenceDate: Date?) {
        self.viewModel = viewModel
        self.calendar = calendar
        self.referenceDate = referenceDate
        self._selection = State(initialValue: CalendarSelection(now: referenceDate ?? Date(), calendar: calendar))
    }

    private var now: Date {
        referenceDate ?? Date()
    }

    var body: some View {
        content
            .background(palette.pageBackground)
            .navigationTitle(Text("Calendar", bundle: .module))
            .toolbar { todayToolbar }
            .refreshable { await viewModel.refresh() }
            .task { await viewModel.start() }
            .task { await viewModel.observeLocalChanges() }
            .blockedCompletionConfirmation($blockedCompletion)
    }

    @ToolbarContentBuilder
    private var todayToolbar: some ToolbarContent {
        if #available(iOS 26, macOS 26, *) {
            todayToolbarItem.sharedBackgroundVisibility(.hidden)
        } else {
            todayToolbarItem
        }
    }

    private var todayToolbarItem: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            todayButton
        }
    }

    private var todayButton: some View {
        let isVisible = selection.showsJumpToToday(now: now)

        // Keep the toolbar host stable so UIKit doesn't replace the item
        // before SwiftUI can finish fading its content out.
        return Button {
            todayTapped.toggle()
            selection.jumpToToday(now: now)
        } label: {
            if #available(iOS 26, macOS 26, *) {
                todayButtonLabel
                    .glassEffect(.regular.interactive(), in: Capsule())
            } else {
                todayButtonLabel
                    .background(.regularMaterial, in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .vikuHaptic(.light, trigger: todayTapped)
        .opacity(isVisible ? 1 : 0)
        .scaleEffect(isVisible || reduceMotion ? 1 : 0.92)
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: isVisible)
        .allowsHitTesting(isVisible)
        .accessibilityHidden(!isVisible)
        .accessibilityIdentifier("calendar.jumpToToday")
    }

    private var todayButtonLabel: some View {
        Label {
            Text("Today", bundle: .module)
        } icon: {
            Image(systemName: "calendar")
        }
        .labelStyle(.titleAndIcon)
        .font(VikuFont.subheadline.weight(.semibold))
        .foregroundStyle(palette.brand)
        .padding(.horizontal, VikuSpacing.sm)
        .padding(.vertical, VikuSpacing.sm)
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.displayLoadState {
        case .idle, .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .failure(message):
            VikuStatusView(
                systemImage: "exclamationmark.triangle.fill",
                title: String(localized: "Couldn't load your tasks", bundle: .module),
                message: message,
            ) {
                Task { await viewModel.refresh() }
            }
        case .loaded:
            loadedContent
        }
    }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: VikuRadius.lg, style: .continuous)
    }

    private var month: CalendarMonth {
        CalendarMonth(containing: selection.monthAnchor, tasks: viewModel.tasks, now: now, calendar: calendar)
    }

    private var selectedTasks: [VikunjaTask] {
        CalendarMonth.tasks(on: selection.selectedDay, from: viewModel.tasks, calendar: calendar)
    }

    private var loadedContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VikuSpacing.md) {
                monthHeader
                MonthGrid(
                    month: month,
                    selectedDay: selection.selectedDay,
                    calendar: calendar,
                    projectsByID: viewModel.projectsByID,
                    onSelect: { selection.selectedDay = $0 },
                )
                .padding(VikuSpacing.md)
                .background(palette.cardBackground, in: cardShape)
                .padding(.horizontal, VikuSpacing.md)

                selectedDaySection
            }
            .padding(.vertical, VikuSpacing.md)
        }
    }

    private var monthHeader: some View {
        HStack {
            Button {
                selection.shiftMonth(by: -1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 32, height: 32)
            }

            Spacer()

            Text(verbatim: month.title)
                .accessibilityIdentifier("calendar.monthTitle")
                .font(VikuFont.headline)
                .foregroundStyle(Color.primary)

            Spacer()

            Button {
                selection.shiftMonth(by: 1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.textSecondary)
                    .frame(width: 32, height: 32)
            }
            .accessibilityIdentifier("calendar.nextMonth")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, VikuSpacing.md)
    }

    @ViewBuilder
    private var selectedDaySection: some View {
        HStack(spacing: VikuSpacing.xs) {
            Text(verbatim: selectedDayTitle)
                .accessibilityIdentifier("calendar.selectedDay")
                .fontWeight(.bold)
            if !selectedTasks.isEmpty {
                Text(verbatim: "\(selectedTasks.count)")
                    .fontWeight(.regular)
            }
        }
        .font(VikuFont.footnote)
        .foregroundStyle(palette.textSecondary)
        .textCase(.uppercase)
        .kerning(0.3)
        .padding(.horizontal, VikuSpacing.md)
        .padding(.top, VikuSpacing.xs)

        if selectedTasks.isEmpty {
            Text("No tasks this day.", bundle: .module)
                .font(VikuFont.subheadline)
                .foregroundStyle(palette.textTertiary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, VikuSpacing.lg)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(selectedTasks.enumerated()), id: \.element.id) { index, task in
                    CalendarTaskRow(
                        task: task,
                        project: viewModel.projectsByID[task.projectID],
                        now: now,
                        calendar: calendar,
                        onToggle: { toggleDone(task) },
                        onOpen: { open(task) },
                    )
                    .padding(.horizontal, VikuSpacing.md)
                    .padding(.vertical, VikuSpacing.sm + VikuSpacing.xxs)
                    if index < selectedTasks.count - 1 {
                        Divider().padding(.leading, VikuSpacing.md)
                    }
                }
            }
            .background(palette.cardBackground, in: cardShape)
            .padding(.horizontal, VikuSpacing.md)
        }
    }

    private func toggleDone(_ task: VikunjaTask) {
        blockedCompletion.toggleDone(task) {
            Task { await viewModel.toggleDone(task) }
        }
    }

    private var selectedDayTitle: String {
        if calendar.isDate(selection.selectedDay, inSameDayAs: now) {
            return String(localized: "Today", bundle: .module)
        }
        var style = Date.FormatStyle.dateTime.weekday(.wide).month(.wide).day()
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        if let locale = calendar.locale {
            style.locale = locale
        }
        return selection.selectedDay.formatted(style)
    }

    private func open(_ task: VikunjaTask) {
        guard let project = viewModel.projectsByID[task.projectID] else {
            return
        }
        router.push(.taskDetail(task, project))
    }
}

/// The 7-column month grid: weekday header row plus one row per week, each day
/// a tappable cell with a selection/today ring and up to three project dots.
private struct MonthGrid: View {
    let month: CalendarMonth
    let selectedDay: Date
    let calendar: Calendar
    let projectsByID: [EntityID: Project]
    let onSelect: (Date) -> Void

    @Environment(\.vikuPalette) private var palette
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

    var body: some View {
        LazyVGrid(columns: columns, spacing: VikuSpacing.xs) {
            // Weekday initials can repeat, so each column needs its own identity.
            ForEach(Array(month.weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                Text(verbatim: symbol)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(palette.textTertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, VikuSpacing.xs)
            }

            ForEach(month.weeks.flatMap(\.self)) { day in
                DayCell(
                    day: day,
                    isSelected: calendar.isDate(day.date, inSameDayAs: selectedDay),
                    dotColors: day.dotProjectIDs.map { projectColor(for: $0) },
                    onTap: { onSelect(day.date) },
                )
            }
        }
    }

    private func projectColor(for projectID: EntityID) -> Color {
        projectsByID[projectID].flatMap { Color(vikuHex: $0.hexColor) } ?? palette.brand
    }
}

private struct DayCell: View {
    let day: CalendarMonth.Day
    let isSelected: Bool
    let dotColors: [Color]
    let onTap: () -> Void

    @Environment(\.vikuPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var numberColor: Color {
        if isSelected {
            return palette.brandForeground
        }
        if day.hasOverduePending {
            return VikuColor.Priority.urgent
        }
        if !day.isInMonth {
            return palette.textTertiary
        }
        return .primary
    }

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: VikuSpacing.xs) {
                ZStack {
                    if day.isToday, !isSelected {
                        Circle().strokeBorder(palette.brand, lineWidth: 1.5)
                    }
                    // Keep the background's identity stable so selection can
                    // pulse without resizing the number or the grid's layout.
                    Circle()
                        .fill(palette.brand)
                        .keyframeAnimator(
                            initialValue: CGFloat(1),
                            trigger: isSelected,
                        ) { [reduceMotion, isSelected] background, scale in
                            background.scaleEffect(reduceMotion || !isSelected ? 1 : scale)
                        } keyframes: { _ in
                            CubicKeyframe(1.14, duration: 0.09)
                            CubicKeyframe(1, duration: 0.19)
                        }
                        .opacity(isSelected ? 1 : 0)
                    Text(verbatim: "\(day.dayNumber)")
                        .font(.system(size: 14.5, weight: day.isToday || isSelected ? .bold : .medium))
                        .foregroundStyle(numberColor)
                }
                .frame(width: 32, height: 32)

                HStack(spacing: 2.5) {
                    ForEach(Array(dotColors.enumerated()), id: \.offset) { _, color in
                        Circle()
                            .fill(isSelected ? palette.brandForeground : color)
                            .frame(width: 4.5, height: 4.5)
                    }
                }
                .frame(height: 5)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Compact task row for the selected day's list. A local copy of Home's
/// `TodayTaskRow` recipe, trimmed to what this screen needs (no move/delete
/// context menu) — the shared feature rows are still per-feature today.
private struct CalendarTaskRow: View {
    static let labelDisplayLimit = 2

    let task: VikunjaTask
    let project: Project?
    let now: Date
    let calendar: Calendar
    let onToggle: () -> Void
    let onOpen: () -> Void

    @Environment(\.vikuPalette) private var palette

    private var projectColor: Color {
        project.flatMap { Color(vikuHex: $0.hexColor) } ?? palette.brand
    }

    private var isOverdue: Bool {
        guard let dueDate = task.dueDate, !task.isDone else { return false }
        return dueDate < now
    }

    private var priorityColor: Color? {
        switch task.priority {
        case .unset: nil
        case .low: VikuColor.Priority.low
        case .medium: VikuColor.Priority.medium
        case .high: VikuColor.Priority.high
        case .urgent, .doNow: VikuColor.Priority.urgent
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: VikuSpacing.sm + VikuSpacing.xxs) {
            Button(action: onToggle) {
                Circle()
                    .strokeBorder(task.isDone ? Color.clear : projectColor, lineWidth: 2)
                    .background(Circle().fill(task.isDone ? projectColor : Color.clear))
                    .frame(width: 24, height: 24)
                    .overlay {
                        if task.isDone {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
            }
            .buttonStyle(.plain)
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: VikuSpacing.xs + VikuSpacing.xxs) {
                Text(verbatim: task.title)
                    .font(VikuFont.body)
                    .fontWeight(.medium)
                    .strikethrough(task.isDone)
                    .foregroundStyle(task.isDone ? palette.textTertiary : Color.primary)

                HStack(spacing: VikuSpacing.xs + VikuSpacing.xxs) {
                    if let project {
                        HStack(spacing: VikuSpacing.xs) {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(projectColor)
                                .frame(width: 6, height: 6)
                            Text(verbatim: project.title)
                                .font(.system(size: 12.5, weight: .regular))
                                .foregroundStyle(palette.textSecondary)
                                .truncationMode(.tail)
                        }
                    }

                    if project != nil, task.dueDate != nil {
                        Text(verbatim: "·")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(palette.textSecondary)
                    }

                    Group {
                        if isOverdue {
                            Text("Overdue", bundle: .module)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(palette.semanticDangerText)
                        } else if let dueDate = task.dueDate {
                            Text(verbatim: DueDateFormatter.compact(dueDate, relativeTo: now, calendar: calendar))
                                .font(.system(size: 12.5, weight: .regular))
                                .foregroundStyle(palette.textSecondary)
                        }

                        if task.hasRelations {
                            Image(systemName: "link")
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(palette.textTertiary)
                        }
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
                .lineLimit(1)

                if !task.labels.isEmpty {
                    HStack(spacing: VikuSpacing.xs + VikuSpacing.xxs) {
                        ForEach(task.labels.prefix(Self.labelDisplayLimit)) { label in
                            VikuLabelChip(label: label)
                        }
                        let remaining = task.labels.count - Self.labelDisplayLimit
                        if remaining > 0 {
                            Text(verbatim: "+\(remaining)")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.textTertiary)
                                .padding(.horizontal, VikuSpacing.sm + VikuSpacing.xxs)
                                .padding(.vertical, VikuSpacing.xxs)
                                .background(Capsule().fill(palette.textSecondary.opacity(0.14)))
                        }
                    }
                }
            }

            Spacer(minLength: VikuSpacing.sm)

            if let priorityColor {
                Circle()
                    .fill(priorityColor)
                    .frame(width: 8, height: 8)
                    .padding(.top, VikuSpacing.xs)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
    }
}
