import SwiftUI
import VikuDesignSystem

struct TiptapConfiguration: Equatable {
    let language: String
    let editorLabel: String
    let placeholder: String
    let isEditable: Bool
    let bottomOcclusion: CGFloat
    let brand: Color.Resolved
    let theme: [String: String]

    init(
        palette: VikuPalette,
        environment: EnvironmentValues,
        bodySize: Double,
        headingSize: Double,
        isEditable: Bool = true,
        placeholder: String? = nil,
        bottomOcclusion: CGFloat = 0,
    ) {
        self.isEditable = isEditable
        self.bottomOcclusion = bottomOcclusion
        self.placeholder = placeholder ?? ""
        self.language = Bundle.module.preferredLocalizations.first ?? "en"
        self.editorLabel = String(localized: "Rich text editor", bundle: .module)
        self.brand = palette.brand.resolve(in: environment)

        func cssColor(_ color: Color) -> String {
            let resolved = color.resolve(in: environment)
            return "rgba(\(resolved.red * 255), \(resolved.green * 255), \(resolved.blue * 255), \(resolved.opacity))"
        }

        let codeColors = CodeTokenKind.allCases.compactMap { kind in
            kind.colorOnDark.map { ("code-\(kind.rawValue)", cssColor($0)) }
        }
        self.theme = [
            "page": cssColor(palette.pageBackground), "card": cssColor(palette.cardBackground),
            "text": cssColor(palette.textPrimary), "secondary": cssColor(palette.textSecondary),
            "brand": cssColor(palette.brand), "brand-foreground": cssColor(palette.brandForeground),
            "table-tint": cssColor(VikuPalette.standard.brand),
            "space-xxs": "\(VikuSpacing.xxs)px",
            "space-xs": "\(VikuSpacing.xs)px", "space-sm": "\(VikuSpacing.sm)px",
            "space-md": "\(VikuSpacing.md)px", "space-lg": "\(VikuSpacing.lg)px",
            "radius": "\(VikuRadius.md)px",
            "font-size": "\(bodySize)px", "heading-size": "\(headingSize)px",
        ].merging(codeColors) { current, _ in current }
    }

    var arguments: [String: Any] {
        #if os(iOS)
        let refreshNativeKeyboard = true
        #else
        let refreshNativeKeyboard = false
        #endif
        return [
            "configuration": [
                "language": language, "editorLabel": editorLabel, "theme": theme, "isEditable": isEditable,
                "placeholder": placeholder,
                "bottomOcclusion": bottomOcclusion,
                "refreshNativeKeyboard": refreshNativeKeyboard,
                "imageLabels": [
                    "unavailable": String(localized: "Image unavailable", bundle: .module),
                    "retry": String(localized: "Retry", bundle: .module),
                ],
                "codeLabels": [
                    "copy": String(localized: "Copy", bundle: .module),
                    "copied": String(localized: "Copied", bundle: .module),
                    "failed": String(localized: "Couldn't copy code", bundle: .module),
                    "languages": TiptapCodeLanguage.names,
                ] as [String: Any],
            ],
        ]
    }
}

enum TiptapAssets {
    static var indexURL: URL? {
        Bundle.module.url(forResource: "index", withExtension: "html", subdirectory: "Editor")
    }
}
