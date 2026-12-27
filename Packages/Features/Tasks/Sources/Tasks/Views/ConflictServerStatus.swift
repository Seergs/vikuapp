import SwiftUI
import VikuDesignSystem

/// Whether the server version shown in a conflict is the latest one.
enum ConflictServerCheck: Equatable {
    case checking
    case current
    case offline
    case failed
}

struct ConflictServerStatus: View {
    let check: ConflictServerCheck
    /// Whether the check has run long enough to show its spinner.
    let showsProgress: Bool

    @Environment(\.vikuPalette) private var palette

    var body: some View {
        switch check {
        case .checking:
            if showsProgress {
                HStack(spacing: VikuSpacing.sm) {
                    ProgressView()
                    Text("Checking the server…", bundle: .module)
                        .font(VikuFont.footnote)
                        .foregroundStyle(palette.textSecondary)
                }
            }
        case .current:
            EmptyView()
        case .offline:
            note("wifi.slash", Text("You're offline. Showing the last known server version.", bundle: .module))
        case .failed:
            note(
                "exclamationmark.icloud",
                Text("Couldn't check the server. Showing the last known server version.", bundle: .module),
            )
        }
    }

    private func note(_ systemImage: String, _ text: Text) -> some View {
        Label { text } icon: { Image(systemName: systemImage) }
            .font(VikuFont.footnote)
            .foregroundStyle(palette.textSecondary)
    }
}
