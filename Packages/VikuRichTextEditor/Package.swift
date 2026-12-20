// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VikuRichTextEditor",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "VikuRichTextEditor", targets: ["VikuRichTextEditor"]),
    ],
    dependencies: [
        .package(path: "../VikuDesignSystem"),
        .package(path: "../VikunjaCore"),
    ],
    targets: [
        .target(
            name: "VikuRichTextEditor",
            dependencies: ["VikuDesignSystem", "VikunjaCore"],
            resources: [.copy("Resources/Editor"), .process("Resources/Localizable.xcstrings")],
        ),
        .testTarget(
            name: "VikuRichTextEditorTests",
            dependencies: ["VikuRichTextEditor", "VikuDesignSystem", "VikunjaCore"],
        ),
    ],
)
