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

// Older builds registered from the versioned application or a standalone
// plist. Only retire those jobs after the dedicated worker verifies startup.
struct IconLoginItem {
    static let legacyLabel = "com.github.jmtecera.badgefold.icon"
    static let bundledLabel = "com.github.jmtecera.badgefold.reapply"
    let legacyPlist: URL
    var hasLegacyJob: Bool { FileManager.default.fileExists(atPath: legacyPlist.path) }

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

    func checkMigration(_ id: UUID) throws {
        if try legacyData(matching: id) != nil,
           SMAppService.statusForLegacyPlist(at: legacyPlist) == .requiresApproval {
            throw Problem("Review BadgeFold in Login Items before migrating the helper.")
        }
    }

    func retire(_ prior: URL) throws {
        let session = try IconSession.load(prior)
        let standalone = try legacyData(matching: session?.id)
        guard session != nil || standalone != nil else { return }
        let label = standalone == nil ? Self.bundledLabel : Self.legacyLabel
        let name = "gui/\(getuid())/\(label)"
        if let info = try launchctl(["print", name]) {
            let lines = info.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            let owned = standalone != nil ? lines.contains("path = " + legacyPlist.path) :
                lines.contains("parent bundle identifier = com.github.jmtecera.badgefold")
            guard owned, try launchctl(["bootout", name]) != nil else {
                throw Problem("Couldn’t stop the earlier BadgeFold login item. Check Login Items.")
            }
        }
        if let data = standalone, try legacyData(matching: session?.id) == data {
            try FileManager.default.removeItem(at: legacyPlist)
        }
        if session != nil { try FileManager.default.removeItem(at: prior) }
    }
}

struct IconKeeper {
    let file: URL
    let install: (UUID) throws -> Void
    let uninstall: () throws -> Void
    let hasLegacyJob: () -> Bool
    let store: HelperStore?
    let previousFile: URL?
    let retirePrevious: () throws -> Void
    // Opens the macOS file dialog from the helper itself.
    let approve: (() throws -> Data)?
    // Whether the installed helper is another version than the one in this app.
    let needsUpdate: () -> Bool

    init(file: URL, install: @escaping (UUID) throws -> Void, uninstall: @escaping () throws -> Void,
         hasLegacyJob: @escaping () -> Bool = { false }, store: HelperStore? = nil,
         previousFile: URL? = nil, retirePrevious: @escaping () throws -> Void = {},
         approve: (() throws -> Data)? = nil, needsUpdate: (() -> Bool)? = nil) {
        self.file = file
        self.install = install
        self.uninstall = uninstall
        self.hasLegacyJob = hasLegacyJob
        self.store = store
        self.previousFile = previousFile
        self.retirePrevious = retirePrevious
        self.approve = approve
        self.needsUpdate = needsUpdate ?? { store?.needsUpdate ?? false }
    }

    init(library: URL, directory: URL) {
        let helper = HelperStore.current(directory: directory)
        let job = IconLoginItem(legacyPlist: library.appendingPathComponent("LaunchAgents/\(IconLoginItem.legacyLabel).plist"))
        let old = directory.appendingPathComponent("icon-keep.json")
        self.init(file: helper.state, install: { id in
            try job.checkMigration(id)
            try helper.install()
            try helper.run(["register", id.uuidString])
        }, uninstall: {
            if FileManager.default.fileExists(atPath: helper.app.path) {
                try helper.run(["unregister"])
            }
            try helper.remove()
        }, hasLegacyJob: { job.hasLegacyJob }, store: helper, previousFile: old,
            retirePrevious: { try job.retire(old) }, approve: { try helper.approve() })
    }

    // The old worker must never be able to consume the new worker's opt-in.
    var currentFile: URL {
        if let previousFile, !FileManager.default.fileExists(atPath: file.path),
           FileManager.default.fileExists(atPath: previousFile.path) { return previousFile }
        return file
    }

    func needsMigration(_ session: IconSession) -> Bool {
        currentFile != file || hasLegacyJob() ||
            (session.mode == .active && session.registeredVersion != HelperStore.revision)
    }

    var mode: IconMode {
        do {
            let source = currentFile
            guard let session = try IconSession.load(source) else { return .off }
            if session.mode == .starting && Date().timeIntervalSince(session.started) > Preference.startupTimeout { return .paused }
            if session.mode == .active {
                guard let pid = session.pid, pid > 0, kill(pid, 0) == 0 else { return .paused }
                if source == file, let store, !store.ownsProcess(pid) { return .paused }
            }
            return session.mode
        } catch { return .failed }
    }

    func start(bookmark: Data?) throws {
        let source = currentFile
        let previous = try IconSession.load(source)
        let migrating = previous.map(needsMigration) ?? false
        guard mode != .starting && (mode != .active || migrating) else { return }
        let id = migrating ? (previous?.id ?? UUID()) : UUID()
        let session = IconSession(id: id, bookmark: bookmark, registeredVersion: HelperStore.revision)
        do {
            try session.save(to: file)
            try install(id)
        } catch {
            if source == file, var previous {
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

    func finishMigration() throws {
        guard currentFile == file, mode == .active else { throw Problem("The new helper did not start.") }
        try retirePrevious()
    }

    // An interrupted migration may leave both registrations. One failure
    // must not keep the other worker running after an explicit stop.
    static func stopBoth(current: () throws -> Void, previous: () throws -> Void) throws {
        let first = Result { try current() }
        let second = Result { try previous() }
        try first.get()
        try second.get()
    }

    func stop() throws {
        try Self.stopBoth(current: {
            // Clear intent first. A queued wake or a relaunch cannot re-enable it.
            do { try FileManager.default.removeItem(at: file) }
            catch CocoaError.fileNoSuchFile { }
            try uninstall()
        }, previous: retirePrevious)
    }
}

extension BadgeFold {
    var iconMode: IconMode { keeper?.mode ?? .off }

    func savedIconAccess() -> IconFileAccess? {
        guard let keeper, let session = try? IconSession.load(keeper.currentFile) else { return nil }
        return IconFileAccess.open(session.bookmark, for: menu.file)
    }

    // An approval created by the helper may be opaque to the UI. Only
    // reuse it for that same helper. A foreground restore is a separate grant.
    // macOS treats the helper as another app: without this bookmark it needs its
    // own approval, even when BadgeFold or Terminal can already open the file.
    var helperBookmark: Data? {
        guard let keeper, keeper.mode != .needsAccess, keeper.currentFile == keeper.file,
              let session = try? IconSession.load(keeper.file),
              session.registeredVersion == HelperStore.revision else { return nil }
        return session.bookmark
    }

    var hasSavedIconAccess: Bool {
        guard let grant = savedIconAccess() else { return false }
        grant.url.stopAccessingSecurityScopedResource()
        return true
    }

    // Called under the same lock as foreground actions. Old, queued events
    // cannot re-enable hiding after restore or a newer enrollment.
    func reconcileIcon(session id: UUID, check: IconCheck) throws -> IconMode {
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
                    _ = try applyIcon(hide: true, state: state, items: items, keeping: check)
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
