import CoreFoundation
import Darwin
import Foundation

// The main app asks for any needed files before touching either setting.
// The caller holds the same support-directory lock as older BadgeFold releases.
struct Legacy {
    private let directory: URL
    private let activity: URL
    private let menu: Field
    private var journal: URL { directory.appendingPathComponent("restore.json") }
    // Only migrations that leave Live Activity to the user produce this backup.
    // Older 0.8.0 backups refer to mutes that BadgeFold already removed.
    private var manualBackup: URL { directory.appendingPathComponent("restore-before-0.8-manual.json") }

    var hasAccess: (URL) -> Bool = { url in
        // access(W_OK) can succeed even if a privacy restriction blocks an actual open.
        let fd = open(url.path, O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }
    var registered: (String) throws -> Bool

    init(library: URL) {
        let library = library.resolvingSymlinksInPath()
        directory = library.appendingPathComponent("Application Support/BadgeFold")
        activity = library.appendingPathComponent("Preferences/com.apple.universalaccess.plist")
        let icon = library.appendingPathComponent("Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist")
        let current = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        let live = library.standardizedFileURL.path == current.standardizedFileURL.path
        menu = Field(url: icon, key: LegacyUndo.tracked, domain: live ? icon.deletingPathExtension().path : nil)
        registered = live ? Self.isRegistered : { _ in false }
    }

    #if TESTING
    // cfprefsd can redirect even absolute paths ending in Library/Preferences
    // to a real domain. Tests use unrelated names outside that directory.
    init(fixture library: URL) {
        let library = library.resolvingSymlinksInPath()
        directory = library.appendingPathComponent("Application Support/BadgeFold")
        activity = library.appendingPathComponent("old-apps.plist")
        let icon = library.appendingPathComponent("old-menu.plist")
        menu = Field(url: icon, key: LegacyUndo.tracked, domain: icon.deletingPathExtension().path)
        registered = { _ in false }
    }
    #endif

    // The Live Activity file has no preference writer, bookmark or permission
    // request. Even on upgrade, only the user changes these settings.
    private func activityState() throws -> LegacyActivity {
        do { return try LegacyActivity(Self.readFields(activity)) }
        catch let error as Problem where error == Self.denied {
            throw Problem("Check Live Activity in " + BadgeStatus.activitySettings + ".", code: 77)
        }
    }

    func appList() throws -> String { try activityState().list }

    func activityHelp(hidden: Bool, previous pending: [String]?) -> (apps: [String], manual: Bool) {
        let previous = pending ?? (try? record(manualBackup)?.undo.added) ?? []
        guard hidden || !previous.isEmpty else { return ([], false) }
        guard access(activity.path, R_OK) == 0, let state = try? activityState() else {
            return ([], !previous.isEmpty)
        }
        return (state.mutedApps(limitedTo: hidden ? nil : previous), !state.hidden.isDisjoint(with: previous))
    }

    // Nil means no upgrade. An icon-only upgrade still has a record with zero IDs.
    func pendingApps() throws -> [String]? { try record()?.undo.added }
    func isPending() throws -> Bool { try pendingApps() != nil }

    func targets() throws -> [URL] {
        try checkWorkers()
        guard let undo = try record()?.undo, let icon = undo.icon, icon != .disabled else { return [] }
        do {
            guard try Self.exists(menu.url), !hasAccess(menu.url) else { return [] }
            if access(menu.url.path, R_OK) == 0, try menu.change(undo) == nil { return [] }
        } catch let issue as Problem where issue == Self.denied {
            // Even looking up the Control Center file may require the grant.
        }
        return [menu.url]
    }

    func restore() throws {
        try checkWorkers()
        guard let (undo, bytes) = try record() else { return }
        let change = try undo.icon != nil && undo.icon != .disabled ? menu.change(undo) : nil
        if let change {
            guard hasAccess(menu.url) else { throw Self.denied }
            try menu.write(from: change.before, to: change.after)
        }
        do {
            guard try record()?.bytes == bytes else { throw Self.changed }
            // A second upgrade must never overwrite the first backup.
            let archive = directory.appendingPathComponent("restore-before-0.8-\(UUID()).json")
            if try Self.exists(manualBackup) {
                try FileManager.default.moveItem(at: manualBackup, to: archive)
            }
            try FileManager.default.moveItem(at: journal, to: manualBackup)
        } catch {
            if let change { try? menu.write(from: change.after, to: change.before) }
            throw error
        }
    }

    private func record(_ url: URL? = nil) throws -> (undo: LegacyUndo, bytes: Data)? {
        guard let bytes = try Self.readData(url ?? journal) else { return nil }
        guard let undo = try? JSONDecoder().decode(LegacyUndo.self, from: bytes),
              undo.added.allSatisfy({ !$0.isEmpty && $0.rangeOfCharacter(from: .controlCharacters) == nil }) else {
            throw Problem("BadgeFold couldn’t read its old undo record. Keep restore.json for recovery.")
        }
        return (undo, bytes)
    }

    // A saved approval can outlive the old helper. Check the actual job, not the
    // record's existence or PID. Never launch a previous, independently installed app.
    private func checkWorkers() throws {
        for (name, suffix) in [("helper-session.json", "helper.reapply"), ("icon-keep.json", "reapply"), ("icon-keep.json", "icon")] {
            if try Self.exists(directory.appendingPathComponent(name)), try registered("com.github.jmtecera.badgefold." + suffix) {
                throw Problem("Turn off the old BadgeFold Helper in System Settings → General → Login Items & Extensions, then try again.")
            }
        }
    }

    private static func isRegistered(_ label: String) throws -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["print", "gui/\(getuid())/\(label)"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        switch process.terminationStatus {
        case 0: return true
        case 113: return false // launchctl could not find this service.
        default: throw Problem("Couldn’t check whether the old BadgeFold Helper is running. Try again.")
        }
    }

    private static let denied = Problem("Allow BadgeFold to restore the Control Center setting, then try again.", code: 77)
    private static let changed = Problem("The old settings changed in another app. Try again.", code: 75)

    private static func exists(_ url: URL) throws -> Bool {
        var status = stat()
        if lstat(url.path, &status) != 0 {
            if errno == ENOENT { return false }
            if errno == EPERM || errno == EACCES { throw denied }
            throw LegacyUndo.invalid
        }
        guard url.resolvingSymlinksInPath().path == url.path, regular(status) else { throw LegacyUndo.invalid }
        return true
    }

    private static func regular(_ status: stat) -> Bool {
        (status.st_mode & S_IFMT) == S_IFREG && status.st_uid == getuid() && status.st_nlink == 1
    }

    private static func readData(_ url: URL) throws -> Data? {
        guard try exists(url) else { return nil }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == EPERM || errno == EACCES { throw denied }
            throw changed
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, regular(info) else { throw LegacyUndo.invalid }
        return try FileHandle(fileDescriptor: fd, closeOnDealloc: false).readToEnd() ?? Data()
    }

    private static func readFields(_ url: URL) throws -> [String: Any] {
        guard let data = try readData(url) else { return [:] }
        guard let fields = try? LegacyUndo.unpack(data) as? [String: Any] else { throw LegacyUndo.invalid }
        return fields
    }

    private struct Change {
        let before: NSObject
        let after: NSObject?
    }

    private struct Field {
        let url: URL
        let key: String
        let domain: String?

        func change(_ undo: LegacyUndo) throws -> Change? {
            guard let before = try Legacy.readFields(url)[key] as? NSObject else { return nil }
            let after = try undo.restoreIcon(before)
            guard before != after else { return nil }
            return Change(before: before, after: after)
        }

        // Only touch the single key if the preferences service and persisted value both
        // still match the preflight. cfprefsd can delay its writes by several seconds.
        func write(from old: NSObject?, to new: NSObject?) throws {
            guard let domain else { throw LegacyUndo.invalid }
            let user = kCFPreferencesCurrentUser, host = kCFPreferencesAnyHost
            let id = domain as CFString, field = key as CFString
            guard CFPreferencesSynchronize(id, user, host),
                  CFPreferencesCopyValue(field, id, user, host) as? NSObject == old,
                  try Legacy.readFields(url)[key] as? NSObject == old else { throw Legacy.changed }
            CFPreferencesSetValue(field, new, id, user, host)
            CFPreferencesSynchronize(id, user, host)
            let deadline = ProcessInfo.processInfo.systemUptime + 15
            while try Legacy.readFields(url)[key] as? NSObject != new {
                guard ProcessInfo.processInfo.systemUptime < deadline else {
                    throw Problem("macOS didn’t save the old settings. Try again.")
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
    }
}
