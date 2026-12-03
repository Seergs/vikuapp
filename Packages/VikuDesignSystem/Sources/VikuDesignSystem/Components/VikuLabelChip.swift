import SwiftUI
import VikunjaCore

/// The colored pill shown wherever a task's label appears (list rows, task
/// detail): title tinted and softly backed by the label's color, muted via
/// `Color.init?(vikuMutedHex:)` rather than the raw backend hex, so an
/// arbitrary saturation from Vikunja's own web client doesn't read as a
/// saturated block. One shared component so every screen renders labels
/// identically (previously duplicated between `VikuTaskRow` and
/// `Features/Tasks`' task detail sections).
public struct VikuLabelChip: View {
    /// `compact` fits dense list rows; `regular` gives the chip a little more
    /// room where labels are the focus, such as task details.
    public enum Size: Sendable {
        case compact
        case regular
    }

    let label: VikunjaCore.Label
    let size: Size

    @Environment(\.vikuPalette) private var palette

    public init(label: VikunjaCore.Label, size: Size = .compact) {
        self.label = label
        self.size = size
    }

    private var horizontalPadding: CGFloat {
        switch size {
        case .compact: VikuSpacing.sm + VikuSpacing.xxs
        case .regular: VikuSpacing.sm + VikuSpacing.xs
        }
    }

    private var verticalPadding: CGFloat {
        switch size {
        case .compact: VikuSpacing.xxs
        case .regular: VikuSpacing.xs
        }
    }

    private var color: Color {
        Color(vikuMutedHex: label.hexColor) ?? palette.textSecondary
    }

    public var body: some View {
        Text(label.title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}
