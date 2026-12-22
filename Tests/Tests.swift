import Foundation

func check(_ description: String, _ test: @autoclosure () throws -> Bool) throws {
    guard try test() else { throw Problem("Test failed: " + description) }
    print("PASS \(description)")
}
func rejected(_ description: String, _ operation: () throws -> Void) throws {
    do { try operation() }
    catch is Problem { print("PASS \(description)"); return }
    throw Problem("Expected rejection: " + description)
}

@main
struct Tests {
    static func testIconChecks() throws {
        for agent in [iconID, "com.apple.MenuBarAgent"] {
            try check("launching \(agent) only checks the preference", IconCheck.onLaunch(of: agent) == .repair)
        }
        try check("unrelated launches are ignored",
                  IconCheck.onLaunch(of: nil) == nil && IconCheck.onLaunch(of: "org.example") == nil)
        // A final value of false alone wouldn't catch a brief visible interval.
        try check("routine checks leave a hidden icon alone", IconCheck.repair.visibilityChanges(from: false).isEmpty)
        try check("routine checks hide a reset or missing entry without first enabling it",
                  IconCheck.repair.visibilityChanges(from: true) == [false] &&
                  IconCheck.repair.visibilityChanges(from: nil) == [false])
        try check("unlock still refreshes an already hidden setting",
                  IconCheck.reapply.visibilityChanges(from: false) == [true, false])
    }

    static func testDelayedWrites() throws {
        var time: TimeInterval = 0
        var sleeps = 0
        func wait(_ interval: TimeInterval) { time += interval; sleeps += 1 }
        try check("immediate preference writes need no delay",
                  Preference.waitForSave(now: { time }, sleep: wait) { true } && sleeps == 0)
        for step in 1...2 {
            let savedAt = time + 10
            try check("background preference write \(step) can take ten seconds",
                      Preference.waitForSave(now: { time }, sleep: wait) { time >= savedAt })
        }
        try check("startup covers both writes and launch time",
                  time >= 20 && time < Preference.changeTimeout && Preference.changeTimeout < Preference.startupTimeout)
        let deadline = time + Preference.saveTimeout
        try check("a missing write still times out without spinning",
                  !Preference.waitForSave(now: { time }, sleep: wait) { false } && time == deadline && sleeps < 200)
    }

    static func testLaunch() throws {
        let build = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build")
        let app = build.appendingPathComponent("BadgeFold.app").resolvingSymlinksInPath()
        try check("the command symlink opens its containing app",
                  Launch.application(for: build.appendingPathComponent("badgefold"))?.path == app.path)
        guard let bundle = Bundle(url: app), let icon = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
              let resources = bundle.resourceURL else { throw Problem("Missing app icon metadata") }
        try check("the login item's parent contains the Eclipse icon",
                  bundle.bundleIdentifier == "com.github.jmtecera.badgefold" && icon == "BadgeFold.icns" &&
                  Data(contentsOf: resources.appendingPathComponent(icon)).prefix(4) == Data("icns".utf8))
        let helper = app.appendingPathComponent("Contents/Helpers/\(HelperStore.name)")
        let agent = helper.appendingPathComponent("Contents/Library/LaunchAgents/\(HelperStore.label).plist")
        guard let job = try unpack(Data(contentsOf: agent)) as? Dict,
              let program = job["BundleProgram"] as? String, let args = job["ProgramArguments"] as? [String] else {
            throw Problem("Missing bundled login item")
        }
        try check("the login item launches this bundle's executable",
                  job["Label"] as? String == HelperStore.label && HelperStore.label != IconLoginItem.bundledLabel &&
                  job["Program"] == nil && helper.appendingPathComponent(program).path == Bundle(url: helper)?.executableURL?.path)
        try check("the separate worker has fixed arguments", args == ["BadgeFoldHelper", "icon", "watch"])
        try rejected("the main app cannot start a worker") { _ = try Launch(["icon", "watch"], fromFinder: true) }
        try check("a standalone executable does not open its enclosing directory",
                  Launch.application(for: build.appendingPathComponent("tests")) == nil)
        guard case .window = try Launch([], fromFinder: true, interactive: false) else {
            throw Problem("Finder didn't open the window")
        }
        print("PASS Finder opens the window")
        let id = UUID()
        try rejected("main app no longer handles legacy worker sessions") {
            _ = try Launch(["icon", "watch", id.uuidString], fromFinder: true)
        }
        try rejected("malformed worker arguments are rejected") {
            _ = try Launch(["icon", "watch", "invalid"], fromFinder: true)
        }
        guard case .command(let command) = try Launch(["status"], interactive: true) else {
            throw Problem("Status opened a user interface")
        }
        try check("explicit status stays in the shell", command.action == .status)
    }

    static func testLoginUpgrade(_ root: URL, _ tool: BadgeFold) throws {
        let legacy = root.appendingPathComponent("old.plist")
        let login = IconLoginItem(legacyPlist: legacy)
        let state = root.appendingPathComponent("opt-in.json")
        let id = UUID()
        let grant = Data([5, 2])
        let args = ["/test/bin/badgefold", "icon", "watch", id.uuidString]
        let raw = try pack(["Label": IconLoginItem.legacyLabel, "ProgramArguments": args] as Dict)
        try raw.write(to: legacy)
        try check("the migration recognizes an existing opt-in", try login.legacyData(matching: id) == raw)
        try rejected("a different helper session is left alone") { _ = try login.legacyData(matching: UUID()) }
        try IconSession(id: id, bookmark: grant, mode: .active, pid: getpid()).save(to: state)
        var calls = 0
        var fail = true
        var client = tool
        client.keeper = IconKeeper(file: state, install: { workerID in
            calls += 1
            guard !fail, workerID == id else { throw Problem("Test registration failure") }
            if login.hasLegacyJob { try FileManager.default.removeItem(at: legacy) }
            guard var enrolled = try IconSession.load(state), enrolled.bookmark == grant else {
                throw Problem("Lost approval during upgrade")
            }
            enrolled.mode = .active
            enrolled.pid = getpid()
            try enrolled.save(to: state)
        }, uninstall: { throw Problem("Must not uninstall the active helper before migration") },
           hasLegacyJob: { login.hasLegacyJob })
        try client.run(Command(["icon", "keep", "--dry-run"]))
        try check("a preview leaves the old registration untouched", calls == 0 && login.hasLegacyJob)
        try rejected("login upgrade failure is reported") { try client.run(Command(["icon", "keep"])) }
        try check("failed migration preserves the running helper and bookmark",
                  try client.iconMode == .active && IconSession.load(state)?.bookmark == grant && Data(contentsOf: legacy) == raw)
        fail = false
        try client.run(Command(["icon", "keep"]))
        try client.run(Command(["icon", "keep"]))
        try check("repeat keep migrates once without granting new access",
                  try calls == 2 && !login.hasLegacyJob && client.iconMode == .active && IconSession.load(state)?.id == id)
        for oldVersion in [nil, "0.5.2"] as [String?] {
            let before = calls
            try IconSession(id: id, bookmark: grant, mode: .active, pid: getpid(), registeredVersion: oldVersion).save(to: state)
            let preview = try client.run(Command(["icon", "keep", "--dry-run"]))
            try check("a bundled upgrade preview leaves registration alone", preview.contains(version) && calls == before)
            try client.run(Command(["icon", "keep"]))
            try client.run(Command(["icon", "keep"]))
            let updated = try IconSession.load(state)
            try check("an older bundled helper refreshes once and keeps its file approval",
                      calls == before + 1 && updated?.registeredVersion == HelperStore.revision && updated?.bookmark == grant)
        }
    }

    static func testStableHandoff(_ root: URL, _ tool: BadgeFold) throws {
        let prior = root.appendingPathComponent("versioned.json")
        let file = root.appendingPathComponent("fixed.json")
        let old = IconSession(id: UUID(), bookmark: nil, mode: .active, pid: getpid(), registeredVersion: "0.5.3")
        try old.save(to: prior)
        let original = try Data(contentsOf: prior)
        var fail = true
        var retired = 0
        var registrations = 0
        var client = tool
        let opaqueGrant = Data([11, 17, 23])
        let keeper = IconKeeper(file: file, install: { id in
            registrations += 1
            if fail { throw Problem("Test handoff failure") }
            guard var session = try IconSession.load(file), session.id == id else { throw Problem("Missing opt-in") }
            session.mode = .active
            session.pid = getpid()
            try session.save(to: file)
        }, uninstall: { throw Problem("Test unregister failure") }, previousFile: prior, retirePrevious: {
            if FileManager.default.fileExists(atPath: prior.path) {
                retired += 1
                try FileManager.default.removeItem(at: prior)
            }
        })
        client.keeper = keeper
        try rejected("a failed handoff reports the failure") { try client.run(Command(["icon", "keep"])) }
        try check("the old session survives a failed handoff unchanged",
                  try Data(contentsOf: prior) == original && !FileManager.default.fileExists(atPath: file.path)
                  && retired == 0 && keeper.mode == .active)
        fail = false
        try client.run(Command(["icon", "keep"]))
        try check("confirmed startup retires just the previous worker",
                  try retired == 1 && keeper.currentFile == file && IconSession.load(file)?.id == old.id)
        try client.run(Command(["icon", "keep"]))
        try check("ordinary upgrades leave the stable registration alone", registrations == 2)
        let paused = IconSession(id: UUID(), bookmark: opaqueGrant, mode: .paused, registeredVersion: HelperStore.revision)
        try paused.save(to: file)
        try client.run(Command(["icon", "keep"]))
        try check("the helper can reclaim its approval even if the parent cannot resolve it",
                  try IconSession.load(file)?.bookmark == opaqueGrant && !client.hasSavedIconAccess)
        try old.save(to: prior)
        try rejected("a failed stop reports the cleanup problem") { try keeper.stop() }
        try check("stop clears both opt-ins even after interrupted migration",
                  retired == 2 && keeper.mode == .off && !FileManager.default.fileExists(atPath: prior.path))
    }

    static func testHelperUpdate(_ root: URL, _ tool: BadgeFold) throws {
        let directory = root.appendingPathComponent("support")
        let store = HelperStore(directory: directory, payload: root)
        let info = store.app.appendingPathComponent("Contents/Info.plist")
        try check("no helper means no update", !store.needsUpdate)
        try FileManager.default.createDirectory(at: info.deletingLastPathComponent(), withIntermediateDirectories: true)
        try pack(["CFBundleVersion": "1.0.0"]).write(to: info)
        var client = tool
        client.keeper = IconKeeper(file: store.state, install: { _ in fatalError("Unexpected registration") },
                                   uninstall: { fatalError("Unexpected removal") }, store: store)
        try IconSession(id: UUID(), bookmark: Data([9]), mode: .paused, registeredVersion: "1.0.0").save(to: store.state)
        let before = try Data(contentsOf: store.state)
        for args in [["status"], ["icon", "keep", "--dry-run"]] {
            let message = try client.run(Command(args))
            try check("older fixed helper gets update steps in \(args.joined(separator: " "))",
                      message.contains("badgefold icon stop") && message.contains("badgefold icon keep --prompt"))
        }
        try rejected("keep cannot replace an installed older helper in place") {
            try client.run(Command(["icon", "keep", "--prompt"]))
        }
        try check("update advice leaves the existing opt-in untouched", try Data(contentsOf: store.state) == before)
        try FileManager.default.removeItem(at: store.state)
        try check("an interrupted update is still recommended",
                  try client.run(Command(["status"])).contains(HelperStore.updateInstructions))
        try pack(["CFBundleVersion": HelperStore.revision]).write(to: info)
        try check("current helper needs no reinstall", !store.needsUpdate)
    }

    // On a new Mac, people often approve the small icon first and the helper after.
    // The first approval belongs to BadgeFold or Terminal. The helper needs its own.
    static func testHelperApproval(_ root: URL, _ tool: BadgeFold) throws {
        let file = root.appendingPathComponent("separate.json")
        let grant = Data([4, 2])
        var asked = 0
        var refuse = true
        var client = tool
        client.hasAccess = { _ in true }
        client.keeper = IconKeeper(file: file, install: { id in
            guard var session = try IconSession.load(file), session.id == id else { throw Problem("Missing opt-in") }
            session.mode = session.bookmark == grant ? .active : .needsAccess
            session.pid = getpid()
            try session.save(to: file)
        }, uninstall: {}, approve: {
            asked += 1
            if refuse { throw Problem("Cancelled", code: 130) }
            return grant
        })
        var ui = try Menu(client)
        for key in [Key.down, .down, .down, .enter] { _ = try ui.handle(key) }
        try check("terminal access is never presented as helper access", ui.steps.first?.args == ["icon", "keep"] &&
                  ui.steps.first?.needsAccess == true && asked == 0)
        try check("preview says the helper needs its own approval",
                  try client.run(Command(["icon", "keep", "--dry-run"])).contains("own approval") && asked == 0)
        try rejected("cancelled helper approval is reported") { try client.run(Command(["icon", "keep", "--prompt"])) }
        try check("cancelled helper approval leaves login off", asked == 1 && client.iconMode == .off &&
                  !FileManager.default.fileExists(atPath: file.path))
        refuse = false
        try client.run(Command(["icon", "keep", "--prompt"]))
        try check("the helper asks for its own file even when the terminal already has it",
                  asked == 2 && client.iconMode == .active && client.helperBookmark == grant)
        try client.run(Command(["icon", "keep", "--prompt"]))
        try check("an active helper never asks again", asked == 2)
        try client.run(Command(["icon", "stop"]))
    }

    static func main() throws {
        try testIconChecks()
        try testDelayedWrites()
        try testLaunch()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("test-badgefold-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func pref(_ name: String, key: String, fields: Dict) throws -> Preference {
            let url = root.appendingPathComponent(name + ".plist")
            try pack(fields).write(to: url)
            return Preference(file: url, domain: url.deletingPathExtension().path, key: key)
        }
        let clients: [Dict] = [
            ["client": ["identityKey": "bundle:org.sample.one", "displayName": "One"]],
            ["client": ["identityKey": "path:/bin/two", "displayName": "Two"]],
            ["client": ["identityKey": "bundle:org.sample.one", "displayName": "One"]]
        ]
        let activity = try pack(["version": 1, "clients": clients] as Dict)
        let original: Dict = ["DisplayInUseState": activity, "unrelated": 15]
        let live = try pref("blue", key: hiddenKey, fields: original)
        let other: [Any] = [["bundle": ["_0": "org.example"]], ["isAllowed": true, "newSetting": 42] as Dict]
        let otherData = try pack(other)
        let menu = try pref("icon", key: trackedKey, fields: [trackedKey: otherData, "unrelated": "yes"])
        let journal = root.appendingPathComponent("restore.json")
        var requests: [URL] = []
        var grants: [URL] = []
        var refreshed = 0
        var cancel = false
        let tool = BadgeFold(activity: live, menu: menu, journal: journal, authorize: { target, _ in
            requests.append(target)
            guard [live.file.path, menu.file.path].contains(target.path) else {
                throw Problem("Bad picker target")
            }
            if cancel { throw Problem("Cancelled") }
            grants.append(target)
            return target
        }, refresh: { refreshed += 1 }, hasAccess: { _ in false })
        try testLoginUpgrade(root, tool)
        try testStableHandoff(root, tool)
        try testHelperUpdate(root, tool)
        try testHelperApproval(root, tool)
        func run(_ args: String...) throws {
            let prompt = args.contains("--dry-run") ? [] : ["--prompt"]
            try tool.run(Command(args + prompt))
        }
        func press(_ keys: [Key], _ ui: inout Menu) throws {
            for key in keys { _ = try ui.handle(key) }
        }
        var ui = try Menu(tool)
        let plain = Screen(columns: 70, lines: 24, color: false)
        let compact = Screen(columns: 30, lines: 9, color: false)
        let home = plain.render(ui)
        try check("home hides IDs and app names", home.contains("BadgeFold") && !home.contains("org.sample") && !home.contains("One"))
        try check("small terminal offers a safe escape", Screen(columns: 20, lines: 6, color: false).render(ui).contains("Resize"))
        try check("no color option", !home.contains("\u{1b}[38;5"))
        try check("control characters in labels are inert", !Screen.fit("abc\u{1b}]foo", width: 10).contains("\u{1b}"))
        try press([.up], &ui)
        try check("selection wraps", ui.cursor == ui.rows.count - 1)
        try press([.down, .enter], &ui)
        try check("a review comes before any permission dialog", ui.page == .review && requests.isEmpty && refreshed == 0)
        try check("review says what macOS asks and which key continues",
                  plain.render(ui).contains("Click Allow in its dialog.") && plain.render(ui).contains("↵ Continue") &&
                  compact.render(ui).contains("Then click Allow.") && compact.render(ui).contains("Esc Back"))
        try press([.space, .other], &ui)
        try check("other keys never open a dialog", ui.page == .review && requests.isEmpty)
        try press([.back, .prompt], &ui)
        try check("cancel and stray P leave settings alone", ui.page == .home && requests.isEmpty)
        try press([.down, .down, .enter, .space, .enter], &ui)
        try check("review just the marked app", ui.steps.first?.args == ["hide", "org.sample.one"])
        try press([.back, .up, .enter], &ui)
        try check("keep review names a single file on compact terminals",
                  ui.steps.first?.args == ["icon", "keep"] && compact.render(ui).contains("One Control Center file") && requests.isEmpty)
        try press([.back], &ui)
        try check("quit leaves the TUI", try !ui.handle(.quit))
        let status = try tool.run(Command(["status"]))
        try check("CLI lists unique apps and IDs", status.contains("2 apps") &&
                  status.contains("One  [org.sample.one]") && status.contains("Two  [/bin/two]"))
        try check("status is plain text", !status.contains("\u{1b}"))
        let control = [["client": ["identityKey": "bundle:test", "displayName": "A\u{1b}B"]]]
        let names = try Activity(["DisplayInUseState": try pack(["version": 1, "clients": control] as Dict)])
        try check("control characters are inert in app names", names.apps["test"] == "A B")
        try check("login helper is opt-in", tool.iconMode == .off && !tool.hasSavedIconAccess &&
                  status.contains("Keep icon hidden: off"))
        try check("preview reports blocked access without a dialog",
                  try tool.run(Command(["icon", "keep", "--dry-run"])).contains("approval needed"))
        try tool.run(Command(["icon", "stop", "--dry-run"]))
        try rejected("stop never accepts a picker request") { _ = try Command(["icon", "stop", "--prompt"]) }
        try rejected("keep needs explicit approval without access") { try tool.run(Command(["icon", "keep"])) }
        try check("no icon or count writes during status, previews or denied keep",
                  try MenuItems(menu.read()).original == otherData &&
                  (live.read() as NSDictionary).isEqual(to: original) &&
                  !FileManager.default.fileExists(atPath: journal.path) && grants.isEmpty && refreshed == 0)
        try rejected("default CLI refuses protected changes") { try tool.run(Command(["hide"])) }
        try rejected("CLI icon command never prompts by default") { try tool.run(Command(["icon", "hide"])) }
        try rejected("invalid prompt combination") { _ = try Command(["--dry-run","--prompt","hide"]) }
        try rejected("status never accepts a picker request") { _ = try Command(["status", "--prompt"]) }
        try check("CLI didn't request a dialog", requests.isEmpty)
        let preview = try tool.run(Command(["hide", "org.sample.one", "--dry-run"]))
        try check("preview only the requested app", preview.contains("One") && !preview.contains("Two"))
        try run("hide", "--dry-run")
        try run("icon", "hide", "--dry-run")
        try run("restore")
        try run("icon", "restore")
        try rejected("show requires explicit IDs") { _ = try Command(["show"]) }
        try rejected("show cannot unmute unknown clients") { try tool.run(Command(["show", "unknown"])) }
        try rejected("invalid flag") { try run("hide", "--unknown") }
        try rejected("unknown app rejected before writing") { try run("hide", "org.invalid") }
        cancel = true
        try rejected("cancelled picker") { try run("hide") }
        cancel = false
        try check("dry run and cancellation leave no trace", grants.isEmpty && !FileManager.default.fileExists(atPath: journal.path))
        try run("hide", "org.sample.one")
        try check("hide selected app", try Activity(live.read()).hidden == ["org.sample.one"])
        try run("hide")
        try run("hide", "--dry-run")
        try check("no refresh in preview", refreshed == 2)
        try run("hide")
        try check("refresh stale badge without prompting again", refreshed == 3 && grants.count == 2)
        try check("second apply deduplicates, repeated command is a no-op", try Activity(live.read()).hidden == ["org.sample.one", "/bin/two"] && grants == [live.file, live.file])
        try run("restore")
        try check("restore removes originally absent key", try (live.read() as NSDictionary).isEqual(to: original) && refreshed == 4)
        try live.write(from: nil, to: ["prior"] as NSArray)
        try run("hide")
        try check("count approval grants only the activity file", grants.last == live.file)
        let countGrants = grants.count
        try rejected("count approval cannot authorize the small icon") { try tool.run(Command(["icon", "hide"])) }
        try check("icon remains unchanged without approval", try MenuItems(menu.read()).original == otherData && grants.count == countGrants)
        try run("icon", "hide")
        try check("one-time hide only grants the icon file", try MenuItems(menu.read()).allowed == false &&
                  grants.last == menu.file)
        let afterSingleHide = try tool.run(Command(["status"]))
        try check("one-time changes do not opt into a login helper", tool.iconMode == .off && afterSingleHide.contains("hide requested"))
        let beforePreview = try Data(contentsOf: journal)
        let grantCount = grants.count
        try tool.run(Command(["icon", "keep", "--dry-run"]))
        try tool.run(Command(["icon", "stop", "--dry-run"]))
        try check("helper previews preserve an existing undo record",
                  try Data(contentsOf: journal) == beforePreview && grants.count == grantCount &&
                  MenuItems(menu.read()).allowed == false)
        try run("restore")
        try run("icon", "restore")
        try check("one-time restore only grants the icon file", grants.last == menu.file)
        try check("restore both settings from the CLI", try MenuItems(menu.read()).allowed == nil && Activity(live.read()).hidden == ["prior"])
        try press([.reload, .down, .enter, .prompt], &ui)
        try check("separate consent for the second setting",
                  ui.steps.count == 1 && ui.steps.first?.args == ["icon", "hide"] && grants.last == live.file)
        let beforeIcon = requests.count
        try press([.enter], &ui)
        try check("Return continues to the announced dialog, once", requests.count == beforeIcon + 1)
        try check("hide both from the menu", try MenuItems(menu.read()).allowed == false &&
                  grants.last == menu.file && ui.readOnlyList)
        try press([.up, .enter, .up, .enter, .prompt, .prompt], &ui)
        try check("restore both from the menu", try MenuItems(menu.read()).allowed == nil &&
                  Activity(live.read()).hidden == ["prior"] && !FileManager.default.fileExists(atPath: journal.path))
        try run("hide")
        let previous = try Activity(live.read()).hidden
        try live.write(from: previous as NSArray, to: (previous + ["later"]) as NSArray)
        try run("icon", "hide")
        try check("small icon only, separate grant", try MenuItems(menu.read()).allowed == false && grants.last == menu.file)
        try run("restore")
        try check("preserve existing and subsequent opt-outs", try Activity(live.read()).hidden == ["prior", "later"])
        try check("blue restore leaves icon undo intact", try Undo.load(journal).icon == .missingEntry)
        try run("icon", "restore")
        let restored = try menu.read()
        try check("icon round trip preserves unrelated records", try (unpack(restored[trackedKey] as! Data) as! NSArray).isEqual(to: other) && restored["unrelated"] as? String == "yes")
        try check("no stale undo", !FileManager.default.fileExists(atPath: journal.path))
        let explicit: [Any] = [["bundle": ["_0": iconID]], ["isAllowed": true, "extra": "keep"] as Dict]
        try menu.write(from: restored[trackedKey] as? NSData, to: try pack(explicit) as NSData)
        try run("icon", "hide")
        try run("icon", "restore")
        try check("existing icon metadata survives", try (unpack(menu.read()[trackedKey] as! Data) as! NSArray).isEqual(to: explicit))
        try rejected("unknown menu format") { _ = try MenuItems([trackedKey: try pack([1])]) }
        try rejected("bad opt-out list") { _ = try Activity([hiddenKey: ["id", 2] as [Any]]) }
        try rejected("invalid activity version") { _ = try Activity(["DisplayInUseState": try pack(["version": 2])]) }
        try rejected("stale write blocked") { try live.write(from: nil, to: ["lost"] as NSArray) }
        try check("saved opt-outs still intact", try Activity(live.read()).hidden == ["prior", "later"])
        let locked = open(root.path, O_RDONLY | O_DIRECTORY)
        try check("can lock restore directory", locked >= 0 && flock(locked, LOCK_EX | LOCK_NB) == 0)
        try rejected("blocked parallel edits") { try run("hide") }
        close(locked)
        let mismatch = BadgeFold(
            activity: Preference(file: live.file, domain: menu.domain, key: hiddenKey),
            menu: menu, journal: journal, authorize: tool.authorize, refresh: tool.refresh)
        try rejected("mismatched preferences service") { try mismatch.run(Command(["hide"])) }
        try check("no undo after cleanly rejected write", !FileManager.default.fileExists(atPath: journal.path))
        let disabled = try MenuItems(menu.read()).updated(false)!
        try menu.write(from: menu.read()[trackedKey] as? NSData, to: disabled as NSData)
        try run("icon", "hide")
        try run("icon", "restore")
        let previousGrants = grants.count
        var trusted = tool
        trusted.hasAccess = { _ in true }
        var direct = try Menu(trusted)
        try press([.enter, .prompt], &direct)
        try check("explicit review even with prior access", direct.page == .review && grants.count == previousGrants)
        try press([.enter], &direct)
        try check("Return applies an approved change without a dialog",
                  direct.page == .home && grants.count == previousGrants && direct.readOnlyList)
        try trusted.run(Command(["restore"]))
        var hasFile = true
        var revoked = tool
        revoked.hasAccess = { _ in hasFile }
        var surprise = try Menu(revoked)
        try press([.enter], &surprise)
        hasFile = false
        try press([.enter], &surprise)
        try check("access lost after a review never opens an unannounced dialog",
                  try grants.count == previousGrants && Activity(live.read()).hidden == ["prior", "later"] &&
                  surprise.page == .home && surprise.notice.contains("approval"))
        try trusted.run(Command(["hide", "--dry-run"]))
        try check("preview with prior access makes no changes", try Activity(live.read()).hidden == ["prior", "later"] && grants.count == previousGrants)
        try trusted.run(Command(["hide"]))
        try check("prior access skips permission windows", try Activity(live.read()).pending([]).isEmpty && grants.count == previousGrants)
        try trusted.run(Command(["restore"]))
        try check("undo does not require a dialog when authorized", grants.count == previousGrants && (try Activity(live.read()).hidden) == ["prior","later"])
        try check("external icon opt-out remains unmanaged", try MenuItems(menu.read()).allowed == false && Undo.load(journal).icon == nil)
        let sessionFile = root.appendingPathComponent("keep.json")
        var starts = 0
        var stops = 0
        let keeper = IconKeeper(file: sessionFile, install: { _ in starts += 1 }, uninstall: { stops += 1 })
        var client = trusted
        client.keeper = keeper
        var blocked = tool
        blocked.keeper = keeper
        let legacy = Data(#"{"added":[],"removeEmptyList":false,"icon":"missingEntry"}"#.utf8)
        try legacy.write(to: journal)
        try check("preview distinguishes terminal access from the login helper",
                  try client.run(Command(["icon", "keep", "--dry-run"])).contains("terminal has access"))
        try check("legacy undo does not turn on login", try Undo.load(journal).icon == .missingEntry && client.iconMode == .off)
        try rejected("no automatic file window") { try blocked.run(Command(["icon", "keep"])) }
        try check("denial never installs a helper", starts == 0 && !FileManager.default.fileExists(atPath: sessionFile.path))
        cancel = true
        try rejected("cancelled login helper approval") { try blocked.run(Command(["icon", "keep", "--prompt"])) }
        cancel = false
        try check("persistent mode requests only the icon file", requests.last == menu.file &&
                  requests.allSatisfy { $0 == menu.file || $0 == live.file })
        try check("cancelled file approval leaves helper off", starts == 0 && blocked.iconMode == .off)
        try check("a folder cannot be saved as the icon file", (try? IconFileAccess.create(for: root)) == nil)
        let alias = root.appendingPathComponent("alias.plist")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: menu.file)
        try check("a symlink cannot be saved as the icon file", (try? IconFileAccess.create(for: alias)) == nil)
        let wrongFile = BadgeFold(activity: live, menu: menu, journal: journal,
                                  authorize: { _, _ in live.file }, refresh: {},
                                  hasAccess: { _ in false }, keeper: keeper)
        try rejected("wrong picker result rejected before enrollment") {
            try wrongFile.run(Command(["icon", "keep", "--prompt"]))
        }
        try check("wrong file leaves login and undo untouched", try starts == 0 && blocked.iconMode == .off &&
                  Data(contentsOf: journal) == legacy)
        try keeper.start(bookmark: nil)
        let firstID = try IconSession.load(sessionFile)!.id
        let previousMTime = try FileManager.default.attributesOfItem(atPath: menu.file.path)[.modificationDate] as! Date
        try check("matching preference is left alone", try client.reconcileIcon(session: firstID, check: .repair) == .active)
        try check("ordinary check performs no menu write", try FileManager.default.attributesOfItem(atPath: menu.file.path)[.modificationDate] as? Date == previousMTime)
        try client.run(Command(["icon", "keep"]))
        try check("repeat enable leaves the active job alone", starts == 1 && stops == 0)
        try check("unlock reapplies even when the preference is already false",
                  try client.reconcileIcon(session: firstID, check: .reapply) == .active &&
                  (FileManager.default.attributesOfItem(atPath: menu.file.path)[.modificationDate] as! Date) != previousMTime &&
                  MenuItems(menu.read()).allowed == false)
        try check("existing icon undo survives wake", try Data(contentsOf: journal) == legacy)
        try check("no background prompts on permission loss", try blocked.reconcileIcon(session: firstID, check: .repair) == .needsAccess)
        try check("preview reports expired helper access",
                  try blocked.run(Command(["icon", "keep", "--dry-run"])).contains("needs renewed"))
        try check("status reports lost access", try blocked.run(Command(["status"])).contains("needs access"))
        try check("CLI suggests how to renew permission", try blocked.run(Command(["status"])).contains("icon keep --prompt"))
        var helper = try Menu(blocked)
        try check("compact menu shows expired access", compact.render(helper).contains("Needs access"))
        try press([.down, .down, .down, .enter], &helper)
        try check("TUI offers renewal, restore and stop", helper.page == .helper &&
                  helper.rows.map(\.label) == ["Renew access", "Stop & restore icon", "Stop only"])
        let beforeReview = requests.count
        try press([.enter], &helper)
        try check("renewal is reviewed before any dialog", helper.steps.first?.needsAccess == true &&
                  helper.steps.first?.args == ["icon", "keep"] && blocked.iconMode == .needsAccess &&
                  requests.count == beforeReview)
        try press([.back, .down, .down, .down, .enter, .up, .enter], &helper)
        try check("stopping from the TUI needs no file access",
                  helper.steps.first?.args == ["icon", "stop"] && helper.steps.first?.needsAccess == false)
        try press([.back], &helper)
        let beforeRenew = requests.count
        cancel = true
        try rejected("cancelled renewal") { try blocked.run(Command(["icon", "keep", "--prompt"])) }
        cancel = false
        try check("renewal requests just the original icon file", requests.count == beforeRenew + 1 &&
                  requests.last == menu.file)
        try check("cancelling renewal preserves the session and undo", try blocked.iconMode == .needsAccess &&
                  IconSession.load(sessionFile)?.id == firstID && Data(contentsOf: journal) == legacy)
        try rejected("restore requires access to change the icon") { try blocked.run(Command(["icon", "restore"])) }
        try check("denied restore still disables helper and keeps undo", try client.iconMode == .off && stops == 1 &&
                  Data(contentsOf: journal) == legacy)
        try keeper.start(bookmark: nil)
        let secondID = try IconSession.load(sessionFile)!.id
        try check("previous generation can't update the icon", try client.reconcileIcon(session: firstID, check: .reapply) == .off)
        let savedMenu = try Data(contentsOf: menu.file)
        try FileManager.default.removeItem(at: menu.file)
        try check("temporary missing plist is recoverable", try client.reconcileIcon(session: secondID, check: .repair) == .failed)
        try savedMenu.write(to: menu.file)
        try check("a replaced plist is rechecked", try client.reconcileIcon(session: secondID, check: .repair) == .active)
        try client.run(Command(["icon", "stop"]))
        try check("stop only keeps the last preference and undo", try client.iconMode == .off && stops == 2 &&
                  MenuItems(menu.read()).allowed == false && Data(contentsOf: journal) == legacy)
        try rejected("foreign icon metadata stays intact on restore") { try client.run(Command(["icon","restore"])) }
        try check("preflight skips partial restore", try MenuItems(menu.read()).allowed == false && Data(contentsOf: journal) == legacy)
        let failing = IconKeeper(file: sessionFile, install: { _ in throw Problem("Test failure") }, uninstall: {})
        try rejected("failed registration is reported") { try failing.start(bookmark: nil) }
        try check("no stale opt-in after failed registration", failing.mode == .off)
        let originalGrant = Data([1,2,3])
        try IconSession(id: UUID(), bookmark: originalGrant, mode: .needsAccess).save(to: sessionFile)
        try rejected("failed renewal") { try failing.start(bookmark: nil) }
        try check("old bookmark preserved but paused", try IconSession.load(sessionFile)?.bookmark == originalGrant && failing.mode == .paused)
        try failing.stop()
        try check("stop forgets the bookmark", !FileManager.default.fileExists(atPath: sessionFile.path))
        try check("no picker ever requested a directory", requests.allSatisfy { $0 == menu.file || $0 == live.file })

    }
}
