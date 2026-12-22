import AppKit
import SwiftUI

// Draw the same eclipse as the app icon across the top of the window.
private struct EclipseSky: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.31, green: 0.23, blue: 0.36),
                                    Color(red: 0.125, green: 0.10, blue: 0.17)],
                           startPoint: .topLeading, endPoint: .trailing)
            Circle()
                .fill(RadialGradient(colors: [.white, Color(red: 0.99, green: 0.92, blue: 0.88)],
                                     center: .topLeading, startRadius: 1, endRadius: 60))
                .frame(width: 56, height: 56)
                .shadow(color: Color(red: 0.86, green: 0.66, blue: 1).opacity(0.40), radius: 16)
                .offset(x: 232, y: 17)
            Canvas { context, size in
                let right = size.width
                var ridge = Path()
                ridge.move(to: CGPoint(x: -3, y: 82))
                ridge.addCurve(to: CGPoint(x: right + 4, y: 39),
                               control1: CGPoint(x: 85, y: 69), control2: CGPoint(x: 167, y: 88))
                var hill = ridge
                hill.addLine(to: CGPoint(x: right + 5, y: size.height))
                hill.addLine(to: CGPoint(x: -5, y: size.height))
                hill.closeSubpath()
                context.fill(hill, with: .color(Color(red: 0.135, green: 0.12, blue: 0.165)))
                context.stroke(ridge, with: .linearGradient(Gradient(colors: [
                    .clear, Color(red: 0.77, green: 0.63, blue: 0.92), .white, .white.opacity(0.12)
                ]), startPoint: CGPoint(x: 8, y: 80), endPoint: CGPoint(x: right, y: 42)), lineWidth: 1)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct SolidSwitch: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                configuration.label
                Spacer(minLength: 4)
                Capsule()
                    .fill(configuration.isOn ? Color(red: 0.62, green: 0.46, blue: 0.95)
                                             : Color(red: 0.34, green: 0.31, blue: 0.40))
                    .frame(width: 42, height: 22)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white).frame(width: 18, height: 18).padding(2)
                    }
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.14), value: configuration.isOn)
            }
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
        }
    }
}

private struct ActionButton: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(primary ? Color(red: 0.13, green: 0.09, blue: 0.18) : .white)
            .padding(.horizontal, 12)
            .frame(height: 25)
            .background(primary ? Color(red: 0.79, green: 0.71, blue: 1)
                                : Color(red: 0.31, green: 0.27, blue: 0.37), in: RoundedRectangle(cornerRadius: 8))
            .brightness(configuration.isPressed ? -0.12 : 0)
    }
}

@MainActor
private struct BadgeFoldView: View {
    @ObservedObject var model: WindowModel
    private let accent = Color(red: 0.72, green: 0.58, blue: 1)

    var body: some View {
        ZStack {
            EclipseSky()
            VStack(spacing: 0) {
                HStack {
                    Text("BadgeFold")
                        .font(.system(size: 21, weight: .semibold))
                        .tracking(-0.45)
                    Spacer()
                }
                .padding(.top, 20)
                .frame(height: 82)
                Group {
                    if let review = model.review {
                        explanation(review.title, review.message) {
                            Button("Cancel") { model.review = nil }.keyboardShortcut(.cancelAction)
                            Button(review.button) { model.approve() }
                                .buttonStyle(ActionButton(primary: true))
                                .keyboardShortcut(.defaultAction)
                        }
                    } else if let problem = model.problem {
                        explanation("Couldn’t apply setting", problem) {
                            Button("OK") { model.problem = nil }.keyboardShortcut(.defaultAction)
                        }
                    } else if model.showingInfo {
                        explanation("About BadgeFold  " + version,
                                    "Hiding the badge leaves app permissions unchanged. The optional login helper remembers only the Control Center file.") {
                            Button("Done") { model.showingInfo = false }.keyboardShortcut(.cancelAction)
                        }
                    } else if model.offersSetup {
                        explanation("Hide the app control badge?", model.setupMessage) {
                            if model.busy != nil { ProgressView().controlSize(.small) }
                            Button("Options") { model.showingSwitches = true }
                            Button("Hide Badge") { model.setUp() }
                                .buttonStyle(ActionButton(primary: true))
                                .keyboardShortcut(.defaultAction)
                        }
                        .disabled(model.busy != nil)
                    } else {
                        VStack(spacing: 0) {
                            row(.count)
                            separator
                            row(.icon)
                            separator
                            row(.keep)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 134)
            }
            .padding(.horizontal, 21)
            .padding(.bottom, 10)
        }
        .frame(width: 320, height: 226)
        .foregroundStyle(.white)
        .tint(accent)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if model.canRefresh { model.read() }
        }
    }

    private var separator: some View {
        Rectangle().fill(.white.opacity(0.10)).frame(height: 1)
    }

    private func row(_ item: BadgeSetting) -> some View {
        let retry = item == .keep && model.retry
        let outdated = item == .keep && model.needsUpdate
        return HStack(spacing: outdated ? 0 : 12) {
            if outdated {
                Text(item.rawValue).font(.system(size: 14)).fixedSize()
                Spacer(minLength: 8)
                // The switch shows its progress in the same place.
                if model.busy != item {
                    Button("Update…") { model.keep() }
                        .buttonStyle(ActionButton(primary: true))
                        .fixedSize()
                        .help("Install the current login helper")
                }
            } else if retry {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.rawValue).font(.system(size: 14))
                    Button(model.mode == .needsAccess ? "Renew Access…" : "Retry…") { model.keep() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(accent)
                        .help("Resume the login helper")
                }
                .fixedSize()
            }
            Toggle(isOn: Binding(get: { model.isOn(item) }, set: { model.change(item, on: $0) })) {
                if !retry && !outdated {
                    Text(item.rawValue)
                        .font(.system(size: 14, weight: .regular))
                }
                if model.busy == item { ProgressView().controlSize(.small) }
            }
            .toggleStyle(SolidSwitch())
            .accessibilityLabel(item.rawValue)
            .accessibilityHint(item.hint)
            .help(item.hint)
            .fixedSize(horizontal: outdated, vertical: false)
        }
        .disabled(model.busy != nil)
    }

    private func explanation<Buttons: View>(_ title: String, _ detail: String, @ViewBuilder buttons: () -> Buttons) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 14, weight: .semibold))
            ScrollView {
                Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.82))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }.scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 8) {
                Spacer()
                buttons()
            }
            .buttonStyle(ActionButton())
        }
        .padding(.top, 10)
        .padding(.bottom, 4)
    }
}

@MainActor
final class BadgeFoldWindow: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model: WindowModel
    private var window: NSWindow?

    init(_ tool: BadgeFold) { model = WindowModel(tool) }

    static func open(_ tool: BadgeFold) {
        let app = NSApplication.shared
        let controller = BadgeFoldWindow(tool)
        app.setActivationPolicy(.regular)
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let main = NSMenu()
        let appItem = main.addItem(withTitle: "BadgeFold", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: "BadgeFold")
        menu.addItem(withTitle: "About BadgeFold", action: #selector(details), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Refresh", action: #selector(refresh), keyEquivalent: "r").target = self
        menu.addItem(withTitle: "Restore Count Settings…", action: #selector(restore), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Hide BadgeFold", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit BadgeFold", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = menu
        let windows = main.addItem(withTitle: "Window", action: nil, keyEquivalent: "")
        let actions = NSMenu(title: "Window")
        actions.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        actions.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windows.submenu = actions
        NSApp.mainMenu = main
        show()
    }

    @objc private func refresh() {
        if model.canRefresh { model.reload() }
    }
    @objc private func details() {
        guard model.problem == nil, model.review == nil, model.busy == nil else { return }
        model.showingInfo.toggle()
    }
    @objc private func restore() {
        if model.canRefresh { model.restoreCount() }
    }

    private func makeWindow() -> NSWindow {
        let content = NSHostingView(rootView: BadgeFoldView(model: model))
        content.safeAreaRegions = []
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 226),
                              styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isOpaque = true
        window.title = "BadgeFold"
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.contentView = content
        window.delegate = self
        window.center()
        return window
    }

    private func show() {
        if window == nil { window = makeWindow() }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { model.busy == nil }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.busy == nil ? .terminateNow : .terminateCancel
    }

    private static func render(_ window: NSWindow, to target: URL) throws {
        guard let view = window.contentView?.superview else { throw Problem("Missing window") }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 2),
                                         pixelsHigh: Int(view.bounds.height * 2), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
            throw Problem("Missing bitmap")
        }
        rep.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: target)
    }

    // Render a window against isolated fixture data. No protected preferences,
    // screen capture permission, helper registration or real user history.
    static func selfTest() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let clients = (1...5).map { ["client": ["identityKey": "bundle:example.test.\($0)"]] }
        let data = try pack(["version": 1, "clients": clients] as Dict)
        let file = folder.appendingPathComponent("blue.plist")
        try pack(["DisplayInUseState": data, hiddenKey: (1...5).map { "example.test.\($0)" }] as Dict).write(to: file)
        let menu = folder.appendingPathComponent("menu.plist")
        try pack([String: String]()).write(to: menu)
        var tool = BadgeFold(activity: Preference(file: file, domain: file.deletingPathExtension().path, key: hiddenKey),
                             menu: Preference(file: menu, domain: menu.deletingPathExtension().path, key: trackedKey),
                             journal: folder.appendingPathComponent("undo.json"),
                             authorize: { _, _ in throw Problem("Cancelled",code:130) },
                             refresh: {}, hasAccess: { _ in false })
        let session = folder.appendingPathComponent("keep.json")
        tool.keeper = IconKeeper(file: session, install: { _ in throw Problem("Unexpected login item") }, uninstall: {})
        try Undo(icon: .missingEntry).save(tool.journal)
        let controller = BadgeFoldWindow(tool)
        let model = controller.model
        let window = controller.makeWindow()
        window.setFrameOrigin(NSPoint(x: -12000, y: -12000))
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        func snapshot(_ name: String) throws {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.32))
            guard let dest = ProcessInfo.processInfo.environment["BADGEFOLD_PREVIEW_DIR"] else { return }
            try render(window, to: URL(fileURLWithPath: dest).appendingPathComponent(name + ".png"))
        }
        try snapshot("home")
        guard window.isOpaque, window.toolbar == nil else { throw Problem("Unexpected translucent window or toolbar") }
        print("PASS opaque Eclipse window")
        try IconSession(id: UUID(), bookmark: nil, mode: .active, pid: getpid()).save(to: session)
        model.read()
        try snapshot("active")
        guard model.isOn(.keep), !model.retry else { throw Problem("Missing active helper status") }
        try IconSession(id: UUID(), bookmark: nil, mode: .needsAccess).save(to: session)
        model.read()
        try snapshot("renew")
        guard model.retry else { throw Problem("Missing renewal action") }
        model.keep()
        guard model.review?.button == "Review File…" else { throw Problem("Missing file review") }
        model.review = nil
        try FileManager.default.removeItem(at: session)
        model.read()
        print("PASS active helper and renewal states")
        controller.details()
        try snapshot("info")
        controller.details()
        guard model.canRefresh else { throw Problem("Could not return from info") }
        print("PASS return from info to settings")
        guard model.isOn(.count) && model.isOn(.icon) && !model.isOn(.keep),
              model.problem == nil && model.review == nil else { throw Problem("Unexpected initial state") }
        print("PASS app opens without an access request")
        for item in BadgeSetting.allCases {
            model.change(item, on: !model.isOn(item))
            guard let step = model.review, model.busy == nil, step.arguments.last == "--prompt",
                  step.button == "Review File…" else {
                throw Problem("Missing permission review")
            }
            try snapshot(item.rawValue)
            model.review = nil
            print("PASS review and cancel " + item.rawValue)
        }
        model.change(.icon, on: false)
        model.approve()
        func waitForCompletion() throws {
            let end = Date(timeIntervalSinceNow: 5)
            while model.busy != nil && Date() < end {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.03))
            }
            if model.busy != nil || model.problem != nil { throw Problem(model.problem ?? "Test command timed out") }
        }
        try waitForCompletion()
        guard model.isOn(.icon) else { throw Problem("Cancelled file access changed a switch") }
        print("PASS permission cancellation leaves icon setting intact")
        var allowed = tool
        allowed.hasAccess = { _ in true }
        let direct = WindowModel(allowed)
        func verifyChange(_ item: BadgeSetting, _ desired: Bool) throws {
            direct.change(item, on: desired)
            if direct.review != nil { direct.approve() }
            let end = Date(timeIntervalSinceNow: 5)
            while direct.busy != nil && Date() < end {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.03))
            }
            guard direct.problem == nil && direct.busy == nil && direct.isOn(item) == desired else {
                throw Problem(direct.problem ?? "Switch failed: " + item.rawValue)
            }
        }
        for item in [BadgeSetting.count, .icon] {
            try verifyChange(item, false)
            try verifyChange(item, true)
            try verifyChange(item, false)
            print("PASS switch round trip on temporary preferences: " + item.rawValue)
        }
        guard window.frame.size == NSSize(width: 320, height: 226) else { throw Problem("Window size") }
        print("PASS compact native window, \(window.frame.size)")
        window.orderOut(nil)
        try testSetup(folder.appendingPathComponent("new-mac"), clients: data)
    }

    // A Mac where nothing was ever approved. The app and the helper each have to ask.
    // Later, an upgrade of BadgeFold leaves the installed helper outdated.
    private static func testSetup(_ folder: URL, clients: Data) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let blue = folder.appendingPathComponent("blue.plist"), menu = folder.appendingPathComponent("menu.plist")
        try pack(["DisplayInUseState": clients]).write(to: blue)
        try pack([String: String]()).write(to: menu)
        let session = folder.appendingPathComponent("helper.json")
        var asked: [String] = []
        var refuse = ""
        var outdated = false
        func ask(_ name: String) throws {
            asked.append(name)
            if refuse == name { throw Problem("Cancelled", code: 130) }
        }
        var tool = BadgeFold(activity: Preference(file: blue, domain: blue.deletingPathExtension().path, key: hiddenKey),
                             menu: Preference(file: menu, domain: menu.deletingPathExtension().path, key: trackedKey),
                             journal: folder.appendingPathComponent("undo.json"),
                             authorize: { url, _ in try ask(url.lastPathComponent); return url },
                             refresh: {}, hasAccess: { _ in false })
        tool.keeper = IconKeeper(file: session, install: { _ in
            guard var started = try IconSession.load(session), started.bookmark == Data([7]) else {
                throw Problem("The helper started without its own approval")
            }
            started.mode = .active
            started.pid = getpid()
            try started.save(to: session)
            var undo = try Undo.load(folder.appendingPathComponent("undo.json"))
            undo.icon = .missingEntry
            try undo.save(folder.appendingPathComponent("undo.json"))
        }, uninstall: {
            asked.append("remove")
            if refuse == "remove" { throw Problem("Test removal failure") }
            outdated = false
        }, approve: { try ask("helper"); return Data([7]) }, needsUpdate: { outdated })
        let controller = BadgeFoldWindow(tool)
        let model = controller.model
        func finish() throws {
            let end = Date(timeIntervalSinceNow: 10)
            while model.busy != nil && Date() < end { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.03)) }
            if model.busy != nil || model.problem != nil { throw Problem(model.problem ?? "Setup timed out") }
        }
        func snapshot(_ name: String) throws {
            guard let dest = ProcessInfo.processInfo.environment["BADGEFOLD_PREVIEW_DIR"] else { return }
            let window = controller.makeWindow()
            window.setFrameOrigin(NSPoint(x: -12000, y: -12000))
            window.makeKeyAndOrderFront(nil)
            defer { window.orderOut(nil) }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.32))
            try render(window, to: URL(fileURLWithPath: dest).appendingPathComponent(name + ".png"))
        }
        guard model.offersSetup, model.setupMessage.contains("Allow both times"), asked.isEmpty else {
            throw Problem("Missing one-button setup")
        }
        print("PASS a new Mac offers one button and says macOS will ask twice")
        try snapshot("setup")
        refuse = "blue.plist"
        model.setUp()
        try finish()
        guard asked == ["blue.plist"], model.offersSetup else { throw Problem("Cancelling did not stop the setup") }
        print("PASS cancelling the first dialog changes nothing and offers the button again")
        refuse = "helper"
        model.setUp()
        try finish()
        guard model.isOn(.count), !model.isOn(.keep), !model.offersSetup else { throw Problem("Unexpected partial setup") }
        print("PASS cancelling the second dialog keeps the count hidden and shows the switches")
        model.change(.count, on: false)
        model.approve()
        try finish()
        guard !model.isOn(.count), !model.offersSetup else { throw Problem("The switches closed while in use") }
        print("PASS turning the last switch off keeps the switches open")
        model.showingSwitches = false
        (asked, refuse) = ([], "")
        model.setUp()
        try finish()
        guard asked == ["blue.plist", "helper"], BadgeSetting.allCases.allSatisfy(model.isOn) else {
            throw Problem("Setup asked for \(asked)")
        }
        print("PASS one button hides both with two approvals")

        // The update removes the old helper before macOS asks about the new one.
        func upgrade(_ mode: IconMode = .active) throws {
            try IconSession(id: UUID(), bookmark: Data([1]), mode: mode, pid: getpid(), registeredVersion: "1.0.0").save(to: session)
            (asked, refuse, outdated) = ([], "", true)
            model.read()
        }
        for mode in [IconMode.paused, .needsAccess, .failed, .active] {
            try upgrade(mode)
            guard model.needsUpdate, !model.retry, model.isOn(.keep) else { throw Problem("No update offered while \(mode)") }
        }
        try snapshot("update")
        model.keep()
        guard model.review?.button == "Update", asked.isEmpty else { throw Problem("Missing update review") }
        try snapshot("update-review")
        model.review = nil
        guard model.needsUpdate, model.isOn(.keep), asked.isEmpty else { throw Problem("Cancelling the review changed the helper") }
        print("PASS an outdated helper offers an update and changes nothing before it is confirmed")
        func update() throws {
            model.keep()
            model.approve()
            let end = Date(timeIntervalSinceNow: 10)
            while model.busy != nil && Date() < end { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.03)) }
            guard model.busy == nil else { throw Problem("Update timed out") }
        }
        try update()
        guard model.problem == nil, asked == ["remove", "helper"], !model.needsUpdate,
              BadgeSetting.allCases.allSatisfy(model.isOn) else { throw Problem(model.problem ?? "The update ran \(asked)") }
        print("PASS one confirmation replaces the helper and keeps every setting")
        try upgrade()
        refuse = "remove"
        try update()
        guard asked == ["remove"], model.problem == "Test removal failure", model.needsUpdate else {
            throw Problem("A failed removal is not offered again")
        }
        (model.problem, refuse) = (nil, "")
        try update()
        guard model.problem == nil, !model.needsUpdate, BadgeSetting.allCases.allSatisfy(model.isOn) else {
            throw Problem(model.problem ?? "Could not finish an interrupted update")
        }
        print("PASS an interrupted update can be finished from the same button")
        try upgrade()
        refuse = "helper"
        try update()
        guard asked == ["remove", "helper"], !model.isOn(.keep), model.isOn(.icon), !model.needsUpdate,
              model.problem?.contains("Turn on Reapply after unlock") == true else { throw Problem("Missing advice after a declined update") }
        try snapshot("update-cancelled")
        (model.problem, refuse) = (nil, "")
        model.change(.keep, on: true)
        model.approve()
        try finish()
        guard BadgeSetting.allCases.allSatisfy(model.isOn) else { throw Problem("The switch did not finish the update") }
        print("PASS declining the macOS dialog explains how to finish, and the switch does it")
        // With nothing else hidden, that switch still has to be on screen.
        model.change(.count, on: false)
        model.approve()
        try finish()
        try Undo().save(folder.appendingPathComponent("undo.json"))
        model.showingSwitches = false
        try upgrade()
        refuse = "helper"
        try update()
        model.problem = nil
        guard !BadgeSetting.allCases.contains(where: model.isOn), !model.offersSetup else {
            throw Problem("Declining the update closed the switches")
        }
        print("PASS the switches stay open during an update")
    }
}
