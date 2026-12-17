import AppKit
import CoreFoundation
import Darwin
import Foundation

let version = "0.2.0"
let usage = """
badgefold \(version)  •  Menu bar activity display for macOS 27.3

  badgefold                          Review apps, then choose what to hide or restore
  badgefold status                   List current apps and saved display preferences
  badgefold hide [APP_ID ...]        Hide the blue count for current apps or selected IDs
  badgefold restore                  Undo only the app changes made by BadgeFold
  badgefold icon hide                Separately hide the small fallback icon
  badgefold icon restore             Undo the small icon change
  badgefold --version                Print the version

Use --dry-run with a command to preview changes. If macOS asks for access,
the item is already selected. Hiding a badge does not revoke app permissions.
New apps can bring back the count. Run badgefold again to review them.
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

    func read() throws -> Dict {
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
        for _ in 0..<40 {
            if let fields = try? read(), fields[key] as? NSObject == new { return }
            Thread.sleep(forTimeInterval: 0.075)
        }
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
    enum Icon: String, Codable { case allowed, missingEntry, missingKey }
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
    enum Action { case status, hide, restore, iconHide, iconRestore, version, help }
    let action: Action
    let dry: Bool
    var ids: [String] = []

    init(_ arguments: [String]) throws {
        dry = arguments.contains("--dry-run")
        let args = arguments.filter { $0 != "--dry-run" }
        switch args {
        case [], ["status"]: action = .status
        case ["--version"], ["-V"]: action = .version
        case ["-h"], ["--help"], ["help"]: action = .help
        case ["restore"]: action = .restore
        case ["icon", "hide"]: action = .iconHide
        case ["icon", "restore"]: action = .iconRestore
        default:
            guard args.first == "hide", !args.dropFirst().contains(where: { $0.hasPrefix("-") }) else {
                throw Problem("Unknown command or option. Run badgefold --help.", code: 64)
            }
            action = .hide
            ids = Array(args.dropFirst())
        }
    }
}

struct BadgeFold {
    let activity: Preference
    let menu: Preference
    let journal: URL
    let authorize: (URL, Bool, String) throws -> URL?
    let refresh: () -> Void

    // A bare command in a terminal offers a choice. Piped input and CI stay read-only.
    func interactive(read: () -> String? = { readLine() }) throws {
        try run(Command(["status"]))
        let reviewed = try Activity(activity.read())
        let pending = try reviewed.pending([])
        let record = try Undo.load(journal)
        let canUndo = !record.added.isEmpty || record.icon != nil
        print()
        print("  1   " + (pending.isEmpty ? "Refresh the blue count" : "Hide the blue count for these apps"))
        print("  2   Hide the count and the small icon")
        if canUndo { print("  3   Restore changes recorded by BadgeFold") }
        print()
        print("Hiding these indicators makes app control less visible. Access stays the same.")
        print("Choose an option, or press Return to quit: ", terminator: "")
        fflush(stdout)
        let answer = read()?.trimmingCharacters(in: .whitespaces) ?? ""
        switch answer {
        case "", "q": return
        case "1", "2":
            // Limit the change to the list reviewed before the prompt.
            if !reviewed.apps.isEmpty {
                try run(Command(["hide"] + reviewed.apps.keys.sorted()))
            } else { print("No apps are currently listed.") }
            if answer == "2" { try run(Command(["icon", "hide"])) }
        case "3" where canUndo:
            if !record.added.isEmpty { try run(Command(["restore"])) }
            if record.icon != nil { try run(Command(["icon", "restore"])) }
        default: throw Problem("Unknown option. Run badgefold to try again.", code: 64)
        }
    }

    func run(_ command: Command) throws {
        // Serialize mutating commands, including their restore records. Re-reading
        // the preferences still matters since System Settings can edit them too.
        var lock: Int32 = -1
        if !command.dry && [.hide, .restore, .iconHide, .iconRestore].contains(command.action) {
            let folder = journal.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            lock = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard lock >= 0 else { throw Problem("Cannot open the BadgeFold restore folder.") }
            guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
                close(lock)
                throw Problem("Another BadgeFold command is open. Finish it before trying again.")
            }
        }
        defer { if lock >= 0 { close(lock) } }
        let undo = try Undo.load(journal)
        switch command.action {
        case .version: print(version)
        case .help: print(usage)
        case .status:
            let current = try Activity(activity.read())
            print("BadgeFold  \(version)   •   \(current.apps.count) apps reported by macOS")
            for id in current.apps.keys.sorted() {
                let status = current.hidden.contains(id) ? "Muted  " : "Enabled"
                print("  \(status)  \(current.apps[id]!)  [\(id)]")
            }
            print("Live Activity preferences · \(undo.added.count) saved for undo")
            print("Small icon · \(undo.icon == nil ? "unmanaged" : "hide requested") (visibility not checked)")
        case .hide, .restore:
            try changeActivity(command, undo)
        case .iconHide, .iconRestore:
            try changeIcon(command, undo)
        }
    }

    private func changeActivity(_ command: Command, _ state: Undo) throws {
        var undo = state
        let hide = command.action == .hide
        let before = try Activity(activity.read())
        let ids = hide ? try before.pending(command.ids) : undo.added
        guard !ids.isEmpty else {
            if hide && !before.apps.isEmpty {
                if !command.dry { refresh() }
                print(command.dry ? "Would refresh the saved preferences." : "Already muted. Asked macOS to refresh the menu bar.")
                if !Set(before.apps.keys).subtracting(before.hidden).isEmpty {
                    print("Other apps can still trigger the blue count. Run badgefold status.")
                }
            } else {
                print(hide ? "No apps are currently listed." : "No blue count changes to restore.")
            }
            return
        }
        print(hide ? "Disable Live Activity for these apps:" : "Restore Live Activity for these apps:")
        for id in ids { print("  \(before.apps[id] ?? id)  [\(id)]") }
        print("App control permissions stay the same. New apps may bring the count back.")
        if command.dry { print("Dry run. No changes."); return }
        let grant = try authorize(activity.file, false, hide ? "Hide Count" : "Restore Count")
        defer { grant?.stopAccessingSecurityScopedResource() }
        let now = try Activity(activity.read())
        guard before.original == now.original else {
            throw Problem("Live Activity settings changed while the picker was open. Please retry.")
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
            undo.added = []
            undo.removeEmptyList = false
            try undo.save(journal)
        }
        print(hide ? "Saved and requested a menu bar refresh. Undo with badgefold restore." : "Restored the blue count settings.")
        if hide, !Set(now.apps.keys).subtracting(now.hidden).subtracting(ids).isEmpty {
            print("Another app can still trigger the count. See badgefold status.")
        }
    }

    private func changeIcon(_ command: Command, _ state: Undo) throws {
        var undo = state
        let hide = command.action == .iconHide
        if !hide && undo.icon == nil { print("No small icon change to restore."); return }
        print(hide ? "Hide the fallback indicator for all apps." : "Restore the fallback indicator setting.")
        print("Only the System & App Protection Override entry in Control Center will be edited.")
        if command.dry { print("Dry run. Control Center was not opened."); return }
        let grant = try authorize(menu.file.deletingLastPathComponent(), true, hide ? "Hide Icon" : "Restore Icon")
        defer { grant?.stopAccessingSecurityScopedResource() }
        var items = try MenuItems(menu.read())
        if hide && undo.icon == nil {
            if items.allowed == false {
                print("The icon was already disabled outside BadgeFold. Leaving it alone.")
                return
            }
            undo.icon = items.allowed != nil ? .allowed : (items.original == nil ? .missingKey : .missingEntry)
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
                if items.allowed != true { try set(true) }
                try set(false)
            } catch {
                if state.icon == nil, let persisted = try? MenuItems(menu.read()), persisted.allowed == prior {
                    try state.save(journal)
                }
                throw error
            }
            print("Saved the small icon preference. Run badgefold icon restore to undo.")
        } else {
            if items.allowed == false || (items.allowed == nil && undo.icon == .allowed) { try set(true) }
            if undo.icon != .allowed && items.allowed != nil {
                try set(nil, removeEmpty: undo.icon == .missingKey)
            }
            undo.icon = nil
            try undo.save(journal)
            print("Restored the small icon setting.")
        }
    }
}

// Giving an open panel a file URL selects that file. nameFieldStringValue is
// ignored by NSOpenPanel and would leave the user browsing Library/Preferences.
@MainActor
enum Consent {
    static func panel(for target: URL, folder: Bool, action: String) -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.title = "BadgeFold"
        panel.prompt = "Allow"
        panel.message = folder
            ? "BadgeFold · \(action)\nAllow access to this Control Center Preferences folder for the small icon. This affects all apps. Click Allow without selecting anything else."
            : "BadgeFold · \(action)\nAllow access to the selected preference file to update the blue count for the apps listed in Terminal. Click Allow to continue."
        panel.canChooseDirectories = folder
        panel.canChooseFiles = !folder
        panel.canCreateDirectories = false
        panel.showsHiddenFiles = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = target
        return panel
    }

    static func authorize(_ target: URL, folder: Bool, action: String) throws -> URL? {
        let required = folder ? target.appendingPathComponent("group.com.apple.controlcenter.plist") : target
        if access(required.path, R_OK | W_OK) == 0 { return nil }
        print("Click Allow in the macOS window. BadgeFold has selected the \(folder ? "folder" : "file") for you.")
        fflush(stdout)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.activate()
        let picker = panel(for: target, folder: folder, action: action)
        guard picker.runModal() == .OK, let chosen = picker.url else {
            throw Problem("Cancelled. This setting was left alone.", code: 130)
        }
        guard chosen.standardizedFileURL.path == target.standardizedFileURL.path else {
            chosen.stopAccessingSecurityScopedResource()
            throw Problem("That location is different. Retry and click Allow without navigating away.")
        }
        return chosen
    }
}

#if !TESTING
@main
struct Main {
    @MainActor static func main() {
        do {
            let command = try Command(Array(CommandLine.arguments.dropFirst()))
            if command.action == .version { print(version); return }
            if command.action == .help { print(usage); return }
            guard getuid() != 0 else { throw Problem("Run badgefold as your own user, without sudo.") }
            guard #available(macOS 27.3, *) else { throw Problem("BadgeFold needs macOS 27.3 or later.") }
            let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
            let blue = library.appendingPathComponent("Preferences/com.apple.universalaccess.plist")
            let cc = library.appendingPathComponent("Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist")
            let journal = library.appendingPathComponent("Application Support/BadgeFold/restore.json")
            let tool = BadgeFold(
                activity: Preference(file: blue, domain: "com.apple.universalaccess", key: hiddenKey),
                menu: Preference(file: cc, domain: cc.deletingPathExtension().path, key: trackedKey),
                journal: journal, authorize: Consent.authorize, refresh: {
                    let name = "com.apple.accessibility.api-usage.live-activity-hidden-clients.changed" as CFString
                    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                                         CFNotificationName(rawValue: name), nil, nil, true)
                })
            if CommandLine.arguments.count == 1 && isatty(STDIN_FILENO) == 1 && isatty(STDOUT_FILENO) == 1 {
                try tool.interactive()
            } else {
                try tool.run(command)
            }
        } catch {
            FileHandle.standardError.write(Data("badgefold: \(error.localizedDescription)\n".utf8))
            exit((error as? Problem)?.code ?? 1)
        }
    }
}
#endif
