import AppKit
import Darwin
import Foundation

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
        case id, bookmark, mode, pid, started
        case legacyFolder = "folder"
    }
    var mode: IconMode = .starting
    var pid: Int32?
    var started = Date()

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

// One user-visible Login Items entry. No privileged service or second executable.
struct IconLoginItem {
    let label: String
    let plist: URL
    let executable: URL
    var domain: String { "gui/\(getuid())" }

    static func current(library: URL) -> Self {
        let name = "com.github.jmtecera.badgefold.icon"
        let actual = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        // Retain a stable Homebrew symlink when it points to this executable.
        let invoked = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        let path = invoked.resolvingSymlinksInPath().path == actual.resolvingSymlinksInPath().path ? invoked : actual
        return Self(label: name, plist: library.appendingPathComponent("LaunchAgents/\(name).plist"), executable: path)
    }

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

    func register(_ id: UUID) throws {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: executable.path) else { throw Problem("Install BadgeFold before enabling the helper.") }
        try fm.createDirectory(at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        let job: Dict = [
            "Label": label,
            "ProgramArguments": [executable.path, "icon", "watch", id.uuidString],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false],
            "ThrottleInterval": 15,
            "ProcessType": "Background",
            "LimitLoadToSessionType": "Aqua"
        ]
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
            guard let job = try unpack(Data(contentsOf: plist)) as? Dict,
                  job["Label"] as? String == label, let args = job["ProgramArguments"] as? [String],
                  args.count == 4, args[1] == "icon", args[2] == "watch", UUID(uuidString: args[3]) != nil else {
                throw Problem("Unrecognized login item. Leaving it alone.")
            }
            try fm.removeItem(at: plist)
        }
        if try launchctl(["print", "\(domain)/\(label)"]) {
            guard try launchctl(["bootout", "\(domain)/\(label)"]) else {
                throw Problem("Keep mode is off. Couldn’t unload the login item.")
            }
        }
    }
}

struct IconKeeper {
    let file: URL
    let install: (UUID) throws -> Void
    let uninstall: () throws -> Void

    init(file: URL, install: @escaping (UUID) throws -> Void, uninstall: @escaping () throws -> Void) {
        self.file = file
        self.install = install
        self.uninstall = uninstall
    }

    init(library: URL, directory: URL) {
        let job = IconLoginItem.current(library: library)
        self.init(file: directory.appendingPathComponent("icon-keep.json"), install: job.register, uninstall: job.unregister)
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
        guard mode != .active && mode != .starting else { return }
        let previous = try IconSession.load(file)
        if previous != nil { try uninstall() }
        let session = IconSession(id: UUID(), bookmark: bookmark)
        do {
            try session.save(to: file)
            try install(session.id)
        } catch {
            if var previous {
                // Preserve the last grant for a retry without claiming it is running.
                previous.mode = .paused
                previous.pid = nil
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
