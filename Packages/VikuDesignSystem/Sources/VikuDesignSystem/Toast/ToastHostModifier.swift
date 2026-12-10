import SwiftUI

private struct ToastHostModifier: ViewModifier {
    let center: ToastCenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let toast = center.current {
                    toastContent(toast)
                        .padding(.horizontal, VikuSpacing.md)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .animation(.spring(duration: 0.35), value: center.current)
    }

    @ViewBuilder
    private func toastContent(_ toast: Toast) -> some View {
        if toast.action != nil {
            Button(action: center.handleTap) {
                ToastView(toast: toast)
            }
            .buttonStyle(.plain)
        } else {
            ToastView(toast: toast)
                .onTapGesture { center.handleTap() }
        }
    }
}

public extension View {
    /// Attaches the single toast host for the whole app. Call this once, as
    /// high in the hierarchy as possible, so a toast floats above every
    /// screen, sheet, and the tab bar — not once per feature. Everything
    /// downstream shows a toast by taking a `ToastPresenting` dependency and
    /// calling `show(_:style:)`; it never needs to know this modifier exists.
    func toastHost(_ center: ToastCenter) -> some View {
        modifier(ToastHostModifier(center: center))
    }
}
