import AppKit
import CoreFoundation
import Darwin
import Foundation

let version = "0.6.1"
let usage = """
BadgeFold \(version)

  badgefold                      Open the terminal menu (status when piped)
  badgefold --tui                Require an interactive terminal
  badgefold --gui                Open the BadgeFold window
  badgefold status               List apps and settings
  badgefold hide [APP_ID ...]    Mute the blue count
  badgefold restore              Undo count changes
  badgefold show APP_ID ...      Enable the count for the specified apps
  badgefold icon hide            Hide the small icon once
  badgefold icon keep            Keep hidden across unlocks and logins
  badgefold icon stop            Stop the login helper and forget access
  badgefold icon restore         Stop and restore the original icon setting

  --dry-run   Preview a change
  --prompt    Allow a macOS file dialog if access is needed
  --version   Print the version

Keep mode remembers approved Control Center file access.
Hiding indicators leaves app permissions unchanged.
"""

struct Problem: LocalizedError {
    let message: String
    let code: Int32
    init(_ message: String, code: Int32 = 1) { self.message = message; self.code = code }
    var errorDescription: String? { message }
}

typealias Dict = [String: Any]
let hiddenKey = "APIUsageLiveActivityHiddenClients"
let trackedKey = "trackedApplications"
let iconID = "com.apple.accessibility.AXVisualSupportAgent"

func unpack(_ bytes: Data) throws -> Any {
    try PropertyListSerialization.propertyList(from: bytes, options: [], format: nil)
}

func pack(_ value: Any) throws -> Data {
    try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
}

// Compare the persisted key with the preferences service before each update.
// Never replace an entire preference file or trust the process cache as verification.
struct Preference {
    let file: URL
    let domain: String
    let key: String

    // cfprefsd can coalesce background writes for ten seconds. Refreshing
    // the menu extra can take two independent writes, then a final read.
    static let saveTimeout: TimeInterval = 15
    static let changeTimeout = 2 * saveTimeout + 4
    static let startupTimeout = changeTimeout + 6

    static func waitForSave(now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                            sleep: (TimeInterval) -> Void = Thread.sleep(forTimeInterval:),
                            matches: () -> Bool) -> Bool {
        let deadline = now() + saveTimeout
        var delay = 0.05
        while !matches() {
            let remaining = deadline - now()
            guard remaining > 0 else { return false }
            sleep(min(delay, remaining))
            delay = min(0.25, delay * 2)
        }
        return true
    }

    func read() throws -> Dict {
        if key == trackedKey && (!IconFileAccess.isRegularFile(file) || access(file.path, R_OK) != 0) {
            throw Problem("Control Center file access is unavailable.", code: 77)
        }
        guard let fields = try unpack(Data(contentsOf: file)) as? Dict else {
            throw Problem("Unexpected format in \(file.lastPathComponent).")
        }
        return fields
    }

    func write(from old: NSObject?, to new: NSObject?) throws {
        let user = kCFPreferencesCurrentUser
        let host = kCFPreferencesAnyHost
        let id = domain as CFString
        let field = key as CFString
        guard CFPreferencesSynchronize(id, user, host),
              CFPreferencesCopyValue(field, id, user, host) as? NSObject == old,
              try read()[key] as? NSObject == old else {
            throw Problem("The setting changed or is unavailable. Check the app list and try again.")
        }
        CFPreferencesSetValue(field, new, id, user, host)
        let synchronized = CFPreferencesSynchronize(id, user, host)
        // The service can report a failed sync before an asynchronous save lands.
        // Wait for the actual key, even if the service reported a failure.
        if Self.waitForSave(matches: {
            guard let fields = try? read() else { return false }
            return fields[key] as? NSObject == new
        }) { return }
        if !synchronized {
            throw Problem("macOS declined the change. Run badgefold status before trying again.")
        }
        throw Problem("Couldn’t verify the saved setting on disk. Run badgefold status to check.")
    }
}

struct Activity {
    let apps: [String: String]
    let hidden: [String]
    let original: NSArray?

    init(_ fields: Dict) throws {
        if let raw = fields[hiddenKey], !(raw is [String]) {
            throw Problem("Unrecognized Live Activity preference. Leaving it alone.")
        }
        hidden = fields[hiddenKey] as? [String] ?? []
        original = fields[hiddenKey] as? NSArray
        var found = [String: String]()
        if let raw = fields["DisplayInUseState"] {
            guard let data = raw as? Data, let state = try unpack(data) as? Dict,
                  state["version"] as? Int == 1, let entries = state["clients"] as? [Dict] else {
                throw Problem("Unrecognized app list on this macOS version.")
            }
            for entry in entries {
                guard let client = entry["client"] as? Dict, let identity = client["identityKey"] as? String,
                      let prefix = ["bundle:", "path:"].first(where: { identity.hasPrefix($0) }) else {
                    throw Problem("Unrecognized app identity in the activity list.")
                }
                let id = String(identity.dropFirst(prefix.count))
                guard !id.isEmpty, !id.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
                    throw Problem("Invalid app identity.")
                }
                let name = (client["displayName"] as? String ?? id)
                    .components(separatedBy: .controlCharacters).joined(separator: " ")
                found[id] = name
            }
        }
        apps = found
    }

    func pending(_ ids: [String]) throws -> [String] {
        let requested = ids.isEmpty ? Set(apps.keys) : Set(ids)
        let unknown = requested.subtracting(apps.keys)
        guard unknown.isEmpty else {
            throw Problem("Unknown or inactive ID. Check badgefold status.\n\(unknown.sorted().joined(separator: ", "))")
        }
        return requested.subtracting(hidden).sorted()
    }
}

// The trackedApplications plist is a sequence of alternating location and value records.
// Keep all other records and any additional metadata on the selected record intact.
struct MenuItems {
    let original: Data?
    private var entries: [Any]
    private var index: Int?
    private static let location = ["bundle": ["_0": iconID]]
    private static func item(_ allowed: Bool) -> Dict {
        ["isAllowed": allowed, "location": location, "menuItemLocations": [location]]
    }

    init(_ fields: Dict) throws {
        let badFormat = Problem("Unrecognized Control Center data. No menu items were changed.")
        if let raw = fields[trackedKey], !(raw is Data) { throw badFormat }
        original = fields[trackedKey] as? Data
        guard let data = original else { entries = []; return }
        guard let pairs = try unpack(data) as? [Any], pairs.count.isMultiple(of: 2) else { throw badFormat }
        entries = pairs
        for i in stride(from: 0, to: pairs.count, by: 2) {
            guard let key = pairs[i] as? Dict, let item = pairs[i + 1] as? Dict else { throw badFormat }
            if (key["bundle"] as? Dict)?["_0"] as? String == iconID {
                guard index == nil, let flag = item["isAllowed"] as? NSNumber,
                      CFGetTypeID(flag) == CFBooleanGetTypeID() else { throw badFormat }
                index = i
            }
        }
    }

    var allowed: Bool? {
        guard let i = index else { return nil }
        return (entries[i + 1] as? Dict)?["isAllowed"] as? Bool
    }

    func updated(_ allowed: Bool?, removeEmptyKey: Bool = false) throws -> Data? {
        var result = entries
        if let i = index {
            var item = result[i + 1] as! Dict
            if let allowed {
                item["isAllowed"] = allowed
                result[i + 1] = item
            } else {
                guard (item as NSDictionary).isEqual(to: Self.item(self.allowed!)) else {
                    throw Problem("Control Center modified the icon record. Leaving its new metadata intact.")
                }
                result.removeSubrange(i...(i + 1))
            }
        } else if let allowed {
            result.append(Self.location)
            result.append(Self.item(allowed))
        }
        if removeEmptyKey && result.isEmpty { return nil }
        return try pack(result)
    }
}

// Keep only the changes owned by this command, never a copy of other apps' settings.
struct Undo: Codable {
    var added: [String] = []
    var removeEmptyList = false
    enum Icon: String, Codable { case allowed, missingEntry, missingKey, disabled }
    var icon: Icon?

    static func load(_ url: URL) throws -> Undo {
        do { return try JSONDecoder().decode(Undo.self, from: Data(contentsOf: url)) }
        catch CocoaError.fileReadNoSuchFile { return Undo() }
    }

    func save(_ url: URL) throws {
        if added.isEmpty && icon == nil {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            return
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

struct Command {
    enum Action { case status, hide, show, restore, iconHide, iconRestore, iconKeep, iconStop, version, help }
    let action: Action
    let dry: Bool
    let prompt: Bool
    var ids: [String] = []

    init(_ arguments: [String]) throws {
        dry = arguments.contains("--dry-run")
        prompt = arguments.contains("--prompt")
        let args = arguments.filter { $0 != "--dry-run" && $0 != "--prompt" }
        switch args {
        case [], ["status"]: action = .status
        case ["--version"], ["-V"]: action = .version
        case ["-h"], ["--help"], ["help"]: action = .help
        case ["restore"]: action = .restore
        case ["icon", "hide"]: action = .iconHide
        case ["icon", "restore"]: action = .iconRestore
        case ["icon", "keep"]: action = .iconKeep
        case ["icon", "stop"]: action = .iconStop
        default:
            guard args.first == "hide" || (args.first == "show" && args.count > 1),
                  !args.dropFirst().contains(where: { $0.hasPrefix("-") }) else {
                throw Problem("Unknown command or option. Run badgefold --help.", code: 64)
            }
            action = args.first == "show" ? .show : .hide
            ids = Array(args.dropFirst())
        }
        if (dry || prompt) && ([.status, .version, .help].contains(action) || (dry && prompt) || (prompt && action == .iconStop)) {
            throw Problem("Use --dry-run or --prompt with a change command.", code: 64)
        }
    }
}

// Choose the interface before touching preferences or starting AppKit.
enum Launch {
    case terminal, window, command(Command)

    // Homebrew and make install both expose the executable through a symlink.
    // In that case Bundle.main points at bin, not the containing application.
    static func application(for executable: URL) -> URL? {
        let binary = executable.resolvingSymlinksInPath()
        let app = binary.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard app.pathExtension == "app", Bundle(url: app)?.executableURL?.path == binary.path else { return nil }
        return app
    }

    init(_ args: [String], fromFinder: Bool = false, interactive: Bool = Terminal.available) throws {
        switch args {
        case ["--gui"]:
            self = .window
        case ["--tui"]:
            guard interactive else {
                throw Problem("Use --tui in an interactive terminal or run badgefold status.", code: 64)
            }
            self = .terminal
        case [] where fromFinder:
            self = .window
        case [] where interactive:
            self = .terminal
        default:
            self = .command(try Command(args))
        }
    }
}

struct BadgeFold {
    let activity: Preference
    let menu: Preference
    let journal: URL
    let authorize: (URL, String) throws -> URL?
    let refresh: () -> Void
    var hasAccess: (URL) -> Bool = { access($0.path, R_OK | W_OK) == 0 }

    var keeper: IconKeeper? = nil

    // Only an explicit user request can reach AppKit. The CLI, the menu and
    // scripted calls all pass through this same gate.
    private func permission(for pref: Preference, command: Command, label: String) throws -> URL? {
        guard !hasAccess(pref.file) else { return nil }
        guard command.prompt else {
            throw Problem("Access needed. Rerun with --prompt to open the macOS dialog.", code: 77)
        }
        return try authorize(pref.file, label)
    }

    func locked<T>(wait: Bool = false, _ operation: () throws -> T) throws -> T {
        let folder = journal.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let lock = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard lock >= 0 else { throw Problem("Cannot open the BadgeFold restore folder.") }
        defer { close(lock) }
        // Foreground undo must be able to follow an in-flight helper update.
        // The helper itself backs off instead of blocking the run loop.
        let deadline = ProcessInfo.processInfo.systemUptime + (wait ? Preference.changeTimeout : 0)
        while flock(lock, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK, ProcessInfo.processInfo.systemUptime < deadline else {
                throw Problem("BadgeFold is busy. Try again.", code: 75)
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return try operation()
    }

    @discardableResult
    func run(_ command: Command) throws -> String {
        if command.dry || [.status, .help, .version].contains(command.action) { return try execute(command) }
        let result = try locked(wait: keeper != nil) { try execute(command) }
        guard command.action == .iconKeep else { return result }
        // Wait outside the lock for the helper to verify its own access.
        let deadline = ProcessInfo.processInfo.systemUptime + Preference.startupTimeout
        repeat {
            switch iconMode {
            case .active:
                try locked(wait: true) { try keeper?.finishMigration() }
                return "Keep icon hidden is active."
            case .starting: Thread.sleep(forTimeInterval: 0.1)
            case .needsAccess: throw Problem("Helper needs file access. Retry icon keep --prompt.", code: 77)
            case .paused: throw Problem("Helper paused. Check Login Items & Extensions.")
            case .failed: throw Problem("Helper couldn’t update Control Center. Retry Keep.")
            case .off: throw Problem("Keep mode was stopped.")
            }
        } while ProcessInfo.processInfo.systemUptime < deadline
        throw Problem("Helper not ready. Check badgefold status.")
    }

    private func execute(_ command: Command) throws -> String {
        if command.action == .iconStop {
            if command.dry { return "Would stop the icon helper and forget file access." }
            guard let keeper else { return "Keep mode is off." }
            try keeper.stop()
            return "Helper stopped. Icon setting unchanged."
        }
        let undo = try Undo.load(journal)
        switch command.action {
        case .version: return version
        case .help: return usage
        case .status:
            let current = try Activity(activity.read())
            var lines = ["BadgeFold  \(version)   ·   \(current.apps.count) apps"]
            for id in current.apps.keys.sorted() {
                let status = current.hidden.contains(id) ? "Muted  " : "Enabled"
                lines.append("  \(status)  \(current.apps[id]!)  [\(id)]")
            }
            lines.append("Saved for undo: \(undo.added.count) apps   ·   Icon: \(undo.icon == nil ? "unmanaged" : "hide requested")")
            let mode = iconMode
            lines.append("Keep icon hidden: " + (mode == .needsAccess ? "needs access" : mode.rawValue))
            if keeper?.store?.needsUpdate == true {
                lines.append(HelperStore.updateInstructions)
                return lines.joined(separator: "\n")
            }
            if mode == .needsAccess { lines.append("Renew with badgefold icon keep --prompt") }
            if mode == .paused { lines.append("Check Login Items & Extensions, then retry badgefold icon keep.") }
            if mode == .failed { lines.append("Couldn’t apply the icon setting. Retry badgefold icon keep.") }
            return lines.joined(separator: "\n")
        case .iconKeep:
            if keeper?.store?.needsUpdate == true {
                if command.dry { return HelperStore.updateInstructions }
                throw Problem(HelperStore.updateInstructions)
            }
            if command.dry {
                switch iconMode {
                case .active:
                    guard let keeper, let session = try IconSession.load(keeper.currentFile) else { return "Keep mode is off." }
                    if let legacy = session.legacyFolder {
                        if let data = IconFileAccess.narrow(legacy, to: menu.file),
                           let grant = IconFileAccess.open(data, for: menu.file) {
                            grant.url.stopAccessingSecurityScopedResource()
                            return "Keep mode is active. File-only migration is available."
                        }
                        return "Keep mode is active. Upgrading may require approval for one file."
                    }
                    if keeper.needsMigration(session) {
                        return "Keep mode is active. Run badgefold icon keep to update the login item for BadgeFold \(version)."
                    }
                    return session.bookmark == nil ? "Keep mode is active with existing access." :
                        "Keep mode is active with a single-file bookmark."
                case .starting: return "The login helper is starting."
                case .needsAccess: return "The login helper needs renewed Control Center file access. No changes."
                default: break
                }
                if helperBookmark != nil || hasSavedIconAccess {
                    return "Saved Control Center approval is available. The helper verifies access at startup."
                }
                if hasAccess(menu.file) {
                    return "This terminal has access. The login helper verifies its own access at startup."
                }
                return "Control Center file approval needed. No dialog opened or settings changed."
            }
            guard let keeper else { throw Problem("Icon helper unavailable.") }
            if keeper.mode == .starting { return "Icon helper already starting." }
            if keeper.mode == .active {
                if let session = try IconSession.load(keeper.currentFile), keeper.needsMigration(session) {
                    let bookmark = session.legacyFolder.flatMap { IconFileAccess.narrow($0, to: menu.file) } ?? session.bookmark
                    try keeper.start(bookmark: bookmark)
                }
                return "Icon helper already enabled."
            }
            if let bookmark = helperBookmark {
                try keeper.start(bookmark: bookmark)
                return "Resuming icon helper."
            }
            if let store = keeper.store, command.prompt &&
                (keeper.mode == .needsAccess || (!hasAccess(menu.file) && !hasSavedIconAccess)) {
                // Create the bookmark in the process that will reopen it at login.
                let created = try store.install()
                let grant: Data
                do {
                    grant = try store.run(["authorize"])
                    guard !grant.isEmpty else { throw Problem("No file approval was returned.", code: 77) }
                } catch {
                    if created { try? store.remove() }
                    throw error
                }
                // After registration starts macOS may need the app in place
                // while the user reviews its background permission.
                try keeper.start(bookmark: grant)
                return "Starting icon helper."
            }
            let saved = savedIconAccess()
            defer { saved?.url.stopAccessingSecurityScopedResource() }
            let grant: URL?
            if keeper.mode == .needsAccess {
                guard command.prompt else { throw Problem("Renew file access with --prompt.", code: 77) }
                grant = try authorize(menu.file, "Keep Icon Hidden")
            } else {
                grant = try permission(for: menu, command: command, label: "Keep Icon Hidden")
            }
            defer { grant?.stopAccessingSecurityScopedResource() }
            let expected = menu.file.standardizedFileURL
            if let grant, grant.standardizedFileURL.path != expected.path { throw Problem("Unexpected file. No changes.") }
            _ = try MenuItems(menu.read())
            let bookmark = try grant.map { try IconFileAccess.create(for: $0) } ?? saved?.bookmark
            try keeper.start(bookmark: bookmark)
            return "Starting icon helper."
        case .iconStop: return "Keep mode is off."
        case .hide, .show, .restore:
            return try changeActivity(command, undo)
        case .iconHide, .iconRestore:
            return try changeIcon(command, undo)
        }
    }

    private func changeActivity(_ command: Command, _ state: Undo) throws -> String {
        var undo = state
        let hide = command.action == .hide
        let before = try Activity(activity.read())
        let ids: [String]
        if command.action == .show {
            let selected = Set(command.ids)
            guard selected.isSubset(of: before.apps.keys) else { throw Problem("The app list changed. Try again.") }
            ids = selected.intersection(before.hidden).sorted()
        } else {
            ids = hide ? try before.pending(command.ids) : undo.added
        }
        guard !ids.isEmpty else {
            if hide && !before.apps.isEmpty {
                if !command.dry { refresh() }
                return command.dry ? "Would refresh the menu bar." : "Refresh requested."
            }
            return hide ? "No apps listed." : "No count changes to undo."
        }
        if command.dry {
            let names = ids.map { before.apps[$0] ?? $0 }.joined(separator: ", ")
            return (hide ? "Would mute " : "Would restore ") + names
        }
        let grant = try permission(for: activity, command: command, label: hide ? "Hide Count" : "Restore Count")
        defer { grant?.stopAccessingSecurityScopedResource() }
        let now = try Activity(activity.read())
        guard before.original == now.original else {
            throw Problem("Settings changed. Please retry.")
        }
        if command.action != .restore && !Set(ids).isSubset(of: now.apps.keys) {
            throw Problem("The app list changed. Review it again.")
        }
        let next: NSArray?
        if hide {
            if undo.added.isEmpty { undo.removeEmptyList = now.original == nil }
            undo.added = Array(Set(undo.added + ids)).sorted()
            next = (now.hidden + ids) as NSArray
            try undo.save(journal)
        } else {
            let removing = Set(ids)
            let kept = now.hidden.filter { !removing.contains($0) }
            next = kept.isEmpty && undo.removeEmptyList ? nil : kept as NSArray
        }
        if now.original != next {
            do {
                try activity.write(from: now.original, to: next)
            } catch {
                // Don't claim an undo for a rejected write. If the saved state is
                // uncertain, retain the recovery record instead of guessing.
                if hide, let persisted = try? Activity(activity.read()), persisted.original == now.original {
                    try state.save(journal)
                }
                throw error
            }
            refresh()
        }
        if !hide {
            undo.added.removeAll { ids.contains($0) }
            if undo.added.isEmpty { undo.removeEmptyList = false }
            try undo.save(journal)
        }
        if !hide { return "Count settings restored." }
        return Set(now.apps.keys).subtracting(now.hidden).subtracting(ids).isEmpty
            ? "Count muted." : "Saved. Other apps can still trigger the count."
    }

    private func changeIcon(_ command: Command, _ state: Undo) throws -> String {
        let hide = command.action == .iconHide
        if command.dry {
            return hide ? "Would hide the small icon once." : "Would stop the helper and restore the icon."
        }
        let saved = savedIconAccess()
        defer { saved?.url.stopAccessingSecurityScopedResource() }
        if !hide {
            if let keeper, keeper.mode != .off { try keeper.stop() }
            if state.icon == nil { return "No icon change to undo." }
        }
        let grant = try permission(for: menu, command: command, label: hide ? "Hide Icon" : "Restore Icon")
        defer { grant?.stopAccessingSecurityScopedResource() }
        return try applyIcon(hide: hide, state: state, items: MenuItems(menu.read()))
    }

    func applyIcon(hide: Bool, state: Undo, items initial: MenuItems, keeping: IconCheck? = nil) throws -> String {
        var undo = state
        var items = initial
        if hide && undo.icon == nil {
            switch items.allowed {
            case false:
                guard keeping == .reapply else { return "Icon already hidden in settings." }
                undo.icon = .disabled
            case true: undo.icon = .allowed
            case nil: undo.icon = items.original == nil ? .missingKey : .missingEntry
            }
            try undo.save(journal)
        }

        // MenuBarAgent responds to a visibility transition. Re-read between writes
        // so another app added during that transition stays in the list.
        func set(_ value: Bool?, removeEmpty: Bool = false) throws {
            let new = try items.updated(value, removeEmptyKey: removeEmpty)
            try menu.write(from: items.original as NSData?, to: new as NSData?)
            Thread.sleep(forTimeInterval: 0.45)
            items = try MenuItems(menu.read())
            guard items.allowed == value else {
                throw Problem("Control Center changed the icon setting again. The restore record was kept.")
            }
        }

        if hide {
            let prior = items.allowed
            do {
                for value in (keeping ?? .reapply).visibilityChanges(from: prior) {
                    try set(value)
                }
            } catch {
                if state.icon == nil, let persisted = try? MenuItems(menu.read()), persisted.allowed == prior {
                    try state.save(journal)
                }
                throw error
            }
            return "Icon preference saved."
        } else {
            switch undo.icon {
            case .disabled:
                if items.allowed != false { try set(false) }
            case .allowed:
                if items.allowed != true { try set(true) }
            case .missingEntry, .missingKey:
                if items.allowed != nil {
                    // Validate ownership before making the first of two writes.
                    _ = try items.updated(nil)
                    if items.allowed == false { try set(true) }
                    try set(nil, removeEmpty: undo.icon == .missingKey)
                }
            case nil: return "No icon change to undo."
            }
            undo.icon = nil
            try undo.save(journal)
            return "Icon preference restored."
        }
    }
}

// Giving an open panel a file URL selects that file. nameFieldStringValue is
// ignored by NSOpenPanel and would leave the user browsing Library/Preferences.
@MainActor
enum Consent {
    static func panel(for target: URL, action: String) -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.title = "BadgeFold"
        panel.prompt = "Allow"
        if action == "Keep Icon Hidden" {
            panel.message = "BadgeFold · Keep Icon Hidden\nAllow BadgeFold to remember this Control Center file so it can reapply the icon setting after unlock."
        } else {
            let setting = target.lastPathComponent == "group.com.apple.controlcenter.plist" ? "small icon" : "blue count"
            panel.message = "BadgeFold · \(action)\nAllow this file to update the \(setting) once. Access won’t be saved."
        }
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.canCreateDirectories = false
        panel.showsHiddenFiles = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = target
        return panel
    }

    static func authorize(_ target: URL, action: String) throws -> URL? {
        let app = NSApplication.shared
        if app.activationPolicy() != .regular && !app.setActivationPolicy(.accessory) {
            throw Problem("Couldn’t present the file approval window.", code: 77)
        }
        app.activate()
        let picker = panel(for: target, action: action)
        guard picker.runModal() == .OK, let chosen = picker.url else {
            throw Problem("Cancelled. This setting was left alone.", code: 130)
        }
        guard chosen.standardizedFileURL.path == target.standardizedFileURL.path,
              IconFileAccess.isRegularFile(chosen) else {
            chosen.stopAccessingSecurityScopedResource()
            throw Problem("That location is different. Retry and click Allow without navigating away.")
        }
        return chosen
    }
}

#if !TESTING && !BADGEFOLD_HELPER
@main
struct Main {
    @MainActor static func main() {
        do {
            let args = Array(CommandLine.arguments.dropFirst()).filter { !$0.hasPrefix("-psn_") }
            if args == ["--test-ui"] { try BadgeFoldWindow.selfTest(); return }
            let fromFinder = getppid() == 1 && Bundle.main.bundleURL.pathExtension == "app"
            let launch = try Launch(args, fromFinder: fromFinder)
            if case let .command(command) = launch {
                if command.action == .version { print(version); return }
                if command.action == .help { print(usage); return }
            }
            guard getuid() != 0 else { throw Problem("Run badgefold as your own user, without sudo.") }
            guard #available(macOS 27.3, *) else { throw Problem("BadgeFold needs macOS 27.3 or later.") }
            // Ask Launch Services to focus an existing window or launch the app.
            // A shell command should return immediately and leave Terminal usable.
            if case .window = launch, !fromFinder, let binary = Bundle.main.executableURL,
               let bundle = Launch.application(for: binary) {
                guard NSWorkspace.shared.open(bundle) else { throw Problem("Couldn’t open BadgeFold.") }
                return
            }
            let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
            let blue = library.appendingPathComponent("Preferences/com.apple.universalaccess.plist")
            let cc = library.appendingPathComponent("Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist")
            let journal = library.appendingPathComponent("Application Support/BadgeFold/restore.json")
            let tool = BadgeFold(
                activity: Preference(file: blue, domain: "com.apple.universalaccess", key: hiddenKey),
                menu: Preference(file: cc, domain: cc.deletingPathExtension().path, key: trackedKey),
                journal: journal, authorize: { url, action in
                    if Thread.isMainThread {
                        return try MainActor.assumeIsolated { try Consent.authorize(url, action: action) }
                    }
                    return try DispatchQueue.main.sync { try Consent.authorize(url, action: action) }
                }, refresh: {
                    let name = "com.apple.accessibility.api-usage.live-activity-hidden-clients.changed" as CFString
                    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                                         CFNotificationName(rawValue: name), nil, nil, true)
                }, keeper: IconKeeper(library: library, directory: journal.deletingLastPathComponent()))
            switch launch {
            case .window:
                BadgeFoldWindow.open(tool)
            case .terminal:
                try Terminal.run(tool)
            case .command(let command):
                print(try tool.run(command))
            }
        } catch {
            FileHandle.standardError.write(Data("badgefold: \(error.localizedDescription)\n".utf8))
            exit((error as? Problem)?.code ?? 1)
        }
    }
}
#endif
