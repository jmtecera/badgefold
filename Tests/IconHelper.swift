import Foundation

// Run the fixture outside the signed app so tests never register a real login item.
private struct FixtureLoginItem {
    let label: String
    let plist: URL
    let executable: URL
    var domain: String { "gui/\(getuid())" }

    private func launchctl(_ args: [String]) throws -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    func register(_: UUID) throws {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: executable.path) else { throw Problem("Install BadgeFold before enabling the helper.") }
        try fm.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        let source = URL(fileURLWithPath: "Helper").appendingPathComponent(HelperStore.label + ".plist")
        guard var job = try unpack(Data(contentsOf: source)) as? Dict else { throw Problem("Invalid agent") }
        job["Label"] = label
        job.removeValue(forKey: "BundleProgram")
        job["ProgramArguments"] = [executable.path, "icon", "watch"]
        let bytes = try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
        try bytes.write(to: plist, options: .withoutOverwriting)
        do {
            guard try launchctl(["bootstrap", domain, plist.path]) else {
                throw Problem("Couldn’t start BadgeFold. Check Login Items & Extensions.")
            }
        } catch {
            try? fm.removeItem(at: plist)
            throw error
        }
    }

    func unregister() throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: plist.path) {
            try fm.removeItem(at: plist)
        }
        if try launchctl(["print", "\(domain)/\(label)"]) {
            guard try launchctl(["bootout", "\(domain)/\(label)"]) else {
                throw Problem("Keep mode is off. Couldn’t unload the login item.")
            }
        }
    }
}

// End-to-end test with a single transient launchd job and a synthetic plist.
// Keep the job and its input in an isolated test directory, never LaunchAgents.
@main
struct IconHelperTest {
    static func expect(_ name: String, _ ok: @autoclosure () throws -> Bool) throws {
        guard try ok() else { throw Problem("Failed: \(name)") }
        print("PASS " + name)
    }

    static func main() {
        do { try run() }
        catch { print("FAIL", error); exit(1) }
    }

    static func run() throws {
        let executable = Bundle.main.executableURL!
        let base = executable.deletingLastPathComponent()
        guard base.lastPathComponent.hasPrefix("badgefold-test-") else {
            throw Problem("Run via make test-helper.")
        }
        let prefs = base.appendingPathComponent("Preferences")
        let file = prefs.appendingPathComponent("test.plist")
        let menu = Preference(file: file, domain: file.deletingPathExtension().path, key: trackedKey)
        let state = base.appendingPathComponent("icon-keep.json")
        let journal = base.appendingPathComponent("restore.json")
        let item = FixtureLoginItem(label: "com.github.jmtecera.\(base.lastPathComponent)",
                                 plist: base.appendingPathComponent("test.plist"), executable: executable)
        let keeper = IconKeeper(file: state, install: item.register, uninstall: item.unregister)
        let tool = BadgeFold(activity: menu, menu: menu, journal: journal,
            authorize: { _, _ in throw Problem("Unexpected picker") },
            refresh: { fatalError("Unexpected activity change") }, keeper: keeper)
        if CommandLine.arguments.count > 1 {
            guard Array(CommandLine.arguments.dropFirst()) == ["icon", "watch"],
                  let current = try IconSession.load(state), tool.hasSavedIconAccess else { exit(1) }
            IconMonitor(tool: tool, id: current.id).run()
            return
        }

        try FileManager.default.createDirectory(at: prefs, withIntermediateDirectories: true)
        try pack(["unrelated": 42]).write(to: file)
        let other = prefs.appendingPathComponent("other.plist")
        let renamed = prefs.appendingPathComponent("renamed.plist")
        try pack(["unrelated": true]).write(to: other)
        let grant = try IconFileAccess.create(for: other)
        try expect("another file in the same folder is rejected", IconFileAccess.open(grant, for: file) == nil)
        try FileManager.default.moveItem(at: other, to: renamed)
        try expect("a bookmark following a rename cannot authorize the old path",
                   IconFileAccess.open(grant, for: other) == nil)
        try expect("parent folder cannot be granted", (try? IconFileAccess.create(for: prefs)) == nil)
        let oldGrant = try prefs.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        try expect("legacy directory approval is never used for the file", IconFileAccess.open(oldGrant, for: file) == nil)
        try expect("no helper before opt-in", tool.iconMode == .off)
        // The old schema is read only while migrating an existing opt-in.
        let old = IconSession(id: UUID(), bookmark: nil, legacyFolder: oldGrant)
        try JSONEncoder().encode(old).write(to: state)
        try expect("existing helper migrates", try tool.reconcileIcon(session: old.id, check: .reapply) == .active)
        let migrated = try IconSession.load(state)!
        try expect("legacy folder bookmark discarded", migrated.legacyFolder == nil && migrated.bookmark != nil)
        try expect("narrowed bookmark verifies", tool.hasSavedIconAccess)
        try tool.run(Command(["icon","restore"]))
        try expect("migration preserves undo", try menu.read()[trackedKey] == nil)
        defer { try? keeper.stop() }
        let setup = BadgeFold(activity: menu, menu: menu, journal: journal, authorize: { target, _ in
            guard target == file else { throw Problem("Expected the icon file only") }
            return target
        }, refresh: tool.refresh, hasAccess: { _ in false }, keeper: keeper)
        try setup.run(Command(["icon", "keep", "--prompt"]))
        let before = try IconSession.load(state)!
        try expect("separate worker resolved the bookmark", before.pid != getpid() && tool.iconMode == .active)
        try expect("initial icon apply", try MenuItems(menu.read()).allowed == false)
        let previous = try Data(contentsOf: journal)

        // Replace the inode, keeping the current bytes. A watcher left attached
        // to the old file would miss subsequent writes to the same path.
        for pass in 1...2 {
            let replacement = base.appendingPathComponent("replacement.plist")
            try Data(contentsOf: file).write(to: replacement)
            try expect("atomic replacement \(pass)", rename(replacement.path, file.path) == 0)
            Thread.sleep(forTimeInterval: 1)
            try expect("file bookmark resolves after replacement \(pass)", tool.hasSavedIconAccess)
            let current = try MenuItems(menu.read())
            // macOS can either re-enable the icon or drop its record.
            let reset = pass == 1 ? try current.updated(true) : nil
            try menu.write(from: current.original as NSData?, to: reset as NSData?)
            // Finish well before the 60-second timer so polling can't mask a
            // missing file watcher. Wait for the last verified write to finish.
            for _ in 0..<60 {
                let allowed = try MenuItems(menu.read()).allowed
                if reset == nil && allowed == true { throw Problem("Repair briefly enabled the missing icon") }
                if allowed == false { break }
                Thread.sleep(forTimeInterval: 0.1)
            }
            try tool.locked(wait: true) {
                try expect("worker corrected reset after rearm \(pass)", try MenuItems(menu.read()).allowed == false)
            }
        }

        // Reload after repeated replacements as a later login would.
        try item.unregister()
        try item.register(before.id)
        for _ in 0..<100 {
            let restarted = try IconSession.load(state)
            if restarted?.pid != before.pid && tool.iconMode == .active { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        try expect("fresh process resumed saved approval", try IconSession.load(state)?.pid != before.pid &&
                   tool.iconMode == .active && MenuItems(menu.read()).allowed == false)
        try expect("original undo data preserved", try Data(contentsOf: journal) == previous)
        try expect("unrelated key preserved", try menu.read()["unrelated"] as? Int == 42)
        try tool.run(Command(["icon", "restore"]))
        try expect("restore removes helper and opt-in", tool.iconMode == .off && !tool.hasSavedIconAccess &&
                   !FileManager.default.fileExists(atPath: item.plist.path) && !FileManager.default.fileExists(atPath: state.path))
        try expect("restore removes temporary entry", try menu.read()[trackedKey] == nil)
        try expect("late event ignored", try tool.reconcileIcon(session: before.id, check: .reapply) == .off)
        try expect("no writes after restore", try menu.read()[trackedKey] == nil)
    }
}
