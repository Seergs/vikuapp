import SwiftUI

#if os(iOS)
import UIKit
#endif

extension View {
    func onboardingAutofocus(when enabled: Bool = true, action: @escaping @MainActor () -> Void) -> some View {
        #if os(iOS)
        background {
            OnboardingAppearanceObserver(action: enabled ? action : nil)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        #else
        task(id: enabled) {
            if enabled {
                action()
            }
        }
        #endif
    }
}

#if os(iOS)
private struct OnboardingAppearanceObserver: UIViewControllerRepresentable {
    let action: (@MainActor () -> Void)?

    func makeUIViewController(context _: Context) -> ObserverController {
        ObserverController()
    }

    func updateUIViewController(_ controller: ObserverController, context _: Context) {
        controller.setFocusAction(action)
    }

    final class ObserverController: UIViewController {
        private var focusAction: (@MainActor () -> Void)?
        private var isVisible = false
        private var focusTask: Task<Void, Never>?

        override func loadView() {
            view = UIView()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            isVisible = true
            let focusesAfterTransition = transitionCoordinator?.animate(
                alongsideTransition: nil,
                completion: { [weak self] context in
                    if !context.isCancelled {
                        self?.requestFocus()
                    }
                },
            ) ?? false
            if !focusesAfterTransition {
                requestFocus()
            }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            isVisible = false
            focusTask?.cancel()
        }

        func setFocusAction(_ action: (@MainActor () -> Void)?) {
            let wasEnabled = focusAction != nil
            focusAction = action
            // Switching to a different sign-in method can enable autofocus on an already visible screen.
            if isVisible, !wasEnabled, action != nil {
                requestFocus()
            }
        }

        private func requestFocus() {
            guard isVisible, focusAction != nil else { return }
            focusTask?.cancel()
            // Invoke SwiftUI focus outside UIViewControllerRepresentable's update.
            focusTask = Task { @MainActor [weak self] in
                guard let self, !Task.isCancelled, isVisible, viewIfLoaded?.window != nil else { return }
                focusAction?()
            }
        }
    }
}
#endif
