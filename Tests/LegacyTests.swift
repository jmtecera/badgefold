import Foundation

// A separate, synthetic Library for every scenario. Legacy uses path-based
// preference domains and no login or notification services for these fixtures.
@main
private enum LegacyTests {
    static let fm = FileManager.default
    static let location = ["bundle": ["_0": "com.apple.accessibility.AXVisualSupportAgent"]]
    static let other: [Any] = [["bundle": ["_0": "app.b"]], ["metadata": "untouched"]]
    static let item: [String: Any] = ["location": location, "menuItemLocations": [location], "isAllowed": false]

    struct Fixture {
        let library: URL
        let file: URL
        let menu: URL
        let support: URL
        var journal: URL { support.appendingPathComponent("restore.json") }
        var session: URL { support.appendingPathComponent("helper-session.json") }
        var tool: Legacy { Legacy(fixture: library) }

        init(_ root: URL) throws {
            library = root.appendingPathComponent(UUID().uuidString).appendingPathComponent("Library")
            support = library.appendingPathComponent("Application Support/BadgeFold")
            file = library.appendingPathComponent("old-apps.plist")
            menu = library.appendingPathComponent("old-menu.plist")
            for folder in [support, file.deletingLastPathComponent(), menu.deletingLastPathComponent()] {
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            }
        }

        func record(_ ids: [String] = ["app.a"], icon: String? = "missingEntry", remove: Bool = true) throws {
            var info: [String: Any] = ["added": ids, "removeEmptyList": remove]
            info["icon"] = icon
            try JSONSerialization.data(withJSONObject: info).write(to: journal)
        }

        func write(_ ids: [String], entries: [Any] = other + [location, item]) throws {
            let clients = [["client": ["identityKey": "bundle:app.a", "displayName": "A\npp"]],
                           ["client": ["identityKey": "path:/b", "displayName": "B"]]]
            let state: [String: Any] = ["clients": clients, "version": 1]
            try pack([LegacyUndo.clients: ids, "DisplayInUseState": pack(state), "extra": 7] as [String: Any]).write(to: file)
            try pack([LegacyUndo.tracked: pack(entries), "other": true] as [String: Any]).write(to: menu)
        }

        func metadata(_ url: URL) throws -> [String: Any] {
            try LegacyUndo.unpack(Data(contentsOf: url)) as! [String: Any]
        }
        func rows() throws -> NSArray {
            try LegacyUndo.unpack(metadata(menu)[LegacyUndo.tracked] as! Data) as! NSArray
        }
        func ids() throws -> [String]? { try metadata(file)[LegacyUndo.clients] as? [String] }
    }

    static func check(_ title: String, _ predicate: @autoclosure () throws -> Bool) throws {
        guard try predicate() else { throw Problem("Failed: " + title) }
        print("PASS " + title)
    }

    static func reject(_ title: String, _ operation: () throws -> Void) throws {
        do { try operation() } catch is Problem { print("PASS " + title); return }
        throw Problem("Expected a refusal: " + title)
    }

    static func pack(_ value: Any) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
    }

    static func upgrade(_ root: URL) throws {
        let f = try Fixture(root)
        try check("a new library requires no legacy access", !f.tool.isPending() && f.tool.targets().isEmpty)
        try f.tool.restore()
        try f.write(["/b", "app.a", "new.app"])
        try f.record()
        let approval = Data("saved approval".utf8)
        try approval.write(to: f.session)
        var tool = f.tool
        tool.registered = { label in label.hasSuffix(".helper.reapply") }
        try check("checking migration status does not inspect the job", tool.isPending())
        try reject("a registered helper cannot race the migration") { _ = try tool.targets() }
        try reject("a helper that returned during access also blocks the write") { try tool.restore() }
        tool.registered = { _ in false }
        var grants = Set<URL>()
        tool.hasAccess = { grants.contains($0) }
        try check("only Control Center can need upgrade access", tool.targets() == [f.menu])
        let appsBefore = try Data(contentsOf: f.file)
        let original = try Data(contentsOf: f.journal)
        try reject("missing Control Center access stops the upgrade") { try tool.restore() }
        try check("no partial restore before all grants", try f.ids() == ["/b", "app.a", "new.app"] && Data(contentsOf: f.journal) == original)
        grants.insert(f.menu)
        try check("grants eliminate every remaining picker", tool.targets().isEmpty)
        try check("the app list marks current mutes and sanitizes names",
                  tool.appList() == "A pp  [app.a]  (Live Activity off)\nB  [/b]  (Live Activity off)")
        try check("hiding shows all known mutes including old BadgeFold choices",
                  tool.activityHelp(hidden: true, previous: ["app.a"]).apps == ["A pp", "B"])
        try check("restoring points only to apps the old version muted",
                  tool.activityHelp(hidden: false, previous: ["app.a"]).apps == ["A pp"])
        try tool.restore()
        try check("Control Center is restored without changing the app list",
                  try Data(contentsOf: f.file) == appsBefore && f.rows().isEqual(to: other))
        try check("other keys survive the icon change", try f.metadata(f.menu)["other"] as? Bool == true)
        try check("an unregistered helper and its approvals are left alone", try Data(contentsOf: f.session) == approval)
        let backups = try fm.contentsOfDirectory(at: f.support, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix("restore-before-") }
        try check("the original journal is archived byte for byte", try backups.count == 1 && Data(contentsOf: backups[0]) == original)
        try tool.restore()
        try check("migration runs only once", try !tool.isPending() && tool.targets().isEmpty)
    }

    static func partial(_ root: URL) throws {
        for remove in [false, true] {
            let f = try Fixture(root)
            try f.write(["app.a"], entries: [location, item])
            try f.record(icon: remove ? "missingKey" : "missingEntry", remove: remove)
            try check("earlier per-app changes need manual attention", f.tool.activityHelp(hidden: false, previous: ["app.a"]).manual)
            try f.tool.restore()
            try check("even writable Live Activity settings are untouched", try f.ids() == ["app.a"])
            let fields = try f.metadata(f.menu)
            try check("the original empty or missing menu key is restored", try remove ? fields[LegacyUndo.tracked] == nil : f.rows().count == 0)
        }
        let onlyMenu = try Fixture(root)
        var richer = item
        richer["extra"] = 9
        try onlyMenu.write(["app.a"], entries: [location, richer])
        try onlyMenu.record([], icon: "allowed")
        var scoped = onlyMenu.tool
        scoped.hasAccess = { _ in false }
        try check("icon-only upgrades need just Control Center", scoped.targets() == [onlyMenu.menu])
        try onlyMenu.tool.restore()
        richer["isAllowed"] = true
        try check("an existing entry keeps its metadata", try onlyMenu.rows().isEqual(to: [location, richer]) && onlyMenu.ids() == ["app.a"])
        let disabled = try Fixture(root)
        try disabled.write(["app.a"])
        try disabled.record(icon: "disabled")
        var blue = disabled.tool
        blue.hasAccess = { _ in false }
        try check("a pre-disabled icon needs no approval", try blue.targets().isEmpty)
        try disabled.tool.restore()
        try check("a pre-disabled icon stays disabled", try disabled.rows().isEqual(to: other + [location, item]))
        let stale = try Fixture(root)
        try stale.write(["app.b"], entries: other)
        try stale.record()
        var reader = stale.tool
        reader.hasAccess = { _ in false }
        try check("an already restored setting needs no write access", reader.targets().isEmpty)
        try reader.restore()
        try check("stale settings are not recreated", try stale.ids() == ["app.b"] && stale.rows().isEqual(to: other))
    }

    static func failures(_ root: URL) throws {
        let malformed = try Fixture(root)
        try Data("{}".utf8).write(to: malformed.journal)
        try reject("a malformed backup cannot authorize a restore") { try malformed.tool.restore() }
        let linked = try Fixture(root)
        try linked.record()
        try fm.linkItem(at: linked.journal, to: linked.session)
        try reject("hard-linked journals are rejected") { _ = try linked.tool.targets() }
        let redirected = try Fixture(root)
        try redirected.record()
        try fm.createSymbolicLink(at: redirected.file, withDestinationURL: linked.journal)
        try reject("a linked app list is never read") { _ = try redirected.tool.appList() }
        try check("a linked app list never causes an access request", redirected.tool.targets().isEmpty)
        let linkedMenu = try Fixture(root)
        try linkedMenu.record()
        try fm.createSymbolicLink(at: linkedMenu.menu, withDestinationURL: linked.journal)
        try reject("a linked Control Center preference is rejected") { _ = try linkedMenu.tool.targets() }
        var extra = item
        extra["other"] = 4
        for entries: [Any] in [[location, extra], [location, item, location, item], [location], [location, ["isAllowed": 0]]] {
            let f = try Fixture(root)
            try f.write(["app.a"], entries: entries)
            try f.record()
            try reject("an ambiguous icon record cannot be removed") { try f.tool.restore() }
            try check("preflight leaves both the undo history and settings intact", try f.tool.isPending() && f.ids() == ["app.a"] && f.rows().isEqual(to: entries))
        }

        let f = try Fixture(root)
        try f.write(["app.a"])
        try f.record()
        var tool = f.tool
        tool.hasAccess = { file in
            // Simulate an independent change after preflight.
            if file == f.menu { try! pack(["different": 1]).write(to: f.menu, options: .atomic) }
            return true
        }
        try reject("a concurrent edit cannot be overwritten") { try tool.restore() }
        try check("a conflict preserves the journal, app list and concurrent edit", try f.tool.isPending() && f.ids() == ["app.a"] && f.metadata(f.menu)["different"] as? Int == 1)
    }

    static func main() throws {
        setvbuf(stdout, nil, _IOLBF, 0)
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try upgrade(root)
        try partial(root)
        try failures(root)
    }
}
