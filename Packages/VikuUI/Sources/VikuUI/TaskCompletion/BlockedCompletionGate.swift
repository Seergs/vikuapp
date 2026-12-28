import SwiftUI
import VikunjaCore

/// Sits between a screen's completion controls and its view model: completing
/// a task that still waits on others needs a confirmation first, everything
/// else goes straight through. Pair it with `blockedCompletionConfirmation(_:)`.
@MainActor
public struct BlockedCompletionGate {
    struct Pending {
        let pendingDependencyCount: Int
        let perform: @MainActor () -> Void
    }

    var pending: Pending?

    public init() {}

    /// Runs `perform` now, or holds it until the person confirms.
    public mutating func toggleDone(_ task: VikunjaTask, perform: @escaping @MainActor () -> Void) {
        guard !task.isDone, task.isBlocked else {
            perform()
            return
        }
        pending = Pending(pendingDependencyCount: task.pendingDependencies.count, perform: perform)
    }
}

public extension View {
    /// Asks before completing a task that `gate` is holding back.
    func blockedCompletionConfirmation(_ gate: Binding<BlockedCompletionGate>) -> some View {
        modifier(BlockedCompletionConfirmation(gate: gate))
    }
}

private struct BlockedCompletionConfirmation: ViewModifier {
    @Binding var gate: BlockedCompletionGate

    func body(content: Content) -> some View {
        content.confirmationDialog(
            Text("Complete even though it's blocked?", bundle: .module),
            isPresented: Binding(
                get: { gate.pending != nil },
                set: { isPresented in
                    if !isPresented {
                        gate.pending = nil
                    }
                },
            ),
            titleVisibility: .visible,
            presenting: gate.pending,
        ) { pending in
            Button {
                pending.perform()
            } label: {
                Text("Complete Anyway", bundle: .module)
            }
            .accessibilityIdentifier("blockedCompletion.confirm")
            Button(role: .cancel) {} label: {
                Text("Cancel", bundle: .module)
            }
        } message: { pending in
            Text("It still depends on \(pending.pendingDependencyCount) unfinished tasks.", bundle: .module)
        }
    }
}
