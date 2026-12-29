#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import VikuDesignSystem

/// Serialized because each test clicks in its own on-screen window, and
/// overlapping windows steal each other's events.
@Suite("Rich text tap area", .serialized)
@MainActor
struct RichTextTapAreaTests {
    private static let size = CGSize(width: 400, height: 300)
    private static let table = "<table><tbody><tr><td><p>A</p></td><td><p>B</p></td></tr></tbody></table>"
    private static let checklist = """
    <ul data-type="taskList"><li data-checked="false" data-type="taskItem"><p>Item</p></li></ul>
    """

    @Test
    func `the empty space beside a narrow table starts editing`() async throws {
        let taps = try await tap(at: CGPoint(x: 350, y: 12), html: Self.table)
        #expect(taps == Taps(text: 1))
    }

    @Test
    func `the padding inside a table cell starts editing`() async throws {
        let taps = try await tap(at: CGPoint(x: 3, y: 12), html: Self.table)
        #expect(taps == Taps(text: 1))
    }

    @Test
    func `a checkbox toggles without starting editing`() async throws {
        let taps = try await tap(at: CGPoint(x: 8, y: 8), html: Self.checklist)
        #expect(taps == Taps(toggle: 1))
    }

    @Test
    func `a checkbox tapped while another toggle is saving does nothing`() async throws {
        let taps = try await tap(at: CGPoint(x: 8, y: 8), html: Self.checklist, togglingEnabled: false)
        #expect(taps == Taps())
    }

    private struct Taps: Equatable {
        var text = 0
        var toggle = 0
    }

    @MainActor
    private final class Recorder {
        var taps = Taps()
    }

    /// Clicks a point measured from the content's top-left corner.
    private func tap(at point: CGPoint, html: String, togglingEnabled: Bool = true) async throws -> Taps {
        let recorder = Recorder()
        let host = NSHostingView(
            rootView: RichTextView(
                html: html,
                taskTogglingEnabled: togglingEnabled,
                onTaskToggle: { _ in recorder.taps.toggle += 1 },
                onTextTap: { recorder.taps.text += 1 },
            )
            .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading),
        )
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: Self.size),
            styleMask: [.borderless], backing: .buffered, defer: false,
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))

        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(
                with: type,
                location: CGPoint(x: point.x, y: Self.size.height - point.y),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1,
            ))
            window.sendEvent(event)
            try await Task.sleep(for: .milliseconds(50))
        }
        // Returns as soon as a tap lands; only a tap that does nothing waits it out.
        for _ in 0 ..< 20 where recorder.taps == Taps() {
            try await Task.sleep(for: .milliseconds(50))
        }
        return recorder.taps
    }
}
#endif
