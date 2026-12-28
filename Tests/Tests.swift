import Darwin
import Foundation

// Exercise the entire path from a command or switch, through scoped bookmarks and
// CFPreferences, to a fake refresh. No test calls a login service or terminates a process.
@main
struct Tests {
    static let fm = FileManager.default
    static let indicator = "com.apple.accessibility.AXVisualSupportAgent"
    static let denied = "MenuBarDeniedLiveActivityBundleIDs"

    static func check(_ title: String, _ predicate: @autoclosure () throws -> Bool) throws {
        guard try predicate() else { throw Problem("Failed: " + title) }
        print("PASS " + title)
    }

    static func reject(_ title: String, code: Int32? = nil, _ body: () throws -> Void) throws {
        do { try body() }
        catch let error as Problem where code == nil || code == error.code { print("PASS " + title); return }
        throw Problem("Expected to refuse: " + title)
    }

    static func pack(_ value: Any) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
    }

    static func plist(_ url: URL) throws -> [String: Any] {
        try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as! [String: Any]
    }

    final class Fixture {
        let root: URL
        var engine: Engine!
        var requests = [URL]()
        var steps = [ChangeStep]()
        var refreshes = 0
        var refreshOK = true
        var cancel: Int?
        var selected: URL?
        var file: URL { engine.folder.appendingPathComponent("com.apple.MenuBar.plist") }
        var journal: URL { engine.support.appendingPathComponent("restore.json") }
        var oldApps: URL { root.appendingPathComponent("old-apps.plist") }
        var oldMenu: URL { root.appendingPathComponent("old-menu.plist") }
        var session: URL { engine.support.appendingPathComponent("helper-session.json") }

        init(_ parent: URL) throws {
            root = parent.appendingPathComponent(UUID().uuidString)
            engine = Engine(fixture: root, request: { [unowned self] target, _ in
                self.requests.append(target)
                if self.cancel == self.requests.count { throw Problem.cancelled }
                return self.selected ?? target
            }, refresh: { [unowned self] in self.refreshes += 1; return self.refreshOK })
            try fm.createDirectory(at: engine.folder, withIntermediateDirectories: true)
        }

        func prepareUpgrade() throws {
            try fm.createDirectory(at: engine.support, withIntermediateDirectories: true)
            let ids = (1...6).map { "test.\($0)" }
            let old: [String: Any] = ["added": ids, "removeEmptyList": false, "icon": "missingEntry"]
            try JSONSerialization.data(withJSONObject: old).write(to: journal)
            try Data("saved grants".utf8).write(to: session)
            let clients = ids.prefix(5).map { ["client": ["identityKey": "bundle:" + $0]] }
            let data = try pack(["version": 1, "clients": clients] as [String: Any])
            try pack([LegacyUndo.clients: ids + ["manual"], "DisplayInUseState": data] as [String: Any]).write(to: oldApps)
            let location = ["bundle": ["_0": indicator]]
            let record: [String: Any] = ["isAllowed": false, "location": location, "menuItemLocations": [location]]
            try pack([LegacyUndo.tracked: pack([location, record] as [Any]), "other": 12] as [String: Any]).write(to: oldMenu)
            engine.legacy.hasAccess = { [unowned self] in self.requests.contains($0) }
        }

        @discardableResult func set(_ value: Bool, _ prompt: Bool = true) throws -> BadgeStatus {
            try engine.tool.setHidden(value, prompt) { [unowned self] in self.steps.append($0) }
        }
    }

    static func ordinary(_ parent: URL) throws {
        let f = try Fixture(parent)
        try check("opening is read only", f.engine.read() == BadgeStatus() && f.requests.isEmpty && !fm.fileExists(atPath: f.engine.support.path))
        try reject("a script without access does not open a dialog", code: 77) { try f.set(true, false) }
        try check("a denied script does not install anything", !fm.fileExists(atPath: f.engine.support.path))
        try check("one switch applies the requested setting", f.set(true) == BadgeStatus(hidden: true))
        try check("one folder approval, one refresh", f.requests == [f.engine.folder] && f.steps == [.menuAccess, .saving, .refreshing] && f.refreshes == 1)
        try check("the written file has only the single intended preference", try (plist(f.file) as NSDictionary).isEqual(to: [denied: [indicator]]))
        try check("the grant is private", try fm.attributesOfItem(atPath: f.engine.bookmark.path)[.posixPermissions] as? Int == 0o600)
        let fresh = Engine(fixture: f.root, request: { _, _ in fatalError("Unexpected dialog") }, refresh: { fatalError("Unexpected refresh") })
        try check("a new app instance can restore the grant", fresh.read() == BadgeStatus(hidden: true))
        try check("hide is idempotent without another prompt or refresh", fresh.tool.setHidden(true, false) { _ in }.hidden == true)
        try check("show is a direct reversible change", fresh.tool.setHidden(false, false) { _ in }.hidden == false)
        try check("the reopened app reflects the other instance", f.engine.read().hidden == false && !f.engine.legacy.isPending())
        try check("there is no login item or helper", fm.contentsOfDirectory(atPath: f.engine.support.path) == ["menu-bar.bookmark"])
        f.refreshOK = false
        let failure = try f.set(true)
        try check("a failed refresh preserves the saved result and explains how to finish",
                  failure.hidden == true && failure.note?.contains("Log out") == true && f.requests.count == 1)
        try Data("bad bookmark".utf8).write(to: f.engine.bookmark)
        try check("a lost grant never reports success", f.engine.read().hidden == nil && f.engine.read().note != nil)
        try reject("a lost grant blocks scripted changes", code: 77) { try f.set(false, false) }
        try check("a lost grant can be renewed directly", f.set(false).hidden == false && f.requests.count == 2)
        try check("a valid bookmark never permits an alternate path", try {
            let alternate = try Fixture(parent)
            try fm.createDirectory(at: alternate.engine.support, withIntermediateDirectories: true)
            try fm.copyItem(at: f.engine.bookmark, to: alternate.engine.bookmark)
            return try alternate.engine.read().hidden == nil
        }())
    }

    static func upgrade(_ parent: URL) throws {
        for number in 1...3 {
            let f = try Fixture(parent)
            try f.prepareUpgrade()
            let saved = try [f.journal, f.session, f.oldApps, f.oldMenu].map { try Data(contentsOf: $0) }
            try check("the previous install is recognized", f.engine.read().migration && f.requests.isEmpty)
            f.cancel = number
            try reject("cancel approval \(number)", code: 130) { try f.set(true) }
            try check("cancelling \(number) preserves old settings and all records",
                      try [f.journal, f.session, f.oldApps, f.oldMenu].map { try Data(contentsOf: $0) } == saved
                      && f.refreshes == 0 && !fm.fileExists(atPath: f.file.path) && !fm.fileExists(atPath: f.engine.bookmark.path))
        }
        let f = try Fixture(parent)
        try f.prepareUpgrade()
        let result = try f.set(true)
        try check("migration ends with the new setting on", result == BadgeStatus(hidden: true))
        try check("only the new folder and two old files were requested", f.requests == [f.engine.folder, f.oldApps, f.oldMenu])
        try check("access precedes all writes and the single refresh", f.steps == [.menuAccess, .previousAccess, .previousAccess, .saving, .refreshing])
        try check("old changes are undone but manual choices survive", try plist(f.oldApps)[LegacyUndo.clients] as? [String] == ["manual"]
                  && plist(f.oldMenu)["other"] as? Int == 12)
        try check("old approvals are untouched", try Data(contentsOf: f.session) == Data("saved grants".utf8))
        try check("subsequent actions need no migration dialogs", f.set(false).hidden == false && f.requests.count == 3 && f.refreshes == 1)
        let rollback = try Fixture(parent)
        try rollback.prepareUpgrade()
        rollback.engine.legacy.hasAccess = { _ in false }
        try reject("revocation during upgrade is surfaced", code: 77) { try rollback.set(true) }
        try check("a failed migration rolls back the new entry and keeps the old record", try !MenuBar(folder: rollback.engine.folder).isHidden()
                  && rollback.engine.legacy.isPending() && rollback.refreshes == 0)
        let active = try Fixture(parent)
        try active.prepareUpgrade()
        active.engine.legacy.registered = { _ in true }
        try reject("an active older installation cannot race this app") { try active.set(true) }
        try check("no new approval or setting with old job active", active.requests.isEmpty && !fm.fileExists(atPath: active.file.path))
    }

    static func guards(_ parent: URL) throws {
        let f = try Fixture(parent)
        f.selected = parent
        try reject("a broader folder is never accepted", code: 77) { try f.set(true) }
        try check("a different folder grants nothing", !fm.fileExists(atPath: f.engine.bookmark.path))
        let lock = open(f.engine.support.path, O_RDONLY | O_DIRECTORY)
        guard lock >= 0 && flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw Problem("Test lock unavailable.") }
        defer { close(lock) }
        try reject("overlapping actions cannot interleave", code: 75) { try f.set(true) }
        let missing = try Fixture(parent)
        try fm.removeItem(at: missing.engine.folder)
        try reject("a missing menu folder never opens a broader picker") { try missing.set(true) }
        try check("no picker for a missing folder", missing.requests.isEmpty)
        let linked = try Fixture(parent)
        try fm.createDirectory(at: linked.engine.support.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: linked.engine.support, withDestinationURL: f.root)
        try reject("a linked support folder is not used") { try linked.set(true) }
        var signals: [Refresh.Component] = []
        try check("both system UI components refresh after a change",
                  Refresh.refresh { signals.append($0); return true } && signals == [.menu, .controls])
        signals = []
        try check("a failed first refresh leaves Control Center alone",
                  !Refresh.refresh { signals.append($0); return false } && signals == [.menu])
    }

    static func commands() throws {
        let tool = BadgeFold(read: { BadgeStatus(migration: true) }, setHidden: { _, _, _ in fatalError("Unexpected change") })
        let noApps: () -> String = { fatalError("Unexpected lookup") }
        try check("a preview anticipates the upgrade", try Command(["hide", "--dry-run"]).run(tool, apps: noApps).contains("Earlier BadgeFold"))
        try check("apps is read only", try Command(["apps"]).run(tool) { "Example" } == "Example")
        for value in [["hide", "icon"], ["show", "test.app"], ["--prompt"], ["hide", "--full-disk-access"], ["hide", "--prompt", "--dry-run"],
                      ["show", "-psn_123"], ["--gui", "--tui"], ["stop"], ["hide", "--prompt", "--prompt"]] {
            try reject("unsupported command cannot change the global switch", code: 64) { _ = try Command(value) }
        }
        guard case .window = try Launch([], fromFinder: true, interactive: false),
              case .window = try Launch([], interactive: true, typed: true, desktop: true),
              case .terminal = try Launch([], interactive: true, typed: true, desktop: false),
              case .command(let status) = try Launch([], interactive: false, typed: false),
              case .command(let script) = try Launch(["hide"], typed: false, desktop: true),
              case .command(let manual) = try Launch(["hide"], typed: true, desktop: true)
        else { throw Problem("Launch dispatch mismatch") }
        try check("only locally typed changes ask automatically", status.action == .status && !script.prompt && manual.prompt)
        try reject("remote prompts are blocked", code: 77) { _ = try Launch(["show", "--prompt"], desktop: false) }
        let root = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(".build")
        try check("the command resolves the signed app bundle", Launch.application(for: root.appendingPathComponent("badgefold"))?.path
                  == root.appendingPathComponent("BadgeFold.app").resolvingSymlinksInPath().path)
    }

    static func main() {
        do {
            let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
            try fm.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? fm.removeItem(at: root) }
            try ordinary(root)
            try upgrade(root)
            try guards(root)
            try commands()
        } catch { print("FAIL", error.localizedDescription); exit(1) }
    }
}
