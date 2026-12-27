@testable import Kanban
import Testing

struct KanbanLoadingPresentationTests {
    @Test func `fast download never shows a spinner`() {
        var presentation = KanbanLoadingPresentation()
        #expect(presentation.update(isLoading: true, at: .zero) == .seconds(1))
        #expect(!presentation.isVisible)
        #expect(presentation.update(isLoading: false, at: .milliseconds(999)) == nil)
        #expect(!presentation.isVisible)
    }

    @Test func `spinner starts after one second and remains visible for at least one second`() {
        var presentation = KanbanLoadingPresentation()
        _ = presentation.update(isLoading: true, at: .zero)
        #expect(presentation.update(isLoading: true, at: .milliseconds(999)) == .milliseconds(1))
        #expect(!presentation.isVisible)
        _ = presentation.update(isLoading: true, at: .seconds(1))
        #expect(presentation.isVisible)
        #expect(presentation.update(isLoading: false, at: .milliseconds(1500)) == .milliseconds(500))
        #expect(presentation.isVisible)
        #expect(presentation.update(isLoading: false, at: .seconds(2)) == nil)
        #expect(!presentation.isVisible)
    }

    @Test func `slow download keeps spinner until completion`() {
        var presentation = KanbanLoadingPresentation()
        _ = presentation.update(isLoading: true, at: .zero)
        _ = presentation.update(isLoading: true, at: .seconds(1))
        #expect(presentation.update(isLoading: true, at: .seconds(5)) == nil)
        #expect(presentation.isVisible)
        _ = presentation.update(isLoading: false, at: .seconds(6))
        #expect(!presentation.isVisible)
    }

    @Test func `leaving the screen resets timing for the next visit`() {
        var presentation = KanbanLoadingPresentation()
        _ = presentation.update(isLoading: true, at: .zero)
        _ = presentation.update(isLoading: true, at: .seconds(1))
        presentation = KanbanLoadingPresentation()
        #expect(!presentation.isVisible)
        #expect(presentation.update(isLoading: true, at: .seconds(2)) == .seconds(1))
    }
}
