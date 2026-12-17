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
    static func main() throws {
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
        let menu = try pref("icon", key: trackedKey, fields: [trackedKey: try pack(other), "unrelated": "yes"])
        let journal = root.appendingPathComponent("restore.json")
        var grants: [URL] = []
        var refreshed = 0
        var cancel = false
        let tool = BadgeFold(activity: live, menu: menu, journal: journal, authorize: { target, folder, _ in
            if cancel { throw Problem("Cancelled") }
            guard target.path == (folder ? root : live.file).path else { throw Problem("Bad picker target") }
            grants.append(target)
            return target
        }, refresh: { refreshed += 1 }, hasAccess: { _ in false })
        func run(_ args: String...) throws {
            let prompt = args.contains("--dry-run") ? [] : ["--prompt"]
            try tool.run(Command(args + prompt))
        }
        func press(_ keys: [Key], _ ui: inout Menu) throws {
            for key in keys { _ = try ui.handle(key) }
        }
        var ui = try Menu(tool)
        let plain = Screen(columns: 70, lines: 24, color: false)
        let home = plain.render(ui)
        try check("home hides IDs and app names", home.contains("BadgeFold") && !home.contains("org.sample") && !home.contains("One"))
        try check("small terminal offers a safe escape", Screen(columns: 20, lines: 6, color: false).render(ui).contains("Resize"))
        try check("no color option", !home.contains("\u{1b}[38;5"))
        try check("control characters in labels are inert", !Screen.fit("abc\u{1b}]foo",width: 10).contains("\u{1b}"))
        try press([.up], &ui)
        try check("selection wraps", ui.cursor == ui.rows.count - 1)
        try press([.down, .enter, .enter], &ui)
        try check("Return cannot open a permission dialog", ui.page == .review && grants.isEmpty && refreshed == 0)
        try check("review identifies the explicit permission key", plain.render(ui).contains("p Open permission dialog"))
        try press([.back, .prompt], &ui)
        try check("cancel and stray P leave settings alone", ui.page == .home && grants.isEmpty)
        try check("quit leaves the TUI", try !ui.handle(.quit))
        try rejected("default CLI refuses protected changes") { try tool.run(Command(["hide"])) }
        try rejected("CLI icon command never prompts by default") { try tool.run(Command(["icon", "hide"])) }
        try rejected("invalid prompt combination") { _ = try Command(["--dry-run","--prompt","hide"]) }
        try check("CLI didn't show a dialog", grants.isEmpty)
        try press([.down, .down, .enter, .space, .enter], &ui)
        try check("review just the marked app", ui.steps.first?.args == ["hide","org.sample.one"])
        try press([.back], &ui)
        try run("hide", "--dry-run")
        try run("icon", "hide", "--dry-run")
        try run("restore")
        try run("icon", "restore")
        try rejected("invalid flag") { try run("hide", "--unknown") }
        try rejected("unknown app rejected before writing") { try run("hide", "org.invalid") }
        cancel = true
        try rejected("cancelled picker") { try run("hide") }
        cancel = false
        try check("dry run and cancellation leave no trace", grants.isEmpty && !FileManager.default.fileExists(atPath: journal.path))
        try run("hide", "org.sample.one")
        try check("hide selected app", try Activity(live.read()).hidden == ["org.sample.one"])
        try press([.reload, .enter, .prompt], &ui)
        try run("hide", "--dry-run")
        try check("no refresh in preview", refreshed == 2)
        try run("hide")
        try check("refresh stale badge without prompting again", refreshed == 3 && grants.count == 2)
        try check("second apply deduplicates, repeated command is a no-op", try Activity(live.read()).hidden == ["org.sample.one", "/bin/two"] && grants == [live.file, live.file])
        try run("restore")
        try check("restore removes originally absent key", try (live.read() as NSDictionary).isEqual(to: original) && refreshed == 4)
        try live.write(from: nil, to: ["prior"] as NSArray)
        try press([.reload, .down, .enter, .prompt], &ui)
        try check("separate consent for the second setting", ui.steps.count == 1 && ui.steps.first?.args == ["icon","hide"] && grants.last == live.file)
        try press([.enter], &ui)
        try check("Enter still cannot open the second panel", grants.last == live.file)
        try press([.prompt], &ui)
        try check("hide both from the menu", try MenuItems(menu.read()).allowed == false && grants.last?.path == root.path)
        try press([.up, .enter, .up, .enter, .prompt, .prompt], &ui)
        try check("restore both from the menu", try MenuItems(menu.read()).allowed == nil && Activity(live.read()).hidden == ["prior"])
        try run("hide")
        let previous = try Activity(live.read()).hidden
        try live.write(from: previous as NSArray, to: (previous + ["later"]) as NSArray)
        try run("icon", "hide")
        try check("small icon only, separate grant", try MenuItems(menu.read()).allowed == false && grants.last?.path == root.path)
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
        try check("prior access skips permission windows", direct.page == .home && grants.count == previousGrants && direct.readOnlyList)
        try trusted.run(Command(["restore"]))
        try check("undo does not require a dialog when authorized", grants.count == previousGrants && (try Activity(live.read()).hidden) == ["prior","later"])
        try check("external icon opt-out remains unmanaged", try MenuItems(menu.read()).allowed == false && Undo.load(journal).icon == nil)
    }
}
