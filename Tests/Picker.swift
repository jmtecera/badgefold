import AppKit

// Drive the switch and Restore Badge through the real controller, engine and
// macOS sheets. Only the app's own hidden window receives input, never the desktop.
@main
@MainActor
struct PickerTest {
    static func check(_ text: String, _ condition: @autoclosure () throws -> Bool) throws {
        guard try condition() else { throw Problem("Failed: \(text)") }
        print("PASS \(text)")
    }

    static func wait(_ text: String, until ready: () -> Bool) throws {
        let end = Date(timeIntervalSinceNow: 8)
        while !ready() {
            guard Date() < end else { throw Problem("Timed out waiting for \(text)") }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
        }
    }

    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("old-menu.plist")
        var engine = Engine(fixture: root, request: { target, directory in
            precondition(!Thread.isMainThread && target.deletingLastPathComponent().path == root.path)
            // To reach the second sheet on upgrade, simulate access to our own
            // temporary folder. No test ever chooses Allow in a real dialog.
            if directory && fm.fileExists(atPath: file.path) { return target }
            _ = try Consent.request(target, directory)
            throw Problem("Unexpected permission granted")
        }, refresh: { fatalError("Cancelling cannot refresh the menu bar") })
        engine.legacy.hasAccess = { _ in false }
        try fm.createDirectory(at: engine.folder, withIntermediateDirectories: false)

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let controller = BadgeFoldWindow(engine.tool)
        app.delegate = controller
        let menu = controller.makeMenu()
        let window = controller.makeWindow()
        let model = controller.model
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        window.alphaValue = 0
        window.orderBack(nil)
        defer { app.delegate = nil; window.orderOut(nil) }
        window.contentView?.layoutSubtreeIfNeeded()
        try check("the real window is laid out behind the desktop",
                  !app.isActive && window.isVisible && window.alphaValue == 0 && window.contentView?.fittingSize == window.frame.size)

        let journal = engine.support.appendingPathComponent("restore.json")
        let oldRecord = try JSONSerialization.data(withJSONObject: ["added": [], "removeEmptyList": false, "icon": "missingKey"])
        let location = ["bundle": ["_0": "com.apple.accessibility.AXVisualSupportAgent"]]
        let item: [String: Any] = ["location": location, "menuItemLocations": [location], "isAllowed": false]
        let entries = try PropertyListSerialization.data(fromPropertyList: [location, item] as [Any], format: .binary, options: 0)
        let oldFile = try PropertyListSerialization.data(fromPropertyList: [LegacyUndo.tracked: entries], format: .binary, options: 0)
        for target in [engine.folder, file] {
            let directory = target == engine.folder
            if !directory {
                try oldRecord.write(to: journal)
                try oldFile.write(to: file)
            }
            controller.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
            try wait("the initial read") { !model.isBusy }
            try check("opening the window requires no approval", window.attachedSheet == nil && model.status.migration == !directory)
            if directory {
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                  windowNumber: window.windowNumber, context: nil, characters: "\r",
                                                  charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)
                else { throw Problem("Cannot create local Return event") }
                try check("Return activates the switch", window.performKeyEquivalent(with: event))
            } else {
                guard let item = menu.items.flatMap({ $0.submenu?.items ?? [] }).first(where: { $0.title == "Restore Badge" }),
                      let action = item.action else { throw Problem("Missing Restore Badge menu item") }
                try check("the menu can undo a previous installation",
                          controller.validateMenuItem(item) && app.sendAction(action, to: controller, from: item))
            }
            try wait("preselection of \(target.lastPathComponent)") {
                guard let sheet = window.attachedSheet as? NSOpenPanel else { return false }
                return sheet.isVisible && sheet.urls.map { $0.standardizedFileURL.path } == [target.path]
            }
            guard let panel = window.attachedSheet as? NSOpenPanel, let consent = panel.delegate as? Consent else {
                throw Problem("Missing sheet or delegate")
            }
            try check("the transparent sheet belongs to the inactive window", !app.isActive && panel.sheetParent === window && panel.alphaValue == 0)
            if !directory {
                try check("the upgrade prompt explains the Control Center icon setting",
                          panel.message.contains("Control Center") && panel.message.contains("small icon"))
            }
            try check("exact \(directory ? "folder" : "file") only",
                      panel.canChooseDirectories == directory && panel.canChooseFiles != directory &&
                      !panel.canCreateDirectories && !panel.allowsMultipleSelection &&
                      consent.panel(panel, shouldEnable: target) && !consent.panel(panel, shouldEnable: root.appendingPathComponent("other")))
            try consent.panel(panel, validate: target)
            do {
                try consent.panel(panel, validate: root)
                throw Problem("An ancestor was accepted.")
            } catch let e as Problem where e.code == 77 { }
            controller.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
            try check("activation cannot interrupt a pending sheet", model.work == .changing(directory, directory ? .menuAccess : .previousAccess))
            panel.cancel(nil)
            try wait("cancellation") { window.attachedSheet == nil && !model.isBusy }
            try check("Cancel leaves the switch unchanged and saves no approval",
                      !model.isOn && model.issue == nil && !fm.fileExists(atPath: engine.bookmark.path))
        }
        try check("cancelling migration preserves both older files",
                  try Data(contentsOf: journal) == oldRecord && Data(contentsOf: file) == oldFile)
    }
}
