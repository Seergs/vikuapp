import Foundation
import WebKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif

struct TiptapTableControlState: Decodable {
    struct Frame: Decodable, Equatable {
        let x: Double
        let y: Double
        let width: Double
        let height: Double

        var rect: CGRect {
            CGRect(x: x, y: y, width: width, height: height)
        }
    }

    struct Control: Decodable, Equatable {
        let frame: Frame
        let enabled: Set<TiptapTableAction>
    }

    let documentID: UUID
    let requestID: Int?
    let column: Control?
    let row: Control?

    subscript(axis: TiptapTableAxis) -> Control? {
        switch axis {
        case .column: column
        case .row: row
        }
    }
}

enum TiptapTableAxis: String, CaseIterable {
    case column
    case row

    var title: String {
        switch self {
        case .column: String(localized: "Column Actions", bundle: .module)
        case .row: String(localized: "Row Actions", bundle: .module)
        }
    }
}

enum TiptapTableAction: String, CaseIterable, Decodable {
    case insertBefore
    case insertAfter
    case moveBefore
    case moveAfter
    case remove

    func title(for axis: TiptapTableAxis) -> String {
        switch (self, axis) {
        case (.insertBefore, .column): String(localized: "Insert Left", bundle: .module)
        case (.insertAfter, .column): String(localized: "Insert Right", bundle: .module)
        case (.moveBefore, .column): String(localized: "Move Left", bundle: .module)
        case (.moveAfter, .column): String(localized: "Move Right", bundle: .module)
        case (.remove, .column): String(localized: "Delete Column", bundle: .module)
        case (.insertBefore, .row): String(localized: "Insert Above", bundle: .module)
        case (.insertAfter, .row): String(localized: "Insert Below", bundle: .module)
        case (.moveBefore, .row): String(localized: "Move Up", bundle: .module)
        case (.moveAfter, .row): String(localized: "Move Down", bundle: .module)
        case (.remove, .row): String(localized: "Delete Row", bundle: .module)
        }
    }

    func symbol(for axis: TiptapTableAxis) -> String {
        switch (self, axis) {
        case (.insertBefore, .column): "rectangle.lefthalf.inset.filled"
        case (.insertAfter, .column): "rectangle.righthalf.inset.filled"
        case (.moveBefore, .column): "arrow.left"
        case (.moveAfter, .column): "arrow.right"
        case (.insertBefore, .row): "rectangle.topthird.inset.filled"
        case (.insertAfter, .row): "rectangle.bottomthird.inset.filled"
        case (.moveBefore, .row): "arrow.up"
        case (.moveAfter, .row): "arrow.down"
        case (.remove, _): "trash"
        }
    }
}

@MainActor
final class TiptapTableControls {
    typealias Execute = (TiptapTableAxis, TiptapTableAction, Int) -> Void

    #if os(iOS)
    private typealias Button = UIButton
    #else
    private typealias Button = NSButton
    #endif

    /// The handles stay small on screen, so their menu buttons reach the recommended minimum touch size.
    static let minimumTouchTarget: CGFloat = 44

    private var buttons: [TiptapTableAxis: Button] = [:]
    private var controls: TiptapTableControlState?

    func update(_ state: TiptapTableControlState, in webView: WKWebView, execute: @escaping Execute) {
        defer { controls = state }
        for axis in TiptapTableAxis.allCases {
            guard let requestID = state.requestID, let control = state[axis] else {
                buttons.removeValue(forKey: axis)?.removeFromSuperview()
                continue
            }
            var rect = Self.touchTarget(around: control.frame.rect)
            #if os(macOS)
            if !webView.isFlipped {
                rect.origin.y = webView.bounds.height - rect.maxY
            }
            #endif
            rect = rect.intersection(webView.bounds)
            guard !rect.isNull, !rect.isEmpty else {
                buttons.removeValue(forKey: axis)?.removeFromSuperview()
                continue
            }

            // WebKit draws the marker. The clear native button covers the same area and owns its menu.
            let existing = buttons[axis]
            let button = existing ?? makeButton(axis, in: webView)
            button.frame = rect
            if existing == nil || controls?.requestID != requestID || controls?[axis]?.enabled != control.enabled {
                installMenu(on: button, axis: axis, enabled: control.enabled) { action in
                    execute(axis, action, requestID)
                }
            }
        }
    }

    static func touchTarget(around rect: CGRect) -> CGRect {
        rect.insetBy(
            dx: min(0, (rect.width - minimumTouchTarget) / 2),
            dy: min(0, (rect.height - minimumTouchTarget) / 2),
        )
    }

    func remove() {
        buttons.values.forEach { $0.removeFromSuperview() }
        buttons.removeAll()
        controls = nil
    }

    private func makeButton(_ axis: TiptapTableAxis, in webView: WKWebView) -> Button {
        #if os(iOS)
        let button = UIButton(type: .custom)
        button.accessibilityLabel = axis.title
        button.showsMenuAsPrimaryAction = true
        button.preferredMenuElementOrder = .fixed
        #else
        let button = TableMenuButton(frame: .zero)
        button.setAccessibilityLabel(axis.title)
        button.isBordered = false
        button.isTransparent = true
        button.refusesFirstResponder = true
        #endif
        webView.addSubview(button)
        buttons[axis] = button
        return button
    }

    private func installMenu(
        on button: Button,
        axis: TiptapTableAxis,
        enabled: Set<TiptapTableAction>,
        execute: @escaping (TiptapTableAction) -> Void,
    ) {
        #if os(iOS)
        let actions = TiptapTableAction.allCases.map { action in
            var attributes: UIMenuElement.Attributes = action == .remove ? [.destructive] : []
            if !enabled.contains(action) {
                attributes.insert(.disabled)
            }
            return UIAction(
                title: action.title(for: axis), image: UIImage(systemName: action.symbol(for: axis)),
                attributes: attributes,
            ) { _ in execute(action) }
        }
        button.menu = UIMenu(children: actions)
        #else
        guard let button = button as? TableMenuButton else { return }
        button.configure(axis: axis, enabled: enabled, execute: execute)
        #endif
    }
}

#if os(macOS)
@MainActor
private final class TableMenuButton: NSButton {
    private var execute: ((TiptapTableAction) -> Void)?

    func configure(
        axis: TiptapTableAxis,
        enabled: Set<TiptapTableAction>,
        execute: @escaping (TiptapTableAction) -> Void,
    ) {
        self.execute = execute
        let menu = NSMenu()
        menu.autoenablesItems = false
        for action in TiptapTableAction.allCases {
            let title = action.title(for: axis)
            let item = NSMenuItem(title: title, action: #selector(selectMenuItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = action.rawValue
            item.image = NSImage(systemSymbolName: action.symbol(for: axis), accessibilityDescription: nil)
            item.isEnabled = enabled.contains(action)
            menu.addItem(item)
        }
        self.menu = menu
        target = self
        action = #selector(openMenu)
    }

    @objc private func openMenu() {
        menu?.popUp(positioning: nil, at: NSPoint(x: bounds.minX, y: bounds.minY), in: self)
    }

    @objc private func selectMenuItem(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let action = TiptapTableAction(rawValue: name) else {
            return
        }
        execute?(action)
    }
}
#endif
