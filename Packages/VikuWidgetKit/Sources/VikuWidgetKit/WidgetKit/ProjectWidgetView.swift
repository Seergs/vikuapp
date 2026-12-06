#if os(iOS)
import SwiftUI
import VikuDesignSystem
import WidgetKit

struct ProjectWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @ScaledMetric(relativeTo: .caption) private var scaledRowHeight = VikuSpacing.md
    let entry: ProjectWidgetEntry

    var body: some View {
        content
            .padding(VikuSpacing.md)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .widgetDevBadge()
            .containerBackground(VikuColor.Surface.page, for: .widget)
            .widgetURL(destination)
    }

    private var destination: URL? {
        guard case let .content(content) = entry.state else { return nil }
        return content.selection.flatMap(projectURL)
    }

    @ViewBuilder
    private var content: some View {
        switch entry.state {
        case let .content(content):
            projectList(content)
        case .selectProject:
            message("folder", title: "Choose a project", detail: "Touch and hold, then tap Edit Widget.")
        case .accountRemoved:
            message("link.circle", title: "Connection removed", detail: "Edit the widget to choose another project.")
        case .projectUnavailable:
            message(
                "folder.badge.questionmark", title: "Project unavailable",
                detail: "Edit the widget to choose another project.",
            )
        case .waitingForSync:
            message(
                "arrow.triangle.2.circlepath", title: "Waiting for sync", detail: "Open Viku to sync your projects.",
            )
        case .needsAuth:
            message("lock.circle", title: "Sign in again", detail: "Open Viku to reconnect your account.")
        case .unavailable:
            message("wifi.slash", title: "Couldn't refresh", detail: "Open Viku to sync your projects.")
        }
    }

    private func message(_ symbol: String, title: String.LocalizationValue, detail: String.LocalizationValue) -> some View {
        WidgetMessage(
            systemImage: symbol,
            title: String(localized: title, bundle: .module),
            message: String(localized: detail, bundle: .module),
        )
    }

    private func projectList(_ content: ProjectWidgetContent) -> some View {
        let color = Color(vikuHex: content.colorHex) ?? VikuColor.brandPrimary
        return VStack(alignment: .leading, spacing: VikuSpacing.sm) {
            header(content, color: color)
            if content.tasks.isEmpty {
                Text("No pending tasks in this project.", bundle: .module)
                    .font(VikuFont.caption)
                    .foregroundStyle(VikuColor.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geometry in
                    let rowHeight = max(VikuSpacing.md, scaledRowHeight)
                    let spacing = VikuSpacing.sm
                    // A row needs spacing before it only when it follows another row.
                    let slots = Int((geometry.size.height + spacing) / (rowHeight + spacing))
                    let fittingRows = content.rowsThatFit(in: slots)
                    let rowCount = family == .systemMedium ? min(3, fittingRows) : fittingRows
                    taskList(content, rowCount: rowCount, rowHeight: rowHeight, color: color)
                }
            }
        }
    }

    private func header(_ content: ProjectWidgetContent, color: Color) -> some View {
        HStack(spacing: VikuSpacing.sm) {
            Image(systemName: "folder.fill")
                .foregroundStyle(color)
                .accessibilityHidden(true)
            HStack(spacing: VikuSpacing.xs) {
                Text(verbatim: content.title)
                    .font(VikuFont.footnote)
                    .fontWeight(.semibold)
                if let connectionName = content.connectionName {
                    Text(verbatim: "· \(connectionName)")
                        .foregroundStyle(VikuColor.textSecondary)
                }
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if content.hasPendingChanges {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .accessibilityLabel(Text("Changes pending sync", bundle: .module))
            } else if content.isStale {
                Image(systemName: "clock.arrow.circlepath")
                    .accessibilityLabel(Text("Showing saved data", bundle: .module))
            }
            if let selection = content.selection, let url = quickAddURL(selection) {
                Link(destination: url) {
                    Image(systemName: "plus.circle.fill")
                        .font(VikuFont.body)
                        .foregroundStyle(VikuColor.brandPrimary)
                }
                .accessibilityLabel(Text("Add task", bundle: .module))
            }
        }
        .font(VikuFont.caption)
        .foregroundStyle(VikuColor.textSecondary)
    }

    private func taskList(
        _ content: ProjectWidgetContent, rowCount: Int, rowHeight: CGFloat, color: Color,
    ) -> some View {
        VStack(alignment: .leading, spacing: VikuSpacing.sm) {
            ForEach(content.tasks.prefix(rowCount)) { task in
                HStack(spacing: VikuSpacing.sm) {
                    if let selection = content.selection {
                        WidgetTaskToggle(
                            taskID: task.id, accountID: selection.accountID.uuidString,
                            sourceKind: VikuWidgetConfig.projectWidgetKind, title: task.title,
                            isDone: false, color: color,
                        )
                    } else {
                        Image(systemName: "circle").foregroundStyle(color)
                    }
                    Text(verbatim: task.title)
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let dueDate = task.dueDate {
                        HStack(spacing: VikuSpacing.xxs) {
                            if task.isOverdue {
                                Image(systemName: "exclamationmark.circle")
                                    .imageScale(.small)
                                    .accessibilityLabel(Text("Overdue", bundle: .module))
                            }
                            Text(verbatim: DueDateFormatter.compact(dueDate, relativeTo: entry.date))
                                .lineLimit(1)
                        }
                        .font(VikuFont.caption2)
                        .foregroundStyle(task.isOverdue ? VikuColor.Semantic.dangerText : VikuColor.textSecondary)
                        .fixedSize(horizontal: true, vertical: false)
                        .layoutPriority(1)
                        .accessibilityElement(children: .combine)
                    }
                }
                .font(VikuFont.caption)
                .frame(height: rowHeight)
            }
            if rowCount == 0 {
                Text("\(content.pendingCount) pending tasks", bundle: .module)
                    .font(VikuFont.caption)
                    .foregroundStyle(VikuColor.textSecondary)
                    .lineLimit(1)
            } else if content.pendingCount > rowCount {
                Text("+\(content.pendingCount - rowCount) more", bundle: .module)
                    .font(VikuFont.caption2)
                    .foregroundStyle(VikuColor.textSecondary)
                    .lineLimit(1)
                    .frame(height: rowHeight)
            }
        }
    }

    private func projectURL(_ selection: ProjectWidgetSelection) -> URL? {
        URL(string: "\(VikuWidgetConfig.urlScheme)://project?project=\(selection.projectID)&account=\(selection.accountID)")
    }

    private func quickAddURL(_ selection: ProjectWidgetSelection) -> URL? {
        URL(string: "\(VikuWidgetConfig.urlScheme)://quick-add?project=\(selection.projectID)&account=\(selection.accountID)")
    }
}
#endif
