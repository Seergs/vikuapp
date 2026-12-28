import SwiftUI
import VikuDesignSystem
import VikunjaCore

// Small building blocks shared across `TaskDetailView`'s sections and sheets.
// Split out of `TaskDetailView.swift` so the screen file stays a shell.

struct ProjectPill: View {
    let project: Project

    @Environment(\.vikuPalette) private var palette

    private var swatchColor: Color {
        Color(vikuHex: project.hexColor) ?? palette.brand
    }

    var body: some View {
        HStack(spacing: VikuSpacing.xs + VikuSpacing.xxs) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(swatchColor)
                .frame(width: 10, height: 10)
            Text(verbatim: project.title)
                .font(VikuFont.footnote)
                .fontWeight(.semibold)
                .foregroundStyle(palette.textSecondary)
        }
    }
}

struct TaskDetailCheckbox: View {
    let isDone: Bool
    let color: Color
    var size: CGFloat = 28

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .strokeBorder(color, lineWidth: 2)
            .background {
                Circle()
                    .fill(color)
                    .scaleEffect(isDone ? 1 : 0.01)
                    .opacity(isDone ? 1 : 0)
                    .animation(fillAnimation, value: isDone)
            }
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.46, weight: .bold))
                    .foregroundStyle(.white)
                    // Uncovers the mark along its stroke, as if it were drawn.
                    .mask {
                        Rectangle()
                            .scaleEffect(x: isDone ? 1 : 0, anchor: .leading)
                    }
                    .opacity(isDone ? 1 : 0)
                    .animation(checkmarkAnimation, value: isDone)
            }
    }

    private var fillAnimation: Animation? {
        guard !reduceMotion else { return nil }
        return isDone ? .spring(duration: 0.35, bounce: 0.35) : .easeOut(duration: 0.2)
    }

    /// Waits for the fill to grow behind it when completing; when reopening it
    /// leaves first.
    private var checkmarkAnimation: Animation? {
        guard !reduceMotion else { return nil }
        return isDone ? .easeOut(duration: 0.25).delay(0.15) : .easeOut(duration: 0.12)
    }
}

struct BlockedBanner: View {
    let waitingOn: Int

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        HStack(spacing: VikuSpacing.sm - VikuSpacing.xxs) {
            Image(systemName: "link")
                .font(.system(size: 11))
                .foregroundStyle(palette.semanticDangerText)
            Text("Blocked · waiting on \(waitingOn) tasks", bundle: .module)
                .font(VikuFont.footnote)
                .fontWeight(.bold)
                .foregroundStyle(palette.semanticDangerText)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, VikuSpacing.md - VikuSpacing.xxs)
        .padding(.vertical, VikuSpacing.sm + VikuSpacing.xxs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            palette.semanticDanger.opacity(0.12),
            in: RoundedRectangle(cornerRadius: VikuRadius.sm, style: .continuous),
        )
    }
}

struct InfoRow: View {
    let systemImage: String
    let iconColor: Color
    let title: String
    let value: String
    var valueColor: Color?
    var showsChevron: Bool = false

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        HStack(spacing: VikuSpacing.sm + VikuSpacing.xxs) {
            Image(systemName: systemImage)
                .font(.system(size: 14))
                .foregroundStyle(iconColor)
                .frame(width: 18)
            Text(verbatim: title)
                .font(VikuFont.subheadline)
                .foregroundStyle(Color.primary)
            Spacer()
            Text(verbatim: value)
                .font(VikuFont.subheadline)
                .fontWeight(.semibold)
                .foregroundStyle(valueColor ?? Color.primary)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.textTertiary)
            }
        }
        .padding(.horizontal, VikuSpacing.md - VikuSpacing.xxs)
        .padding(.vertical, VikuSpacing.sm + VikuSpacing.xs)
        .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: VikuRadius.sm, style: .continuous))
    }
}

struct SectionBlock<Content: View>: View {
    let title: String
    var count: String?
    var trailing: AnyView = .init(EmptyView())
    @ViewBuilder let content: Content

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: VikuSpacing.sm) {
            HStack(spacing: VikuSpacing.xs) {
                Text(verbatim: title)
                    .fontWeight(.bold)
                if let count {
                    Text(verbatim: count)
                        .fontWeight(.regular)
                }
                Spacer(minLength: 0)
                trailing
            }
            .font(VikuFont.footnote)
            .foregroundStyle(palette.textSecondary)
            .textCase(.uppercase)
            .kerning(0.3)

            content
        }
        .padding(.top, VikuSpacing.xl)
    }
}

/// The add or edit action next to a section heading.
struct SectionHeaderButton: View {
    let title: String
    var systemImage = "plus"
    let action: () -> Void

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        Button(action: action) {
            HStack(spacing: VikuSpacing.xxs) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                Text(verbatim: title)
            }
            .foregroundStyle(palette.brand)
        }
        .buttonStyle(.plain)
        .textCase(nil)
    }
}

struct LabelsWrap: View {
    let labels: [VikunjaCore.Label]

    private func accessibilityID(for id: EntityID) -> String {
        switch id {
        case let .remote(id): "taskDetail.label.remote.\(id)"
        case let .local(id): "taskDetail.label.local.\(id.uuidString)"
        }
    }

    var body: some View {
        FlowLayout(spacing: VikuSpacing.sm - VikuSpacing.xxs) {
            ForEach(labels) { label in
                VikuLabelChip(label: label, size: .regular)
                    .accessibilityIdentifier(accessibilityID(for: label.id))
            }
        }
    }
}
