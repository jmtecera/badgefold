import AppKit
import Darwin
import Foundation
import ServiceManagement

enum IconMode: String, Codable {
    case off, starting, active, needsAccess, failed, paused
}

// This file represents an explicit opt-in. In particular, a restore record
// from an older BadgeFold never starts anything.
struct IconSession: Codable {
    let id: UUID
    var bookmark: Data?
    // 0.5.0 stored a directory. Only the migration reads this field.
    var legacyFolder: Data? = nil
    private enum CodingKeys: String, CodingKey {
        case id, bookmark, mode, pid, started, registeredVersion
        case legacyFolder = "folder"
    }
    var mode: IconMode = .starting
    var pid: Int32?
    var started = Date()
    var registeredVersion: String?

    func save(to url: URL) throws {
        var fileOnly = self
        fileOnly.legacyFolder = nil
        try JSONEncoder().encode(fileOnly).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func load(_ url: URL) throws -> Self? {
        do { return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url)) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }
}

struct IconFileAccess {
    let url: URL
    let bookmark: Data

    static func isRegularFile(_ url: URL) -> Bool {
        var status = stat()
        return url.isFileURL && lstat(url.path, &status) == 0 && (status.st_mode & S_IFMT) == S_IFREG
    }

    static func create(for url: URL) throws -> Data {
        guard isRegularFile(url) else { throw Problem("Select the Control Center preferences file.", code: 77) }
        return try url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private static func resolve(_ data: Data, expected: URL, stale: inout Bool) -> URL? {
        guard let url = try? URL(resolvingBookmarkData: data,
                                 options: [.withSecurityScope, .withoutUI, .withoutMounting],
                                 relativeTo: nil, bookmarkDataIsStale: &stale),
              url.isFileURL, url.standardizedFileURL.path == expected.standardizedFileURL.path,
              url.startAccessingSecurityScopedResource() else { return nil }
        return url
    }

    static func open(_ data: Data?, for file: URL) -> IconFileAccess? {
        guard let data else { return nil }
        var stale = false
        guard let url = resolve(data, expected: file, stale: &stale) else { return nil }
        guard isRegularFile(url), access(url.path, R_OK | W_OK) == 0 else {
            url.stopAccessingSecurityScopedResource()
            return nil
        }
        // Control Center replaces its plist atomically. A bookmark may still
        // resolve at the same path with the stale flag set.
        let renewed = stale ? try? create(for: url) : nil
        return Self(url: url, bookmark: renewed ?? data)
    }

    // Downgrade an already approved 0.5.0 grant once, without showing UI.
    // End the old scope before verifying the new one in the helper.
    static func narrow(_ legacy: Data, to file: URL) -> Data? {
        // If the process already has direct access, don't reopen the folder.
        if access(file.path, R_OK | W_OK) == 0 {
            return try? create(for: file)
        }
        var stale = false
        let directory = file.deletingLastPathComponent()
        guard let old = resolve(legacy, expected: directory, stale: &stale) else { return nil }
        defer { old.stopAccessingSecurityScopedResource() }
        return try? create(for: old.appendingPathComponent(file.lastPathComponent))
    }
}

// Register the agent from inside BadgeFold.app so Login Items can use the
// app's name and icon. Older releases installed a standalone launchd plist.
struct IconLoginItem {
    static let legacyLabel = "com.github.jmtecera.badgefold.icon"
    static let label = "com.github.jmtecera.badgefold.reapply"
    static let plistName = label + ".plist"

    let legacyPlist: URL
    private var service: SMAppService { .agent(plistName: Self.plistName) }
    private var domain: String { "gui/\(getuid())" }
    var hasLegacyJob: Bool { FileManager.default.fileExists(atPath: legacyPlist.path) }

    // launchctl is only needed to retire a pre-bundle agent. For a handoff
    // make sure launchd actually spawned the replacement, not just loaded it.
    private func launchctl(_ args: [String]) throws -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        let output = Pipe()
        p.standardOutput = output
        p.standardError = FileHandle.nullDevice
        try p.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }

    private func waitForBundledWorker() throws {
        let name = "\(domain)/\(Self.label)"
        for _ in 0..<30 {
            if let info = try launchctl(["print", name]), info.contains("state = running"),
               info.contains("parent bundle identifier = com.github.jmtecera.badgefold") { return }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw Problem("Couldn’t start the bundled helper. The old login item was left in place.")
    }

    func legacyData(matching id: UUID?) throws -> Data? {
        guard hasLegacyJob else { return nil }
        guard IconFileAccess.isRegularFile(legacyPlist), let data = try? Data(contentsOf: legacyPlist),
              let job = try unpack(data) as? Dict, job["Label"] as? String == Self.legacyLabel,
              let args = job["ProgramArguments"] as? [String], args.count == 4,
              URL(fileURLWithPath: args[0]).lastPathComponent == "badgefold",
              args[1] == "icon", args[2] == "watch", let oldID = UUID(uuidString: args[3]),
              id == nil || id == oldID else {
            throw Problem("Unrecognized login item. Leaving it alone.")
        }
        return data
    }

    private func removeLegacy(_ bytes: Data) throws {
        guard try legacyData(matching: nil) == bytes else { throw Problem("The old login item changed. Retry.") }
        let name = "\(domain)/\(Self.legacyLabel)"
        if try launchctl(["print", name]) != nil, try launchctl(["bootout", name]) == nil {
            throw Problem("Couldn’t unload BadgeFold’s old login item.")
        }
        try FileManager.default.removeItem(at: legacyPlist)
    }

    func register(_ id: UUID) throws {
        let agent = service
        let old = try legacyData(matching: id)
        guard agent.status != .requiresApproval,
              old == nil || SMAppService.statusForLegacyPlist(at: legacyPlist) != .requiresApproval else {
            throw Problem("Allow BadgeFold in Login Items & Extensions, then retry.")
        }
        do {
            if agent.status == .enabled { try agent.unregister() }
            try agent.register()
        } catch {
            throw Problem("Couldn’t register BadgeFold in Login Items. \(error.localizedDescription)")
        }
        if let old {
            do {
                guard agent.status == .enabled else {
                    throw Problem("Check BadgeFold in Login Items & Extensions.")
                }
                try waitForBundledWorker()
                try removeLegacy(old)
            } catch {
                try? agent.unregister()
                throw error
            }
        }
    }

    func unregister() throws {
        if let old = try legacyData(matching: nil) { try removeLegacy(old) }
        let agent = service
        if agent.status == .enabled || agent.status == .requiresApproval { try agent.unregister() }
    }
}

struct IconKeeper {
    let file: URL
    let install: (UUID) throws -> Void
    let uninstall: () throws -> Void
    let hasLegacyJob: () -> Bool

    init(file: URL, install: @escaping (UUID) throws -> Void, uninstall: @escaping () throws -> Void,
         hasLegacyJob: @escaping () -> Bool = { false }) {
        self.file = file
        self.install = install
        self.uninstall = uninstall
        self.hasLegacyJob = hasLegacyJob
    }

    init(library: URL, directory: URL) {
        let job = IconLoginItem(legacyPlist: library.appendingPathComponent("LaunchAgents/\(IconLoginItem.legacyLabel).plist"))
        self.init(file: directory.appendingPathComponent("icon-keep.json"), install: job.register,
                  uninstall: job.unregister, hasLegacyJob: { job.hasLegacyJob })
    }

    // A running agent may still refer to an older Homebrew Cellar path.
    // Only an explicit keep request should refresh its registration.
    func needsMigration(_ session: IconSession) -> Bool {
        hasLegacyJob() || (session.mode == .active && session.registeredVersion != version)
    }

    var mode: IconMode {
        do {
            guard let session = try IconSession.load(file) else { return .off }
            if session.mode == .starting && Date().timeIntervalSince(session.started) > 10 { return .paused }
            if session.mode == .active {
                guard let pid = session.pid, pid > 0, kill(pid, 0) == 0 else { return .paused }
            }
            return session.mode
        } catch { return .failed }
    }

    func start(bookmark: Data?) throws {
        let previous = try IconSession.load(file)
        let migrating = previous.map(needsMigration) ?? false
        guard mode != .starting && (mode != .active || migrating) else { return }
        // Migration keeps the ID so the existing helper can continue if
        // registering the replacement fails. A fresh opt-in gets a new ID.
        let id = migrating ? (previous?.id ?? UUID()) : UUID()
        let session = IconSession(id: id, bookmark: bookmark, registeredVersion: version)
        do {
            try session.save(to: file)
            try install(session.id)
        } catch {
            if var previous {
                // Preserve the last grant for a retry without claiming it is running.
                if !migrating {
                    previous.mode = .paused
                    previous.pid = nil
                }
                try previous.save(to: file)
            } else {
                try? FileManager.default.removeItem(at: file)
            }
            throw error
        }
    }

    func stop() throws {
        // Clearing intent first makes a queued event harmless, even on a
        // launchctl failure. No helper can recreate an absent session file.
        do { try FileManager.default.removeItem(at: file) }
        catch CocoaError.fileNoSuchFile { }
        try uninstall()
    }
}

extension BadgeFold {
    var iconMode: IconMode { keeper?.mode ?? .off }

    func savedIconAccess() -> IconFileAccess? {
        guard let keeper, let session = try? IconSession.load(keeper.file) else { return nil }
        return IconFileAccess.open(session.bookmark, for: menu.file)
    }

    var hasSavedIconAccess: Bool {
        guard let grant = savedIconAccess() else { return false }
        grant.url.stopAccessingSecurityScopedResource()
        return true
    }

    // Called under the same lock as foreground actions. Old, queued events
    // cannot re-enable hiding after restore or a newer enrollment.
    func reconcileIcon(session id: UUID, refreshView: Bool) throws -> IconMode {
        try locked {
            guard let keeper, var session = try IconSession.load(keeper.file), session.id == id else { return .off }
            let oldMode = session.mode
            let oldPID = session.pid
            let oldBookmark = session.bookmark
            let migrating = session.legacyFolder != nil
            if let old = session.legacyFolder {
                session.bookmark = IconFileAccess.narrow(old, to: menu.file)
                session.legacyFolder = nil
            }
            let grant = IconFileAccess.open(session.bookmark, for: menu.file)
            defer { grant?.url.stopAccessingSecurityScopedResource() }
            if let grant { session.bookmark = grant.bookmark }
            if Darwin.access(menu.file.path, F_OK) != 0 && errno == ENOENT {
                // Control Center can replace its plist while the user logs in.
                session.mode = .failed
            } else if !hasAccess(menu.file) || !IconFileAccess.isRegularFile(menu.file) {
                session.mode = .needsAccess
            } else {
                do {
                    let state = try Undo.load(journal)
                    let items = try MenuItems(menu.read())
                    // A restored menu extra may be visible even though the
                    // on-disk preference is still false. Only force a refresh
                    // for a lifecycle event, never for our own file writes.
                    if refreshView || items.allowed != false {
                        _ = try applyIcon(hide: true, state: state, items: items, keeping: true)
                    }
                    session.mode = .active
                } catch { session.mode = hasAccess(menu.file) ? .failed : .needsAccess }
            }
            session.pid = getpid()
            if migrating || session.mode != oldMode || session.pid != oldPID || session.bookmark != oldBookmark {
                try session.save(to: keeper.file)
            }
            return session.mode
        }
    }
}
