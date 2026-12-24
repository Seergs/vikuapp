import SwiftUI
import VikunjaCore

/// Color tokens. Values that originate as `oklch(...)` in the design source are
/// pre-converted to sRGB hex once here, rather than converting at runtime.
///
/// Most of these used to be the app's only color tokens, forwarding to
/// `VikuPalette.standard` as deprecated aliases while every call site
/// migrated to `@Environment(\.vikuPalette)`. That migration is done for the
/// app target and every feature module. What's left here is intentionally
/// static:
///
/// - `brandPrimary`, `Surface.page`, `textSecondary`, `textTertiary` and
///   `Semantic.dangerText`: read by `VikuWidgetKit`, which runs in a separate
///   process and has no access to the app's `Environment`. They stay pinned
///   to `.standard` until widgets read the active theme from the shared App
///   Group (deferred, see `docs/THEMING.md` phase F5).
/// - `Priority.*` and `SwatchPalette.*`: never depended on the theme in the
///   first place.
public enum VikuColor {
    /// Subtle elevation for bars above scrolling content. Stays dark in every theme.
    public static let barShadow = Color.black.opacity(0.12)

    /// Dims the rest of a screen while one element has the person's focus.
    /// Darkens in every theme and appearance.
    public static let focusScrim = Color.black.opacity(0.4)

    /// Background behind highlighted (`<mark>`) rich text. A marker yellow
    /// reads as "highlighted" in every theme, so it only follows light and
    /// dark appearance; the text keeps its own color on top.
    public static let textHighlight = Color.platformAppearance(light: 0xFFE680, dark: 0x6B5A12)

    /// Kept for `VikuWidgetKit`, see the type's doc comment.
    public static let brandPrimary = VikuPalette.standard.brand

    /// The banner that tells a person a task has another version on the
    /// server. Amber reads as "needs attention" in every theme, so these only
    /// change between light and dark appearance.
    public enum ConflictBanner {
        public static let background = Color.platformAppearance(light: 0xFCEDE3, dark: 0x090200)
        public static let border = Color.platformAppearance(light: 0xDA720D, dark: 0xDA720D, alpha: 0.3)
        public static let icon = Semantic.warningText
        public static let title = Color.platformAppearance(light: 0x402712, dark: 0xF6D9B2)
        public static let message = Color.platformAppearance(light: 0x6D523B, dark: 0xC6AC8F)
        public static let actionGradient = LinearGradient(
            colors: [Color(hex: 0xE18528), Color(hex: 0xCE6400)], startPoint: .top, endPoint: .bottom,
        )
        public static let actionText = Color.white
    }

    /// Marks a task as waiting on others. Amber in every theme, like `ConflictBanner`.
    public static let blocked = Color.platformAppearance(light: 0xB45600, dark: 0xECA851)

    public enum Priority {
        public static let urgent = Color(hex: 0xDF202E)
        public static let high = Color(hex: 0xE85E00)
        /// Kept as its own literal (matches `brandPrimary` today) so a future brand
        /// color change doesn't silently change this token too.
        public static let medium = Color(hex: 0x196AFF)
        public static let low = Color(hex: 0x79818D)

        /// The dot color for a task's priority, or `nil` when unset (no dot is
        /// drawn in that case). Single source for the priority-to-color mapping
        /// every compact task row needs.
        public static func dot(for priority: VikunjaTask.Priority) -> Color? {
            switch priority {
            case .unset: nil
            case .low: low
            case .medium: medium
            case .high: high
            case .urgent, .doNow: urgent
            }
        }
    }

    /// The page canvas behind grouped/carded content. Kept for
    /// `VikuWidgetKit`, see this type's doc comment.
    public enum Surface {
        public static let page = VikuPalette.standard.pageBackground
        public static let lightInput = Color.white
    }

    /// Darker, more legible than the system `.secondary`/`.tertiary` text
    /// styles, matches the design source's own gray scale. Adapts to
    /// light/dark automatically, see `Color+Platform.swift`. Kept for
    /// `VikuWidgetKit`, see this type's doc comment.
    public static let textOnBrand = VikuPalette.standard.brandForeground
    public static let textSecondary = VikuPalette.standard.textSecondary
    public static let textTertiary = VikuPalette.standard.textTertiary

    /// Marks a pseudo-project's *kind* (Favorites, a saved filter) rather than
    /// anything the user picked, so — like `VikuSavedFilterBadge`'s own
    /// tint — these stay fixed regardless of the active `vikuPalette`.
    public enum ProjectBadge {
        public static let favorite = Color(hex: 0xC2872F)
        public static let filter = Color(hex: 0x0A5FD6)

        /// `.project` has no badge color of its own — a real project draws
        /// its hex-color swatch instead — so this returns `.clear` for it
        /// rather than being called at all.
        public static func tint(for kind: ProjectKind) -> Color {
            switch kind {
            case .favorites: favorite
            case .savedFilter: filter
            case .project: .clear
            }
        }
    }

    /// Preset swatches offered when picking a color for something the user is
    /// creating (a project, ...). Plain hex strings rather than `Color`,
    /// since `Label.hexColor`/`Project.hexColor` round-trip through the API
    /// as a hex string and this is what a "create ..." UI hands back.
    public enum SwatchPalette {
        public static let swatches: [String] = [
            "8B5CF6", "0EA5E9", "22C55E", "F59E0B", "EF4444", "EC4899",
        ]

        /// Preset swatches for creating a *label*: the same hues as
        /// `swatches`, pre-muted to 38%/46% HSL saturation/lightness. These
        /// are stored values: draw them with `Color(vikuMutedHex:)`, like any
        /// label color, so a swatch matches the chip it produces. Keep them
        /// stable so existing labels still match their swatch in the editor.
        /// Pre-muting keeps the *stored* hex already elegant for any other Vikunja
        /// client (web, Android, ...) that draws a label's color at full
        /// saturation. Kept separate from `swatches` since project colors
        /// aren't muted.
        public static let labelSwatches: [String] = [
            "6449A2", "4986A2", "49A26A", "A28149", "A24949", "A24975",
        ]
    }

    /// Status color for inline feedback. Kept for `VikuWidgetKit`'s "Overdue"
    /// label, see this type's doc comment. Adapts to a brighter red in dark
    /// mode (see `Color+Platform.swift`) so it stays legible there.
    public enum Semantic {
        public static let dangerText = VikuPalette.standard.semanticDangerText
        public static let warningText = Color.platformAppearance(light: 0xB45600, dark: 0xECA851)
        public static let successBadge = Color(hex: 0x15945A)
        public static let successBadgeForeground = Color.white
    }

    /// A small, theme-independent set of decorative accent colors that
    /// authored content can pick per item (e.g. each "What's New" feature
    /// row's icon) — fixed regardless of the active `vikuPalette`, same
    /// reasoning as `ProjectBadge`: these mark a choice the content itself
    /// made, not something that should re-theme with the user's appearance.
    public enum AccentTint: String, Sendable, CaseIterable {
        case blue
        case purple
        case red
        case teal
        case green
        case amber

        public var color: Color {
            switch self {
            case .blue: Color(hex: 0x196AFF)
            case .purple: Color(hex: 0x8B5CF6)
            case .red: Color(hex: 0xEF4444)
            case .teal: Color(hex: 0x14B8A6)
            case .green: Color(hex: 0x22C55E)
            case .amber: Color(hex: 0xF59E0B)
            }
        }

        /// Resolves a free-form content string (e.g. `WhatsNewFeature.tint`)
        /// to a token, falling back to `.blue` for anything unrecognized —
        /// bundled content can't be hot-fixed, so a typo in it should never
        /// crash or render an invisible/clear tint.
        public static func named(_ rawValue: String) -> AccentTint {
            AccentTint(rawValue: rawValue) ?? .blue
        }
    }
}
