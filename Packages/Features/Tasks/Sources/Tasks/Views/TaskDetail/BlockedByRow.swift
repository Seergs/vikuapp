import SwiftUI
import VikuDesignSystem
import VikunjaCore

/// Tells what a blocked task is waiting on. A single pending dependency is
/// named and opens on tap; several are summarized as a count, since the
/// Relations section below already lists them.
struct BlockedByRow: View {
    enum Content: Equatable {
        case task(TaskRelation)
        case count(pending: Int, total: Int)

        /// `nil` when nothing blocks the task.
        init?(dependencies: [TaskRelation]) {
            let pending = dependencies.filter { !$0.isDone }
            guard let first = pending.first else { return nil }
            self = pending.count == 1 ? .task(first) : .count(pending: pending.count, total: dependencies.count)
        }
    }

    let content: Content
    let onOpen: (TaskRelation) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.vikuPalette) private var palette

    var body: some View {
        switch content {
        case let .task(relation):
            Button { onOpen(relation) } label: {
                row(showsChevron: true) { Text(verbatim: relation.title) }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("taskDetail.blockedBy")
        case let .count(pending, total):
            row(showsChevron: false) { Text("\(pending) of \(total) tasks", bundle: .module) }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("taskDetail.blockedBy")
        }
    }

    private func row(showsChevron: Bool, @ViewBuilder detail: () -> Text) -> some View {
        let isAccessibilitySize = dynamicTypeSize.isAccessibilitySize
        let layout = isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: VikuSpacing.xxs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: VikuSpacing.xs))
        return HStack(spacing: VikuSpacing.sm) {
            Image(systemName: "lock.fill")
                .font(VikuFont.caption.weight(.semibold))
                .foregroundStyle(VikuColor.blocked)
                .accessibilityHidden(true)
            layout {
                Text("Blocked by", bundle: .module)
                    .foregroundStyle(VikuColor.blocked)
                    .fixedSize()
                detail()
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(isAccessibilitySize ? 3 : 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsChevron {
                Image(systemName: "chevron.forward")
                    .font(VikuFont.caption.weight(.semibold))
                    .imageScale(.small)
                    .foregroundStyle(palette.textTertiary)
                    .accessibilityHidden(true)
            }
        }
        .font(VikuFont.subheadline.weight(.semibold))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

#Preview {
    VStack {
        BlockedByRow(content: .task(TaskRelation(id: 2, title: "Sign the contract", projectID: 1))) { _ in }
        BlockedByRow(content: .count(pending: 2, total: 3)) { _ in }
    }
    .padding()
}
