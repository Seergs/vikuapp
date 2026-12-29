import SwiftUI
import VikuDesignSystem
import VikuUI

struct OnboardingServerStatusCard: View {
    let address: URL
    let status: OnboardingServerDiscovery.Status
    let onRetry: () -> Void

    @Environment(\.vikuPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: VikuRadius.md)
        content
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(VikuSpacing.md)
            .background {
                if case .failed = status {
                    VikuAuthFeedbackBackdrop(severity: .error)
                } else {
                    shape.fill(palette.cardBackground)
                        .overlay {
                            if status == .searching, !reduceMotion, scenePhase == .active {
                                sheen.clipShape(shape)
                            }
                        }
                }
            }
            .overlay {
                shape.strokeBorder(palette.textTertiary.opacity(0.22))
                    .allowsHitTesting(false)
            }
    }

    @ViewBuilder
    private var content: some View {
        switch status {
        case .searching:
            row(icon: "magnifyingglass", tint: palette.brand) {
                Text("Looking for Vikunja at \(address.absoluteString)", bundle: .module)
                    .font(VikuFont.subheadline.weight(.semibold))
            }
            .accessibilityElement(children: .combine)
        case let .found(server):
            row(icon: "server.rack", tint: palette.semanticSuccess, hasIconBackground: true) {
                Text("Vikunja found", bundle: .module)
                    .font(VikuFont.subheadline.weight(.semibold))
                Text("Version \(server.info.version)", bundle: .module)
                    .font(VikuFont.footnote)
                    .foregroundStyle(palette.textSecondary)
            }
            .accessibilityElement(children: .combine)
        case let .failed(failure):
            row(icon: icon(for: failure), tint: palette.semanticDangerText) {
                VStack(alignment: .leading, spacing: VikuSpacing.xs) {
                    title(for: failure)
                        .font(VikuFont.subheadline.weight(.semibold))
                    detail(for: failure)
                        .font(VikuFont.footnote)
                        .foregroundStyle(palette.textSecondary)
                }
                .accessibilityElement(children: .combine)

                Button(action: onRetry) {
                    Text("Try again", bundle: .module)
                        .font(VikuFont.subheadline.weight(.semibold))
                        .foregroundStyle(palette.brand)
                        .padding(.vertical, VikuSpacing.sm)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.bottom, -VikuSpacing.sm)
                .accessibilityIdentifier("onboarding.retryServerLookup")
            }
        }
    }

    private func icon(for failure: OnboardingServerDiscovery.Failure) -> String {
        switch failure {
        case .offline: "wifi.slash"
        case .timedOut: "clock"
        case .unreachable, .notVikunja: "exclamationmark.circle"
        case .serverError: "server.rack"
        }
    }

    private func title(for failure: OnboardingServerDiscovery.Failure) -> Text {
        switch failure {
        case .offline: Text("You’re not connected to the internet", bundle: .module)
        case .timedOut: Text("The server took too long to respond", bundle: .module)
        case .unreachable: Text("We couldn’t find Vikunja at that address", bundle: .module)
        case .notVikunja: Text("That address isn’t a Vikunja server", bundle: .module)
        case .serverError: Text("The server isn’t working right now", bundle: .module)
        }
    }

    @ViewBuilder
    private func detail(for failure: OnboardingServerDiscovery.Failure) -> some View {
        switch failure {
        case .offline:
            Text("Check your Wi-Fi or cellular data.", bundle: .module)
        case .timedOut:
            Text("It may be busy, or your iPhone can’t reach it (same network or VPN).", bundle: .module)
        case .unreachable:
            Text(
                "Check the address and make sure your iPhone can reach the server (same network or VPN).",
                bundle: .module,
            )
        case .notVikunja:
            Text("Something responded, but it isn’t Vikunja. Check the address.", bundle: .module)
        case let .serverError(statusCode):
            let code = String(statusCode)
            Text("It responded with error \(code). Try again in a few minutes.", bundle: .module)
        }
    }

    private func row(
        icon: String,
        tint: Color,
        hasIconBackground: Bool = false,
        @ViewBuilder content: () -> some View,
    ) -> some View {
        HStack(alignment: .top, spacing: VikuSpacing.sm) {
            Image(systemName: icon)
                .font(VikuFont.subheadline)
                .foregroundStyle(tint)
                .padding(hasIconBackground ? VikuSpacing.sm : 0)
                .background(
                    hasIconBackground ? tint.opacity(0.15) : .clear,
                    in: RoundedRectangle(cornerRadius: VikuRadius.sm),
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: VikuSpacing.xs, content: content)
        }
    }

    private var sheen: some View {
        GeometryReader { geometry in
            TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                let width = geometry.size.width
                let reflectionWidth = width * 0.55
                let period = 2.2
                let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
                LinearGradient(
                    colors: [.clear, palette.brand.opacity(0.14), .clear],
                    startPoint: .leading,
                    endPoint: .trailing,
                )
                .frame(width: reflectionWidth)
                .offset(x: (width + reflectionWidth) * phase - reflectionWidth)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
