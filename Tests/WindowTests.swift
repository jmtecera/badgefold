import AppKit
import SwiftUI

// All engine calls use this stand-in. The test drives only the local responders of
// a hidden NSWindow and never opens a file dialog or touches the menu bar.
private final class Example {
    var status = BadgeStatus()
    var readError: Problem?
    var targets: [Bool] = []
    var change: (Bool, (ChangeStep) -> Void) throws -> BadgeStatus = { hidden, _ in BadgeStatus(hidden: hidden) }

    var tool: BadgeFold {
        BadgeFold(read: {
            precondition(!Thread.isMainThread)
            if let error = self.readError { throw error }
            return self.status
        }, setHidden: { hidden, canPrompt, step in
            precondition(!Thread.isMainThread && canPrompt)
            self.targets.append(hidden)
            self.status = try self.change(hidden, step)
            return self.status
        })
    }
}

@main
@MainActor
struct WindowTest {
    static func check(_ name: String, _ ok: @autoclosure () -> Bool) throws {
        guard ok() else { throw Problem("Failed: \(name)") }
        print("PASS \(name)")
    }

    static func layout() {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
    }

    static func wait(_ description: String, for condition: () -> Bool) throws {
        let end = Date(timeIntervalSinceNow: 4)
        while !condition() {
            guard Date() < end else { throw Problem("Timed out waiting for \(description)") }
            layout()
        }
        layout()
    }

    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let example = Example()
        let controller = BadgeFoldWindow(example.tool)
        let model = controller.model
        let menu = controller.makeMenu()
        let window = controller.makeWindow()
        defer { window.contentView = nil }
        window.setFrameOrigin(CGPoint(x: -12000, y: -12000))
        func idle() throws { try wait("the window to settle") { !model.isBusy } }
        func activate() throws {
            controller.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
            try idle()
        }
        func pressReturn() throws {
            layout()
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                              windowNumber: window.windowNumber, context: nil, characters: "\r",
                                              charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36),
                  window.performKeyEquivalent(with: event) else { throw Problem("Missing Return shortcut") }
        }
        let items = menu.items.flatMap { $0.submenu?.items ?? [] }
        guard let restore = items.first(where: { $0.title == "Restore Badge" }), let restoreAction = restore.action else {
            throw Problem("Missing restore command")
        }
        try check("the window has a VoiceOver name", window.accessibilityTitle() == "BadgeFold")
        try check("the window is never forced above other apps", window.level == .normal)
        try check("Close and Quit use native shortcuts", items.contains { $0.keyEquivalent == "w" && $0.action == #selector(NSWindow.performClose(_:)) } &&
                  items.contains { $0.keyEquivalent == "q" && $0.action == #selector(NSApplication.terminate(_:)) })
        try activate()
        try check("opening the window never asks for access or changes a setting", example.targets.isEmpty && model.status.hidden == nil)
        try check("the first switch is off and explains the approval", !model.isOn && model.message.contains("Allow") && model.action == nil)
        try checkLayout(model, .large)
        let gate = DispatchSemaphore(value: 0)
        let steps = [ChangeStep.menuAccess, .previousAccess, .saving, .refreshing]
        example.change = { _, report in
            for step in steps {
                report(step)
                guard gate.wait(timeout: .now() + 6) == .success else { throw Problem("Test did not answer the sheet") }
            }
            return BadgeStatus(hidden: true)
        }
        try pressReturn()
        for step in steps {
            try wait("the \(step) step") { model.work == .changing(true, step) }
            try check("\(step) waits for a verified setting", !model.isOn && model.isBusy && !controller.validateMenuItem(restore))
            if step == .menuAccess {
                try check("the sheet must finish before closing", !controller.windowShouldClose(window) &&
                          controller.applicationShouldTerminate(app) == .terminateCancel)
                model.change(false)
                model.refresh()
            }
            gate.signal()
        }
        try idle()
        try check("repeated input cannot start another change", example.targets == [true])
        try check("the preview and saved status agree", model.isOn && model.message.contains("saved") && model.action == nil)
        try checkLayout(model, .large)
        example.change = { _, _ in throw Problem.cancelled }
        try pressReturn()
        try idle()
        try check("cancelling keeps the original choice", model.isOn && model.issue == nil && example.targets == [true, false])
        example.change = { _, _ in throw Problem("Couldn’t restore the badge.") }
        try check("the menu has a direct undo", controller.validateMenuItem(restore) && app.sendAction(restoreAction, to: controller, from: restore))
        try idle()
        try check("failure offers a way back on the same screen", model.isOn && model.message.contains("restore") && model.action == "Try Again")
        try activate()
        try check("returning to the app preserves the retry", model.action == "Try Again")
        example.change = { hidden, _ in BadgeStatus(hidden: hidden) }
        model.recover()
        try idle()
        try check("retry preserves the requested direction", !model.isOn && example.targets.last == false && model.issue == nil)
        try check("nothing more to restore", !controller.validateMenuItem(restore))
        example.status = BadgeStatus(hidden: true, migration: true)
        try activate()
        try check("a pending upgrade can be finished or undone", model.isOn && model.canRestore && model.action == "Finish Update")
        example.status.manualRestore = true
        example.status.mutedApps = ["First"]
        try activate()
        try check("the manual reminder leaves Finish Update first",
                  model.message.contains("Live Activity") && model.action == "Finish Update" && model.activityHelp == nil)
        try checkLayout(model, .large)
        model.recover()
        try idle()
        try check("finishing the upgrade does not reverse the switch", model.isOn && example.targets.last == true && !model.status.migration)
        example.status = BadgeStatus(migration: true)
        try activate()
        try check("an older installation starts with a single switch", !model.isOn && model.action == nil && model.message.contains("extra approvals"))
        try checkLayout(model, .large)
        example.status.manualRestore = true
        try activate()
        try check("an upgrade with old mutes explains the manual step",
                  !model.isOn && model.message.contains("System Settings") && model.action == nil && model.activityHelp == nil)
        example.change = { hidden, _ in BadgeStatus(hidden: hidden, manualRestore: true) }
        try check("the menu can still restore the old setup", controller.validateMenuItem(restore) && app.sendAction(restoreAction, to: controller, from: restore))
        try idle()
        try check("restoring a legacy installation requests the off state", example.targets.last == false && !model.status.migration)
        try check("after restoring, old mutes without readable names offer manual help",
                  !model.isOn && !model.canRestore && model.action == nil && model.message.contains("Live Activity") && model.activityHelp == "How to Fix")
        try checkLayout(model, .large)
        example.status.mutedApps = ["First", "Second"]
        try activate()
        try check("after restoring, known apps have instructions for restoring Live Activity",
                  model.activityHelp == "Show Apps" && model.message.contains("restore") && model.message.contains("2 apps") && !model.message.contains("hide"))
        try checkLayout(model, .large)
        example.status = BadgeStatus(note: "Access to the menu bar folder has changed.")
        try activate()
        try check("lost access is explained without losing undo", model.action == "Restore" && model.message.contains("Access"))
        example.change = { hidden, report in
            report(.refreshing)
            return BadgeStatus(hidden: hidden, note: "Log out and back in to finish.")
        }
        model.change(true)
        try idle()
        try check("a saved setting can still require a menu bar refresh", model.isOn && model.message == example.status.note)
        example.status.note = nil
        try activate()
        try check("returning to the app preserves a menu bar refresh warning", model.message.contains("Log out"))
        example.status = BadgeStatus(hidden: true, note: "Log out and back in to finish.", manualRestore: true)
        model.refresh()
        try idle()
        try check("a failed menu bar refresh still offers manual recovery",
                  model.activityHelp == "How to Fix" && model.message.contains("Log out"))
        example.status = BadgeStatus(hidden: false)
        try activate()
        try check("changes from Terminal replace an earlier notice", !model.isOn && !model.message.contains("Log out"))
        example.change = { hidden, _ in BadgeStatus(hidden: hidden, mutedApps: ["First", "Second"]) }
        model.change(true)
        try idle()
        let changes = example.targets
        try check("a small icon warning offers the affected apps without naming them in the message",
                  model.activityHelp == "Show Apps" && model.message.contains("2 apps") && !model.message.contains("First") && model.action == nil)
        try checkLayout(model, .large)
        try checkLayout(model, .accessibility5)
        example.status.mutedApps = []
        try activate()
        try check("returning from Settings clears a resolved warning from a change",
                  model.isOn && model.activityHelp == nil && model.message.contains("saved") && example.targets == changes)
        example.status.mutedApps = ["Second"]
        try activate()
        try check("turning Live Activity off for one app brings back the warning",
                  model.activityHelp == "Show Apps" && model.message.contains("1 app."))
        example.status.manualRestore = true
        try activate()
        try check("known apps take priority over generic manual instructions", model.activityHelp == "Show Apps" && model.action == nil)
        example.status.mutedApps = []
        try activate()
        model.recover()
        try check("manual guidance cannot trigger a change", model.activityHelp == "How to Fix" && !model.isBusy && example.targets == changes)
        example.status = BadgeStatus(hidden: true)
        try activate()
        try check("a clean read restores the saved message", model.message.contains("saved"))
        example.readError = Problem("Couldn’t read the menu bar setting.")
        try activate()
        try check("a read failure cannot leave a stale success message", model.status.hidden == nil && model.action == "Try Again")
        let calls = example.targets
        example.readError = nil
        model.recover()
        try idle()
        try check("retrying a read never edits the setting", model.isOn && model.issue == nil && example.targets == calls)
        try checkLayout(model, .accessibility5)
        try check("closing the only window exits the app", controller.windowShouldClose(window) &&
                  controller.applicationShouldTerminateAfterLastWindowClosed(app) && controller.applicationShouldTerminate(app) == .terminateNow)
    }

    static func findScrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        return view.subviews.lazy.compactMap { findScrollView(in: $0) }.first
    }

    static func checkLayout(_ model: WindowModel, _ size: DynamicTypeSize) throws {
        let view = NSHostingView(rootView: RootView(model: model).dynamicTypeSize(size))
        let frame = CGRect(origin: .zero, size: view.fittingSize)
        let host = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        host.contentView = view
        defer { host.contentView = nil }
        view.layoutSubtreeIfNeeded()
        guard let scroll = findScrollView(in: view), let document = scroll.documentView else { throw Problem("Missing page content") }
        if size == .large {
            try check("standard text fits without scrolling (\(document.frame.height) of \(scroll.contentSize.height))",
                      document.frame.height > 0 && document.frame.height <= scroll.contentSize.height + 1)
            return
        }
        try check("the largest text fits a laptop screen", frame.height <= 600 && document.frame.height > frame.height)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: document.bounds.maxY))
        try check("the final line is reachable", scroll.documentVisibleRect.maxY >= document.bounds.maxY - 1)
    }
}
