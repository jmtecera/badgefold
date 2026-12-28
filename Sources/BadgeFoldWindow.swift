import AppKit
import Combine
import SwiftUI

@MainActor
final class BadgeFoldWindow: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    let model: WindowModel
    private(set) var window: NSWindow?
    private var changes: AnyCancellable?
    private var spoken = ""

    init(_ tool: BadgeFold) { model = WindowModel(tool) }

    static func open(_ tool: BadgeFold) {
        let app = NSApplication.shared
        let controller = BadgeFoldWindow(tool)
        app.setActivationPolicy(.regular)
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMenu()
        makeWindow()
        show()
        model.refresh()
    }

    @discardableResult
    func makeWindow() -> NSWindow {
        let content = NSHostingView(rootView: RootView(model: model))
        content.safeAreaRegions = []
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                              styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "BadgeFold"
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        window.contentView = content
        window.delegate = self
        window.center()
        self.window = window
        // SwiftUI doesn't announce changes in the status text by itself.
        changes = model.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in self?.announce() }
        return window
    }

    private func announce() {
        let message = model.message
        guard let window, message != spoken, model.work != .reading else { return }
        spoken = message
        NSAccessibility.post(element: window, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    private func show() {
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        if window != nil { model.refresh(onActivation: true) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !model.isChanging }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // A permission sheet still needs a decision. Let a save already in progress finish.
        guard case .changing(_, let step) = model.work else { return .terminateNow }
        guard step == .saving || step == .refreshing else { return .terminateCancel }
        model.whenFinished = { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    func makeMenu() -> NSMenu {
        let main = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let menu = NSMenu(title: title)
            main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
            return menu
        }
        let app = menu("BadgeFold")
        app.addItem(withTitle: "About BadgeFold", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Restore Badge", action: #selector(restore), keyEquivalent: "").target = self
        app.addItem(withTitle: "Refresh", action: #selector(refresh), keyEquivalent: "r").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide BadgeFold", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit BadgeFold", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let windows = menu("Window")
        windows.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.windowsMenu = windows
        return main
    }

    @objc private func restore() { model.change(false) }
    @objc private func refresh() { model.refresh() }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action == #selector(restore) ? model.canRestore : !model.isBusy
    }
}
