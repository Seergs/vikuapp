import SwiftUI
import Testing
@testable import VikuDesignSystem
import VikunjaCore

#if os(macOS)
import AppKit
#endif

@MainActor
struct ToastCenterTests {
    @Test
    func `show presents immediately when idle`() {
        let center = ToastCenter()

        center.show("Task created", style: .success)

        #expect(center.current?.message == "Task created")
        #expect(center.current?.style == .success)
        #expect(center.current?.leadingContent == nil)
    }

    @Test
    func `second toast queues until the first is dismissed`() {
        let center = ToastCenter()

        center.show("First")
        center.show("Second")
        #expect(center.current?.message == "First")

        center.dismissCurrent()
        #expect(center.current?.message == "Second")

        center.dismissCurrent()
        #expect(center.current == nil)
    }

    @Test
    func `toast presenting defaults to info style`() {
        let center = ToastCenter()
        let presenter: ToastPresenting = center

        presenter.show("Heads up")

        #expect(center.current?.style == .info)
    }

    @Test
    func `custom leading content belongs to its own queued toast`() {
        let center = ToastCenter()
        let project = Project(id: .remote(1), title: "Inbox")
        let task = VikunjaTask(id: .remote(2), title: "Second", projectID: project.id)
        let action = ToastAction.taskDetail(task, project)
        center.show("First", style: .success)
        center.show("Second", style: .success, action: action, leadingContent: Rectangle())
        center.show("Third", style: .success)

        #expect(center.current?.leadingContent == nil)

        center.dismissCurrent()
        #expect(center.current?.message == "Second")
        #expect(center.current?.leadingContent != nil)

        center.handleTap()
        #expect(center.tappedAction == action)
        #expect(center.current?.message == "Third")
        #expect(center.current?.leadingContent == nil)
    }

    #if os(macOS)
    @Test
    func `toast lays out the custom leading view`() throws {
        let center = ToastCenter()
        center.show("Saved", style: .success)
        let standardToast = try #require(center.current)
        let standardHost = NSHostingView(rootView: ToastView(toast: standardToast))

        center.dismissCurrent()
        center.show("Saved", style: .success, leadingContent: Rectangle().frame(width: 100, height: 16))
        let customToast = try #require(center.current)
        let customHost = NSHostingView(rootView: ToastView(toast: customToast))

        #expect(customHost.fittingSize.width > standardHost.fittingSize.width)
    }
    #endif
}
