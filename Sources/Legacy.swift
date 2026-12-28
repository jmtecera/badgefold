import CoreFoundation
import Darwin
import Foundation

// The main app asks for any needed files before touching either setting.
// The caller holds the same support-directory lock as older BadgeFold releases.
struct Legacy {
    private let directory: URL
    private let activity: Field
    private let menu: Field
    private var journal: URL { directory.appendingPathComponent("restore.json") }

    var hasAccess: (URL) -> Bool = { url in
        // access(W_OK) can succeed even if a privacy restriction blocks an actual open.
        let fd = open(url.path, O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }
    var registered: (String) throws -> Bool
    var notify: () -> Void

    init(library: URL) {
        let library = library.resolvingSymlinksInPath()
        directory = library.appendingPathComponent("Application Support/BadgeFold")
        let blue = library.appendingPathComponent("Preferences/com.apple.universalaccess.plist")
        let icon = library.appendingPathComponent("Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist")
        let current = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        let live = library.standardizedFileURL.path == current.standardizedFileURL.path
        activity = Field(url: blue, key: LegacyUndo.clients, domain: live ? "com.apple.universalaccess" : nil)
        menu = Field(url: icon, key: LegacyUndo.tracked, domain: live ? icon.deletingPathExtension().path : nil)
        registered = live ? Self.isRegistered : { _ in false }
        notify = {
            if live {
                let name = "com.apple.accessibility.api-usage.live-activity-hidden-clients.changed"
                CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                                     CFNotificationName(rawValue: name as CFString), nil, nil, true)
            }
        }
    }

    #if TESTING
    // cfprefsd can redirect even absolute paths ending in Library/Preferences
    // to a real domain. Tests use unrelated names outside that directory.
    init(fixture library: URL) {
        let library = library.resolvingSymlinksInPath()
        directory = library.appendingPathComponent("Application Support/BadgeFold")
        func field(_ name: String, key: String) -> Field {
            let url = library.appendingPathComponent(name)
            return Field(url: url, key: key, domain: url.deletingPathExtension().path)
        }
        activity = field("old-apps.plist", key: LegacyUndo.clients)
        menu = field("old-menu.plist", key: LegacyUndo.tracked)
        registered = { _ in false }
        notify = {}
    }
    #endif

    func appList() throws -> String { try LegacyActivity(activity.read()).list }

    func hasOtherMutes() -> Bool {
        guard access(activity.url.path, R_OK) == 0, let state = try? LegacyActivity(activity.read()) else { return false }
        let owned = (try? record()?.undo.added) ?? []
        return !state.hidden.subtracting(owned).isDisjoint(with: state.apps.keys)
    }

    // A status check inspects only BadgeFold's record. No file picker or login service.
    func isPending() throws -> Bool { try record() != nil }

    func targets() throws -> [URL] {
        try checkWorkers()
        guard let undo = try record()?.undo else { return [] }
        return try fields(undo).compactMap { field in
            do {
                guard try Self.exists(field.url) else { return nil }
                if hasAccess(field.url) { return nil }
                // Read-only access can suffice to see that the user already restored this part.
                if access(field.url.path, R_OK) == 0, try field.change(undo) == nil { return nil }
            } catch let issue as Problem where issue == Self.denied {
                // Even looking up a protected file may require the grant.
            }
            return field.url
        }
    }

    func restore() throws {
        try checkWorkers()
        guard let (undo, bytes) = try record() else { return }
        // Read and validate both formats before attempting the first write.
        let changes = try fields(undo).compactMap { try $0.change(undo) }
        guard changes.allSatisfy({ hasAccess($0.field.url) }) else { throw Self.denied }
        var completed = [Change]()
        do {
            for change in changes {
                try change.field.write(from: change.before, to: change.after)
                completed.append(change)
            }
            guard try record()?.bytes == bytes else { throw Self.changed }
            // Moving the record preserves the old backup without prompting on every launch.
            // The old helper's approvals and app bundle are never changed or executed here.
            let backup = directory.appendingPathComponent("restore-before-0.8-\(UUID()).json")
            try FileManager.default.moveItem(at: journal, to: backup)
        } catch {
            // Don't overwrite a concurrent edit. An interrupted migration still
            // has the original restore.json, and re-running skips completed work.
            for change in completed.reversed() { try? change.field.write(from: change.after, to: change.before) }
            throw error
        }
        if completed.contains(where: { $0.field.key == LegacyUndo.clients }) { notify() }
    }

    private func fields(_ undo: LegacyUndo) -> [Field] {
        var result = [Field]()
        if !undo.added.isEmpty { result.append(activity) }
        if let original = undo.icon, original != .disabled { result.append(menu) }
        return result
    }

    private func record() throws -> (undo: LegacyUndo, bytes: Data)? {
        guard let bytes = try Self.readData(journal) else { return nil }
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

    private static let denied = Problem("Allow BadgeFold to restore the old settings, then try again.", code: 77)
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

    private struct Change {
        let field: Field
        let before: NSObject
        let after: NSObject?
    }

    private struct Field {
        let url: URL
        let key: String
        let domain: String?

        func read() throws -> [String: Any] {
            guard let data = try Legacy.readData(url) else { return [:] }
            guard let fields = try? LegacyUndo.unpack(data) as? [String: Any] else { throw LegacyUndo.invalid }
            return fields
        }

        func change(_ undo: LegacyUndo) throws -> Change? {
            guard let before = try read()[key] as? NSObject else { return nil }
            let after = try key == LegacyUndo.clients ? undo.restoreClients(before) : undo.restoreIcon(before)
            guard before != after else { return nil }
            return Change(field: self, before: before, after: after)
        }

        // Only touch the single key if the preferences service and persisted value both
        // still match the preflight. cfprefsd can delay its writes by several seconds.
        func write(from old: NSObject?, to new: NSObject?) throws {
            guard let domain else { throw LegacyUndo.invalid }
            let user = kCFPreferencesCurrentUser, host = kCFPreferencesAnyHost
            let id = domain as CFString, field = key as CFString
            guard CFPreferencesSynchronize(id, user, host),
                  CFPreferencesCopyValue(field, id, user, host) as? NSObject == old,
                  try read()[key] as? NSObject == old else { throw Legacy.changed }
            CFPreferencesSetValue(field, new, id, user, host)
            CFPreferencesSynchronize(id, user, host)
            let deadline = ProcessInfo.processInfo.systemUptime + 15
            while try read()[key] as? NSObject != new {
                guard ProcessInfo.processInfo.systemUptime < deadline else {
                    throw Problem("macOS didn’t save the old settings. Try again.")
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
    }
}
