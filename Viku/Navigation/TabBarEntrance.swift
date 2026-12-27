import SwiftUI
import UIKit
import VikuDesignSystem

/// Slides the system tab bar up into place when the app takes over from
/// onboarding.
///
/// `toolbarVisibility` builds the bar at the moment it shows it, which drops
/// frames in the middle of the arrival and gives it no entrance. This keeps the
/// bar mounted, so the layout under it never moves, and only animates how it
/// is drawn. Without a tab bar to find, it does nothing.
struct TabBarEntrance: View {
    @Environment(AppArrival.self) private var arrival: AppArrival?

    var body: some View {
        TabBarAnchor(isShown: arrival.showsBars)
    }
}

/// Brings a control that floats over the tab bar in along with it.
struct ArrivesWithTabBar: ViewModifier {
    @Environment(AppArrival.self) private var arrival: AppArrival?

    func body(content: Content) -> some View {
        content
            .offset(y: arrival.showsBars ? 0 : VikuSpacing.xxl)
            .opacity(arrival.showsBars ? 1 : 0)
    }
}

private extension AppArrival? {
    @MainActor var showsBars: Bool {
        (self?.phase ?? .complete) == .complete
    }
}

private struct TabBarAnchor: UIViewRepresentable {
    let isShown: Bool

    func makeUIView(context _: Context) -> AnchorView {
        let view = AnchorView()
        view.isShown = isShown
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: AnchorView, context _: Context) {
        guard view.isShown != isShown else { return }
        view.isShown = isShown
        view.apply(animated: isShown)
    }

    final class AnchorView: UIView {
        var isShown = true

        override func didMoveToWindow() {
            super.didMoveToWindow()
            // A regular launch never touches the bar.
            if window != nil, !isShown {
                apply(animated: false)
            }
        }

        func apply(animated: Bool) {
            guard let tabBar else { return }
            let changes = { [isShown] in
                tabBar.alpha = isShown ? 1 : 0
                tabBar.transform = isShown ? .identity : CGAffineTransform(translationX: 0, y: VikuSpacing.xxl)
            }
            if animated {
                UIView.animate(springDuration: 0.45, bounce: 0.15, animations: changes)
            } else {
                changes()
            }
        }

        private var tabBar: UITabBar? {
            var responder: UIResponder? = self
            while let current = responder {
                if let controller = current as? UIViewController, let tabs = controller.tabBarController {
                    return tabs.tabBar
                }
                responder = current.next
            }
            return nil
        }
    }
}
