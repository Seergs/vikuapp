import SwiftUI
import UIKit
import VikuNavigation

/// Presents task details above the whole tab shell the way a navigation push
/// looks: the screen slides in from the trailing edge over a parallaxed tab
/// view, and a rightward swipe anywhere dismisses it interactively (cancellable,
/// following the finger). SwiftUI's `fullScreenCover` offers only a vertical
/// transition and no dismissal gesture, and pushing inside the tab stacks
/// makes iOS 26 draw the tab bar over the detail's bottom toolbar during the
/// back swipe.
///
/// `flow` stays the single source of truth: setting it presents, clearing it
/// dismisses, and a dismissal that starts in UIKit (the swipe, or SwiftUI's
/// `dismiss` action inside the detail) reports back through `onDismiss`.
struct TaskDetailPresenter<Content: View>: UIViewControllerRepresentable {
    let flow: TaskDetailPresentation.Flow?
    let onDismiss: () -> Void
    @ViewBuilder let content: (TaskDetailPresentation.Flow) -> Content

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIViewController(context: Context) -> HostController {
        let host = HostController()
        host.onAppear = { [weak coordinator = context.coordinator, weak host] in
            guard let coordinator, let host else { return }
            coordinator.sync(from: host)
        }
        return host
    }

    func updateUIViewController(_ host: HostController, context: Context) {
        let coordinator = context.coordinator
        coordinator.flow = flow
        coordinator.makeContent = content
        coordinator.onDismiss = onDismiss
        coordinator.sync(from: host)
    }

    /// An invisible anchor in the tab shell, used to find the controller to
    /// present from once it's in a window.
    final class HostController: UIViewController {
        var onAppear: (() -> Void)?

        override func loadView() {
            view = UIView()
            view.isUserInteractionEnabled = false
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            onAppear?()
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var flow: TaskDetailPresentation.Flow?
        var makeContent: ((TaskDetailPresentation.Flow) -> Content)?
        var onDismiss: () -> Void = {}

        private var controller: TaskDetailHostingController<Content>?
        private var presentedFlowID: UUID?
        private var presentedRouter: AppRouter?
        private let transition = TaskDetailTransition()
        private var isSyncScheduled = false

        /// Presenting or dismissing re-enters SwiftUI, so it runs after the
        /// current view update rather than inside it.
        func sync(from host: UIViewController) {
            guard !isSyncScheduled else { return }
            isSyncScheduled = true
            Task { @MainActor [weak self, weak host] in
                guard let self else { return }
                isSyncScheduled = false
                if let host {
                    reconcile(from: host)
                }
            }
        }

        private func reconcile(from host: UIViewController) {
            guard let flow, let makeContent else {
                dismissPresented()
                return
            }
            if let controller, presentedFlowID == flow.id {
                controller.rootView = makeContent(flow)
                return
            }
            if let controller {
                // A different task replaced the presented one; swap without
                // stacking two task screens.
                self.controller = nil
                controller.presentingViewController?.dismiss(animated: false)
            }
            present(flow, content: makeContent(flow), from: host)
        }

        private func present(_ flow: TaskDetailPresentation.Flow, content: Content, from host: UIViewController) {
            // Not in a window yet: `HostController.viewDidAppear` retries.
            guard let presenter = Self.topmostController(from: host) else { return }

            let controller = TaskDetailHostingController(rootView: content)
            controller.modalPresentationStyle = .custom
            // This flow looks like a push and uses the same base surfaces
            // as the tab stacks, including UIKit's adaptive dark backgrounds.
            controller.traitOverrides.userInterfaceLevel = .base
            controller.transitioningDelegate = transition
            controller.modalPresentationCapturesStatusBarAppearance = true
            controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            controller.onDismissed = { [weak self, weak controller] in
                guard let self, let controller else { return }
                didDismiss(controller)
            }

            let backSwipe = UIPanGestureRecognizer(target: self, action: #selector(handleBackSwipe(_:)))
            backSwipe.delegate = self
            controller.view.addGestureRecognizer(backSwipe)

            self.controller = controller
            presentedFlowID = flow.id
            presentedRouter = flow.router
            presenter.present(controller, animated: true)
        }

        private func dismissPresented() {
            guard let controller, !controller.isBeingDismissed else { return }
            // Dismissing from the presenter also closes any sheet the task
            // screen is showing (for example the label picker).
            controller.presentingViewController?.dismiss(animated: true)
        }

        private func didDismiss(_ dismissed: TaskDetailHostingController<Content>) {
            guard dismissed === controller else { return }
            controller = nil
            presentedFlowID = nil
            presentedRouter = nil
            onDismiss()
        }

        private static func topmostController(from host: UIViewController) -> UIViewController? {
            guard var top = host.view.window?.rootViewController else { return nil }
            while let next = top.presentedViewController, !next.isBeingDismissed {
                top = next
            }
            return top
        }

        // MARK: Interactive dismissal

        /// Touches this close to the leading edge always start the swipe, even
        /// over a text field being edited.
        private var edgeWidth: CGFloat {
            24
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let view = gesture.view, touch.location(in: view).x > edgeWidth else { return true }
            // Dragging inside the field being edited moves the cursor or the
            // selection instead of closing the task.
            var candidate = touch.view
            while let current = candidate, current !== view {
                if current.isFirstResponder, current is UITextInput {
                    return false
                }
                candidate = current.superview
            }
            return true
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            // Deeper screens inside the task flow keep the navigation stack's
            // own back swipe; only the flow's first screen closes the flow.
            guard let controller, controller.presentedViewController == nil,
                  presentedRouter?.path.isEmpty ?? false,
                  let pan = gesture as? UIPanGestureRecognizer
            else { return false }
            // Like the system's full-width back swipe: only a mostly
            // horizontal drag toward the trailing side, so vertical scrolling
            // and leftward swipes keep working.
            let velocity = pan.velocity(in: pan.view)
            return velocity.x > 0 && velocity.x > abs(velocity.y)
        }

        @objc private func handleBackSwipe(_ gesture: UIPanGestureRecognizer) {
            guard let view = gesture.view else { return }
            let width = max(view.bounds.width, 1)
            let progress = min(max(gesture.translation(in: view).x / width, 0), 1)

            switch gesture.state {
            case .began:
                transition.interactor = UIPercentDrivenInteractiveTransition()
                controller?.dismiss(animated: true)
            case .changed:
                transition.interactor?.update(progress)
            case .ended:
                let velocity = gesture.velocity(in: view).x
                if velocity > 600 || (progress > 0.4 && velocity > -300) {
                    transition.interactor?.finish()
                } else {
                    transition.interactor?.cancel()
                }
                transition.interactor = nil
            default:
                transition.interactor?.cancel()
                transition.interactor = nil
            }
        }
    }
}

/// Reports a finished dismissal however it started (the close button, the
/// back swipe, or SwiftUI's `dismiss` after deleting or moving the task). A
/// cancelled swipe never reaches `viewDidDisappear`.
final class TaskDetailHostingController<Content: View>: UIHostingController<Content> {
    var onDismissed: (() -> Void)?

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed {
            onDismissed?()
        }
    }

    /// VoiceOver's two-finger scrub closes the task like the back swipe.
    override func accessibilityPerformEscape() -> Bool {
        guard presentedViewController == nil else { return false }
        dismiss(animated: true)
        return true
    }
}

@MainActor
private final class TaskDetailTransition: NSObject, UIViewControllerTransitioningDelegate {
    var interactor: UIPercentDrivenInteractiveTransition?

    func animationController(
        forPresented _: UIViewController,
        presenting _: UIViewController,
        source _: UIViewController,
    ) -> UIViewControllerAnimatedTransitioning? {
        TaskDetailSlideAnimator(isPresenting: true)
    }

    func animationController(forDismissed _: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        TaskDetailSlideAnimator(isPresenting: false)
    }

    func interactionControllerForDismissal(
        using _: UIViewControllerAnimatedTransitioning,
    ) -> UIViewControllerInteractiveTransitioning? {
        interactor
    }
}

/// The push-like slide: the task screen moves across the full width while the
/// tab shell underneath shifts by a third and dims slightly, as in a
/// navigation push. Reduce Motion replaces both with a crossfade.
@MainActor
private final class TaskDetailSlideAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    private static let parallax: CGFloat = 0.3
    private static let dimming: CGFloat = 0.12

    let isPresenting: Bool

    init(isPresenting: Bool) {
        self.isPresenting = isPresenting
    }

    func transitionDuration(using _: UIViewControllerContextTransitioning?) -> TimeInterval {
        UIAccessibility.isReduceMotionEnabled ? 0.25 : 0.45
    }

    func animateTransition(using context: UIViewControllerContextTransitioning) {
        let container = context.containerView
        guard let detail = context.viewController(forKey: isPresenting ? .to : .from),
              let shell = context.viewController(forKey: isPresenting ? .from : .to),
              let detailView = detail.view,
              let shellView = shell.view
        else {
            context.completeTransition(false)
            return
        }
        let reduceMotion = UIAccessibility.isReduceMotionEnabled

        // The shell stays in the window under a custom presentation; keep
        // VoiceOver inside the task screen.
        container.accessibilityViewIsModal = true

        let dimmingView = UIView(frame: container.bounds)
        dimmingView.backgroundColor = .black
        dimmingView.isUserInteractionEnabled = false
        container.insertSubview(dimmingView, at: 0)

        if isPresenting {
            detailView.frame = context.finalFrame(for: detail)
            container.addSubview(detailView)
        }

        let poses = Poses(width: container.bounds.width, reduceMotion: reduceMotion)
        let start = isPresenting ? poses.hidden : poses.shown
        let end = isPresenting ? poses.shown : poses.hidden
        start.apply(detail: detailView, shell: shellView, dimming: dimmingView)
        if !reduceMotion {
            Self.addShadow(to: detailView)
        }

        animate(context: context) {
            end.apply(detail: detailView, shell: shellView, dimming: dimmingView)
        } completion: {
            let cancelled = context.transitionWasCancelled
            detailView.transform = .identity
            detailView.alpha = 1
            detailView.layer.shadowOpacity = 0
            shellView.transform = .identity
            dimmingView.removeFromSuperview()
            context.completeTransition(!cancelled)
        }
    }

    private func animate(
        context: UIViewControllerContextTransitioning,
        animations: @escaping () -> Void,
        completion: @escaping () -> Void,
    ) {
        let duration = transitionDuration(using: context)
        if context.isInteractive {
            // Linear so the screen tracks the finger one-to-one.
            UIView.animate(withDuration: duration, delay: 0, options: .curveLinear, animations: animations) { _ in
                completion()
            }
        } else {
            UIView.animate(
                withDuration: duration,
                delay: 0,
                usingSpringWithDamping: 1,
                initialSpringVelocity: 0,
                options: [],
                animations: animations,
            ) { _ in
                completion()
            }
        }
    }

    private static func addShadow(to view: UIView) {
        view.layer.shadowColor = UIColor.black.cgColor
        view.layer.shadowOpacity = 0.12
        view.layer.shadowRadius = 12
        view.layer.shadowOffset = CGSize(width: -2, height: 0)
        view.layer.shadowPath = UIBezierPath(rect: view.bounds).cgPath
    }

    /// Where each layer sits with the task screen fully shown or fully away.
    private struct Poses {
        let shown: TaskDetailTransitionPose
        let hidden: TaskDetailTransitionPose

        init(width: CGFloat, reduceMotion: Bool) {
            self.shown = TaskDetailTransitionPose(
                detail: .identity,
                detailAlpha: 1,
                shell: reduceMotion ? .identity : CGAffineTransform(translationX: -width * parallax, y: 0),
                dimming: dimming,
            )
            self.hidden = TaskDetailTransitionPose(
                detail: reduceMotion ? .identity : CGAffineTransform(translationX: width, y: 0),
                detailAlpha: reduceMotion ? 0 : 1,
                shell: .identity,
                dimming: 0,
            )
        }
    }
}

/// One layer arrangement of the task detail transition.
private struct TaskDetailTransitionPose {
    let detail: CGAffineTransform
    let detailAlpha: CGFloat
    let shell: CGAffineTransform
    let dimming: CGFloat

    func apply(detail detailView: UIView, shell shellView: UIView, dimming dimmingView: UIView) {
        detailView.transform = detail
        detailView.alpha = detailAlpha
        shellView.transform = shell
        dimmingView.alpha = dimming
    }
}
