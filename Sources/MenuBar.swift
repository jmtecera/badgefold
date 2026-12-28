import CoreFoundation
import Darwin
import Foundation

// The menu bar can omit one activity without changing the apps that generate it.
// This is an undocumented preference. Refuse to edit any other representation.
struct MenuBar {
    private static let file = "com.apple.MenuBar.plist"
    private static let key = "MenuBarDeniedLiveActivityBundleIDs"
    private static let indicator = "com.apple.accessibility.AXVisualSupportAgent"
    private static let denied = Problem("BadgeFold needs access to the menu bar settings folder.", code: 77)
    private static let changed = Problem("The menu bar settings changed during this operation.", "Try again.", code: 75)
    private static let unknown = Problem("BadgeFold couldn't recognize the menu bar settings.")
    private static let failed = Problem("macOS didn't save the menu bar setting.", "Try again.")

    private let folder: URL

    // Use the path domain for the authorized group container. The short domain would
    // write a different preferences file outside that container.
    var synchronize: () -> Bool
    var readValue: () -> Any?
    var writeValue: ([String]?) -> Void
    var saveTimeout: TimeInterval = 15

    init(folder: URL) {
        self.folder = folder
        let domain = folder.appendingPathComponent(Self.file).deletingPathExtension().path as CFString
        let user = kCFPreferencesCurrentUser, host = kCFPreferencesAnyHost, key = Self.key as CFString
        synchronize = { CFPreferencesSynchronize(domain, user, host) }
        readValue = { CFPreferencesCopyValue(key, domain, user, host) }
        writeValue = { CFPreferencesSetValue(key, $0 as CFArray?, domain, user, host) }
    }

    private static func list(_ raw: Any?) throws -> [String]? {
        guard let raw else { return nil }
        guard let ids = raw as? [String], ids.allSatisfy({ !$0.isEmpty }) else { throw unknown }
        return ids
    }

    private static func fileError(_ code: Int32) -> Problem {
        switch code {
        case EPERM, EACCES: return denied
        case ELOOP, ENOTDIR: return unknown
        default: return Problem("Couldn't open the menu bar settings folder.", "Please check your macOS version.")
        }
    }

    // A failed read from the preferences service can look just like an unset key.
    // Also check the file directly, without following links or reading a special file.
    private func disk(forWrite: Bool = false) throws -> [String]? {
        guard folder.isFileURL, folder.standardizedFileURL.path == folder.resolvingSymlinksInPath().path else { throw Self.unknown }
        let dir = open(folder.path, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
        guard dir >= 0 else { throw Self.fileError(errno) }
        defer { close(dir) }
        if forWrite && faccessat(dir, ".", W_OK | X_OK, 0) != 0 { throw Self.denied }
        let file = openat(dir, Self.file, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else {
            if errno == ENOENT { return nil }
            throw Self.fileError(errno)
        }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1 else { throw Self.unknown }
        if forWrite && faccessat(dir, Self.file, W_OK, AT_SYMLINK_NOFOLLOW) != 0 { throw Self.fileError(errno) }
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: false)
        guard let data = try? handle.readToEnd(),
              let fields = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { throw Self.unknown }
        return try Self.list(fields[Self.key])
    }

    private func snapshot() throws -> [String]? {
        let saved = try disk()
        guard synchronize() else { throw Self.denied }
        guard try Self.list(readValue()) == saved else { throw Self.changed }
        return saved
    }

    func isHidden() throws -> Bool {
        try snapshot()?.contains(Self.indicator) == true
    }

    // A previous grant can still allow status reads after losing write access.
    func checkWritable() throws {
        _ = try disk(forWrite: true)
    }

    @discardableResult
    func setHidden(_ hide: Bool) throws -> Bool {
        let before = try snapshot()
        let ids = before ?? []
        guard ids.contains(Self.indicator) != hide else { return false }
        let updated = hide ? ids + [Self.indicator] : ids.filter { $0 != Self.indicator }
        let after = updated.isEmpty ? nil : updated
        // The app lock serializes BadgeFold instances, but System Settings may have just written.
        guard try disk(forWrite: true) == before, try Self.list(readValue()) == before else { throw Self.changed }
        writeValue(after)

        // cfprefsd can acknowledge a write long before the file changes. The UI must wait
        // for both sources to agree, and never roll back over someone else's list.
        let deadline = ProcessInfo.processInfo.systemUptime + saveTimeout
        repeat {
            let flushed = synchronize()
            let saved = try disk()
            let live = try Self.list(readValue())
            if flushed && saved == after && live == after { return true }
            guard saved == before || saved == after, live == before || live == after else { throw Self.changed }
            if ProcessInfo.processInfo.systemUptime >= deadline {
                if saved == before && live == after {
                    writeValue(before)
                    _ = synchronize()
                }
                throw Self.failed
            }
            Thread.sleep(forTimeInterval: 0.1)
        } while true
    }
}
