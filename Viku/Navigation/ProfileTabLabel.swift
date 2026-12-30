import Settings
import SwiftUI
import UIKit
import VikuDesignSystem

struct ProfileTabLabel: View {
    let displayName: String
    let avatar: CGImage?

    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.vikuPalette) private var palette

    var body: some View {
        Label {
            Text(verbatim: AppTab.settings.title)
        } icon: {
            if let icon {
                Image(uiImage: icon)
                    .renderingMode(.original)
            } else {
                Image(systemName: AppTab.settings.systemImage)
            }
        }
    }

    private var icon: UIImage? {
        let content = AccountAvatarView(
            userDisplayName: displayName,
            avatar: avatar,
            style: .tab,
        )
        .padding(VikuSpacing.xxs)
        .overlay {
            Circle().strokeBorder(palette.brand, lineWidth: VikuSpacing.xxs / 2)
        }
        .environment(\.vikuPalette, palette)
        .environment(\.colorScheme, colorScheme)
        .dynamicTypeSize(.medium)

        let renderer = ImageRenderer(content: content)
        renderer.scale = displayScale
        return renderer.uiImage?.withRenderingMode(.alwaysOriginal)
    }
}
