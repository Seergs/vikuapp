import SwiftUI
import VikuDesignSystem

/// A circular profile image with initials as the local fallback.
public struct AccountAvatarView: View {
    let userDisplayName: String?
    let avatar: CGImage?

    @Environment(\.vikuPalette) private var palette
    let style: Style

    public init(userDisplayName: String?, avatar: CGImage?, style: Style = .compact) {
        self.userDisplayName = userDisplayName
        self.avatar = avatar
        self.style = style
    }

    public enum Style {
        case tab
        case switcher
        case compact
        case header
        case neutral
    }

    private var size: CGFloat {
        switch style {
        case .tab: VikuImageSize.profileTabAvatarSide
        case .switcher: VikuImageSize.settingsRowIconSide + VikuSpacing.xs
        case .header: VikuSpacing.xxl + VikuSpacing.lg
        case .compact, .neutral: VikuImageSize.settingsRowIconSide
        }
    }

    private var initialsColor: Color {
        style == .neutral ? VikuPalette.standard.textSecondary : palette.brandForeground
    }

    public var body: some View {
        Circle()
            .fill(style == .neutral ? VikuPalette.standard.fieldBackground : palette.brand)
            .frame(width: size, height: size)
            .overlay {
                if let avatar {
                    Image(decorative: avatar, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size, height: size)
                        .clipShape(Circle())
                } else {
                    Text(verbatim: initials)
                        .font(style == .header ? VikuFont.title.bold() : VikuFont.footnote.weight(.semibold))
                        .foregroundStyle(initialsColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
            }
            .accessibilityHidden(true)
    }

    private var initials: String {
        guard let userDisplayName else { return "?" }
        let words = userDisplayName.split(separator: " ").filter { !$0.isEmpty }
        switch words.count {
        case 0:
            return "?"
        case 1:
            return String(words[0].prefix(2)).uppercased()
        default:
            let first = words[0].first.map(String.init) ?? ""
            let second = words[1].first.map(String.init) ?? ""
            return (first + second).uppercased()
        }
    }
}
