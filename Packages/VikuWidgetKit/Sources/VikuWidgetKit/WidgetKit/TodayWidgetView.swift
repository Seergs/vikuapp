#if canImport(WidgetKit)
import Foundation
import SwiftUI
import VikuDesignSystem
import VikunjaCore
import WidgetKit

/// Root view for every `TodayWidget` family. Branches on the timeline state,
/// then on `widgetFamily` for the content layout.
struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayEntry

    /// System content margins are disabled on the configuration; this is the
    /// inset every family gets instead, kept generous so text never reaches
    /// the widget edge.
    private var contentInset: EdgeInsets {
        family == .systemSmall
            ? EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)
            : EdgeInsets(top: 15, leading: 18, bottom: 15, trailing: 18)
    }

    var body: some View {
        content
            .padding(contentInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .widgetDevBadge()
            .containerBackground(VikuColor.Surface.page, for: .widget)
            .widgetURL(destination)
    }

    private var destination: URL? {
        switch entry.state {
        case let .content(content):
            widgetConnectionURL(destination: "today", accountID: content.accountID)
        case .accountRemoved:
            nil
        default:
            widgetConnectionURL(destination: "today", accountID: nil)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch entry.state {
        case .notConnected:
            WidgetMessage(
                systemImage: "link.circle",
                title: String(localized: "Not connected", bundle: .module),
                message: String(localized: "Open Viku to add your instance.", bundle: .module),
            )
        case .accountRemoved:
            WidgetMessage(
                systemImage: "link.circle",
                title: String(localized: "Connection removed", bundle: .module),
                message: String(localized: "Choose another connection in Edit Widget.", bundle: .module),
            )
        case .needsAuth:
            WidgetMessage(
                systemImage: "lock.circle",
                title: String(localized: "Sign in again", bundle: .module),
                message: String(
                    localized: "Your token was rejected. Re-add the connection in Settings.",
                    bundle: .module,
                ),
            )
        case .unavailable:
            WidgetMessage(
                systemImage: "wifi.slash",
                title: String(localized: "Couldn't refresh", bundle: .module),
                message: String(localized: "No connection and nothing saved yet.", bundle: .module),
            )
        case let .content(content):
            loadedContent(content)
        }
    }

    @ViewBuilder
    private func loadedContent(_ content: TodayWidgetContent) -> some View {
        switch family {
        case .systemSmall:
            TodaySmallView(content: content)
        case .systemMedium:
            TodayListView(content: content, rowLimit: 3)
        default:
            TodayListView(content: content, rowLimit: VikuWidgetConfig.taskLimit)
        }
    }
}

// MARK: - Small

private struct TodaySmallView: View {
    let content: TodayWidgetContent

    var body: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.xxs) {
            TodayWidgetHeader(content: content)

            Spacer(minLength: 0)

            HStack(alignment: .firstTextBaseline, spacing: VikuSpacing.xxs) {
                Text(verbatim: "\(content.pendingCount)")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.primary)
                Text(pendingWord)
                    .font(VikuFont.caption)
                    .foregroundStyle(VikuColor.textSecondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(content.pendingCount) pending tasks", bundle: .module))

            Text(pendingBreakdown)
                .font(VikuFont.caption2)
                .foregroundStyle(VikuColor.textSecondary)
        }
    }

    /// The count renders in its own bold `Text` above, so this only needs the
    /// trailing word ("pending", localized with singular/plural agreement). The plural variable needs the count
    /// embedded to pick the right form, so it's resolved as one phrase and
    /// the leading digits are dropped rather than duplicating the number.
    private var pendingWord: String {
        let phrase = String(localized: "\(content.pendingCount) pending", bundle: .module)
        guard let spaceIndex = phrase.firstIndex(of: " ") else { return phrase }
        return String(phrase[phrase.index(after: spaceIndex)...])
    }

    private var pendingBreakdown: String {
        if content.overdueCount > 0 {
            return String(
                localized: "\(content.overdueCount) overdue · \(content.todayCount) today",
                bundle: .module,
            )
        }
        return String(
            localized: "\(content.todayCount) today · \(content.upcomingCount) upcoming",
            bundle: .module,
        )
    }
}

// MARK: - Medium / Large

private struct TodayListView: View {
    let content: TodayWidgetContent
    let rowLimit: Int

    private var rows: [TodayWidgetTask] {
        Array(content.tasks.prefix(rowLimit))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.xs) {
            TodayWidgetHeader(content: content)

            if rows.isEmpty {
                Spacer(minLength: 0)
                Text("Nothing due. Enjoy it.", bundle: .module)
                    .font(VikuFont.caption)
                    .foregroundStyle(VikuColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer(minLength: 0)
            } else {
                VStack(spacing: VikuSpacing.xs) {
                    ForEach(rows) { task in
                        TodayWidgetRow(task: task, accountID: content.accountID)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

private struct TodayWidgetRow: View {
    let task: TodayWidgetTask
    let accountID: String

    private var projectColor: Color {
        Color(vikuHex: task.projectColorHex) ?? VikuColor.brandPrimary
    }

    var body: some View {
        HStack(spacing: VikuSpacing.xs + VikuSpacing.xxs) {
            toggle

            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: task.title)
                    .font(VikuFont.caption)
                    .fontWeight(.medium)
                    .strikethrough(task.isDone)
                    .foregroundStyle(task.isDone ? VikuColor.textTertiary : Color.primary)
                    .lineLimit(1)

                HStack(spacing: VikuSpacing.xs) {
                    if !task.projectName.isEmpty {
                        Circle().fill(projectColor).frame(width: 4, height: 4)
                        Text(verbatim: task.projectName)
                            .foregroundStyle(VikuColor.textSecondary)
                    }
                    if let due = dueLabel {
                        Text(verbatim: "· \(due)")
                            .foregroundStyle(
                                task.bucket == .overdue ? VikuColor.Semantic.dangerText : VikuColor.textSecondary,
                            )
                    }
                }
                .font(VikuFont.caption2)
                .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
    }

    private var toggle: some View {
        WidgetTaskToggle(
            taskID: task.id, accountID: accountID, title: task.title,
            isDone: task.isDone, color: projectColor,
        )
    }

    private var dueLabel: String? {
        guard let dueDate = task.dueDate else { return nil }
        switch task.bucket {
        case .overdue: return String(localized: "Overdue", bundle: .module)
        case .today: return String(localized: "Today", bundle: .module)
        case .upcoming:
            return DueDateFormatter.compact(dueDate)
        }
    }
}

// MARK: - Shared pieces

private struct TodayWidgetHeader: View {
    @Environment(\.widgetFamily) private var family
    let content: TodayWidgetContent

    var body: some View {
        HStack(spacing: VikuSpacing.xs) {
            Text("Today", bundle: .module)
                .font(VikuFont.footnote)
                .fontWeight(.semibold)
                .textCase(.uppercase)
                .kerning(0.4)
                .foregroundStyle(VikuColor.textSecondary)
            if content.showsConnectionName, !content.accountName.isEmpty {
                Text(verbatim: content.accountName)
                    .font(VikuFont.caption2)
                    .foregroundStyle(VikuColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if content.hasPendingChanges {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(VikuFont.caption2)
                    .foregroundStyle(VikuColor.textTertiary)
                    .accessibilityLabel(Text("Changes pending sync", bundle: .module))
            } else if content.isStale {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(VikuColor.textTertiary)
                    .accessibilityLabel(Text("Showing saved data", bundle: .module))
            }
            quickAddButton
        }
    }

    @ViewBuilder
    private var quickAddButton: some View {
        if family == .systemSmall {
            // `Link` only claims one tap target per `.systemSmall` widget,
            // already spoken for by `.widgetURL` on the whole card. An
            // App Intent-backed `Button` opens its own tap region instead, so
            // it works here too — and with the extra room this size has, the
            // glyph can afford to be bigger than the `Link` version below.
            #if os(iOS)
            Button(intent: QuickAddControlIntent(accountID: UUID(uuidString: content.accountID))) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(VikuColor.brandPrimary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Add task", bundle: .module))
            #endif
        } else if let url = quickAddURL {
            Link(destination: url) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(VikuColor.brandPrimary)
            }
            .accessibilityLabel(Text("Add task", bundle: .module))
        }
    }

    private var quickAddURL: URL? {
        widgetConnectionURL(destination: "quick-add", accountID: content.accountID)
    }
}

struct WidgetMessage: View {
    let systemImage: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: VikuSpacing.xs) {
            Image(systemName: systemImage)
                .font(.system(size: 18))
                .foregroundStyle(VikuColor.textTertiary)
            Text(verbatim: title)
                .font(VikuFont.caption)
                .fontWeight(.semibold)
            Text(verbatim: message)
                .font(VikuFont.caption2)
                .foregroundStyle(VikuColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
#endif
