import Darwin
import Foundation

// Both the app and its CLI share the same grant and serialize changes with older
// BadgeFold copies. The lock lasts for one explicit action, never for the app's lifetime.
struct Engine {
    let library: URL
    let folder: URL
    var legacy: Legacy
    var request: (URL, Bool) throws -> URL
    var refresh: () -> Bool

    init(library: URL, request: @escaping (URL, Bool) throws -> URL, refresh: @escaping () -> Bool) {
        self.library = library
        self.folder = library.appendingPathComponent("Group Containers/com.apple.MenuBar/Library/Preferences", isDirectory: true)
        self.legacy = Legacy(library: library)
        self.request = request
        self.refresh = refresh
    }

    #if TESTING
    // Keep synthetic domains outside any structure cfprefsd may treat as a real Library.
    init(fixture root: URL, request: @escaping (URL, Bool) throws -> URL, refresh: @escaping () -> Bool) {
        library = root
        folder = root.appendingPathComponent("test-folder", isDirectory: true)
        legacy = Legacy(fixture: root)
        self.request = request
        self.refresh = refresh
    }
    #endif

    var support: URL { library.appendingPathComponent("Application Support/BadgeFold", isDirectory: true) }
    var bookmark: URL { support.appendingPathComponent("menu-bar.bookmark") }
    var tool: BadgeFold { BadgeFold(read: read, setHidden: change) }

    private static let unsafePath = Problem("BadgeFold’s settings folder is linked or shared. No changes were made.")
    private static let missing = Problem("BadgeFold needs permission first.", "Open BadgeFold on your Mac to allow access.", code: 77)
    private static let lost = "Allow access again to check or change the badge."

    private func checkSupport() throws {
        var info = stat()
        if lstat(support.path, &info) != 0 {
            if errno == ENOENT { return }
            throw Self.unsafePath
        }
        guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(), info.st_mode & 0o022 == 0,
              support.resolvingSymlinksInPath().path == support.path else { throw Self.unsafePath }
    }

    private func locked<T>(_ body: () throws -> T) throws -> T {
        try checkSupport()
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try checkSupport()
        let fd = open(support.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw Self.unsafePath }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            throw Problem("BadgeFold is already changing the badge.", "Finish the other change first.", code: 75)
        }
        return try body()
    }

    private func savedData() throws -> Data? {
        var info = stat()
        guard lstat(bookmark.path, &info) == 0 else {
            if errno == ENOENT { return nil }
            throw Self.unsafePath
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_uid == getuid() else { throw Self.unsafePath }
        return try Data(contentsOf: bookmark)
    }

    // A grant is short lived in this process. The persistent bookmark must resolve to
    // the expected directory, even if the folder that was picked has since been moved.
    private final class Grant {
        let url: URL
        private let scoped: Bool

        init(_ url: URL, for target: URL, directory: Bool) throws {
            let started = url.startAccessingSecurityScopedResource()
            do { try Consent.validate(url, matches: target, directory: directory) }
            catch {
                if started { url.stopAccessingSecurityScopedResource() }
                throw error
            }
            self.url = url
            scoped = started
        }

        deinit { if scoped { url.stopAccessingSecurityScopedResource() } }
    }

    private func reopen(_ data: Data) -> Grant? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data,
                                 options: [.withSecurityScope, .withoutUI, .withoutMounting],
                                 relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        return try? Grant(url, for: folder, directory: true)
    }

    private func remember(_ grant: Grant) throws {
        // Renew a potentially stale bookmark on each confirmed change, never on a status read.
        let data = try grant.url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        try data.write(to: bookmark, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: bookmark.path)
    }

    private func status(hidden: Bool?, previous: [String]?, note: String? = nil) -> BadgeStatus {
        let help = legacy.activityHelp(hidden: hidden == true, previous: previous)
        return BadgeStatus(hidden: hidden, migration: previous != nil, note: note, mutedApps: help.apps, manualRestore: help.manual)
    }

    func read() throws -> BadgeStatus {
        try checkSupport()
        let previous = try legacy.pendingApps()
        func current(_ hidden: Bool?, note: String? = nil) -> BadgeStatus {
            status(hidden: hidden, previous: previous, note: note)
        }
        guard let data = try savedData() else { return current(nil) }
        guard let grant = reopen(data) else { return current(nil, note: Self.lost) }
        return try withExtendedLifetime(grant) {
            do { return current(try MenuBar(folder: folder).isHidden()) }
            catch let error as Problem where error.code == 77 { return current(nil, note: Self.lost) }
        }
    }

    private func change(_ hide: Bool, prompt: Bool, step: @escaping (ChangeStep) -> Void) throws -> BadgeStatus {
        if !prompt {
            try checkSupport()
            if try savedData() == nil { throw Self.missing }
        }
        return try locked {
            let bar = MenuBar(folder: folder)
            let targets = try legacy.targets()
            var menu = try savedData().flatMap(reopen)
            if menu != nil {
                do {
                    if try bar.isHidden() != hide { try bar.checkWritable() }
                }
                catch let error as Problem where error.code == 77 { menu = nil }
            }
            if menu == nil {
                guard prompt else { throw Self.missing }
                var info = stat()
                if lstat(folder.path, &info) != 0 && errno == ENOENT {
                    throw Problem("The menu bar settings folder is missing.", "Open Menu Bar in System Settings, then try again.")
                }
                step(.menuAccess)
                menu = try Grant(request(folder, true), for: folder, directory: true)
            }
            guard let menu else { throw Self.missing }
            // Finish every prompt before writing anything, including the grant. In
            // particular, cancelling an upgrade cannot undo half the old settings.
            var previous: [Grant] = []
            for file in targets {
                guard prompt else { throw Self.missing }
                step(.previousAccess)
                previous.append(try Grant(request(file, false), for: file, directory: false))
            }
            return try withExtendedLifetime((menu, previous)) {
                step(.saving)
                if try bar.isHidden() != hide { try bar.checkWritable() }
                let migrating = try legacy.isPending()
                try remember(menu)
                let changed = try bar.setHidden(hide)
                do {
                    try legacy.restore()
                } catch {
                    // Undo only the entry this action changed, never another app's changes.
                    if changed {
                        do { try bar.setHidden(!hide) }
                        catch { throw Problem("The upgrade stopped before it finished.", "Reopen BadgeFold to check the saved setting.") }
                    }
                    throw error
                }
                var result = status(hidden: try bar.isHidden(), previous: try legacy.pendingApps())
                guard result.hidden == hide else { throw Problem("The setting changed again. Please retry.", code: 75) }
                if (changed && hide) || migrating {
                    step(.refreshing)
                    if !refresh() {
                        result.note = "The setting was saved. Log out and back in to finish refreshing the menu bar."
                    }
                }
                return result
            }
        }
    }
}
