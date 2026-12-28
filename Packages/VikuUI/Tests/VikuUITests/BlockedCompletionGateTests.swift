import Testing
import VikunjaCore
@testable import VikuUI

@MainActor
struct BlockedCompletionGateTests {
    private static func task(isDone: Bool = false, dependenciesDone: [Bool]) -> VikunjaTask {
        VikunjaTask(
            id: 1, title: "Ship release", isDone: isDone, projectID: 1,
            dependsOn: dependenciesDone.enumerated().map { index, isDone in
                TaskRelation(id: .remote(index + 2), title: "Dependency", isDone: isDone, projectID: 1)
            },
        )
    }

    @Test
    func `completing a blocked task waits for confirmation`() {
        var gate = BlockedCompletionGate()
        var performed = 0

        gate.toggleDone(Self.task(dependenciesDone: [false, true, false])) { performed += 1 }

        #expect(performed == 0)
        #expect(gate.pending?.pendingDependencyCount == 2)

        gate.pending?.perform()
        #expect(performed == 1)
    }

    @Test(arguments: [
        (false, []),
        (false, [true]),
        (true, [false]),
    ] as [(Bool, [Bool])])
    func `unblocked tasks and reopening go straight through`(isDone: Bool, dependenciesDone: [Bool]) {
        var gate = BlockedCompletionGate()
        var performed = 0

        gate.toggleDone(Self.task(isDone: isDone, dependenciesDone: dependenciesDone)) { performed += 1 }

        #expect(performed == 1)
        #expect(gate.pending == nil)
    }
}
