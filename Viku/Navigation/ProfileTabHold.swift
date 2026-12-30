import SwiftUI
import UIKit

/// Adds a shortcut to the native bar while leaving tab selection with SwiftUI.
struct ProfileTabHold: UIViewRepresentable {
    static let tabIdentifier = "tab.profile"
    let onHold: () -> Void

    func makeUIView(context _: Context) -> AnchorView {
        let view = AnchorView()
        view.isUserInteractionEnabled = false
        view.onHold = onHold
        return view
    }

    func updateUIView(_ view: AnchorView, context _: Context) {
        view.onHold = onHold
    }

    static func dismantleUIView(_ view: AnchorView, coordinator _: Void) {
        view.detach()
    }

    final class AnchorView: UIView, UIGestureRecognizerDelegate {
        var onHold: (() -> Void)?
        private lazy var hold = UILongPressGestureRecognizer(target: self, action: #selector(openSwitcher))

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard hold.view !== window else { return }
            detach()
            guard let window else { return }

            // The native tab bar can be replaced when an account switch
            // remounts the shell. Resolve the bar from the touch each time.
            hold.delegate = self
            hold.delaysTouchesBegan = true
            window.addGestureRecognizer(hold)
        }

        func detach() {
            hold.view?.removeGestureRecognizer(hold)
        }

        private func tabBar(containing view: UIView?) -> UITabBar? {
            var view = view
            while let target = view {
                if let bar = target as? UITabBar {
                    return bar
                }
                view = target.superview
            }
            return nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let bar = tabBar(containing: touch.view) else { return false }
            var view = touch.view
            while let target = view, target !== bar {
                if target.accessibilityIdentifier == ProfileTabHold.tabIdentifier {
                    return true
                }
                // UIKit may leave its tab accessibility elements unpopulated
                // until assistive technology or a UI test requests them.
                if target is UIControl, containsProfileTitle(target) {
                    return true
                }
                view = target.superview
            }
            return false
        }

        private func containsProfileTitle(_ view: UIView) -> Bool {
            let title = AppTab.settings.title
            return view.accessibilityIdentifier == ProfileTabHold.tabIdentifier
                || view.accessibilityLabel == title
                || (view as? UIButton)?.currentTitle == title
                || (view as? UILabel)?.text == title
                || view.subviews.contains(where: containsProfileTitle)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer,
        ) -> Bool {
            // UIKit's tab interaction waits for the shortcut to resolve on Profile touches.
            tabBar(containing: otherGestureRecognizer.view) != nil
        }

        @objc private func openSwitcher(_ gesture: UILongPressGestureRecognizer) {
            if gesture.state == .began {
                onHold?()
            }
        }
    }
}
