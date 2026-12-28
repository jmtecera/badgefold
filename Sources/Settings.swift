import CoreFoundation
import Foundation

// Versions through 0.7 recorded only what they changed. Never infer ownership
// from a saved permission, a running app, or the current macOS setting.
struct LegacyUndo: Decodable {
    enum Icon: String, Decodable { case allowed, missingEntry, missingKey, disabled }
    let added: [String]
    let removeEmptyList: Bool
    let icon: Icon?

    static let clients = "APIUsageLiveActivityHiddenClients"
    static let tracked = "trackedApplications"
    static let invalid = Problem("BadgeFold couldn’t recognize the old settings. Check for an update before trying again.")

    // Control Center encodes alternating key/value pairs in a nested property list.
    // A missing entry or a currently enabled icon needs no repair. An icon that
    // was already disabled before BadgeFold was installed stays that way.
    func restoreIcon(_ value: NSObject) throws -> NSObject? {
        guard let icon, icon != .disabled else { return value }
        guard let data = value as? Data, var entries = try? Self.unpack(data) as? [Any],
              entries.count.isMultiple(of: 2) else { throw Self.invalid }
        let id = "com.apple.accessibility.AXVisualSupportAgent"
        var found: Int?
        for i in stride(from: 0, to: entries.count, by: 2) {
            guard let key = entries[i] as? [String: Any], entries[i + 1] is [String: Any] else { throw Self.invalid }
            if (key["bundle"] as? [String: Any])?["_0"] as? String == id {
                guard found == nil else { throw Self.invalid }
                found = i
            }
        }
        guard let index = found else { return value }
        guard var item = entries[index + 1] as? [String: Any], let flag = item["isAllowed"] as? NSNumber,
              CFGetTypeID(flag) == CFBooleanGetTypeID() else { throw Self.invalid }
        guard !flag.boolValue else { return value }
        if icon == .allowed {
            item["isAllowed"] = true
            entries[index + 1] = item
        } else {
            // Only delete a pair in the exact form BadgeFold inserted. macOS or
            // another utility may since have added unrelated configuration to it.
            let location = ["bundle": ["_0": id]]
            let expected: [String: Any] = ["isAllowed": false, "location": location, "menuItemLocations": [location]]
            guard (entries[index] as? NSDictionary)?.isEqual(to: location) == true,
                  (item as NSDictionary).isEqual(to: expected) else {
                throw Problem("Control Center changed the old icon settings. BadgeFold left them in place.")
            }
            entries.removeSubrange(index...(index + 1))
        }
        if entries.isEmpty && icon == .missingKey { return nil }
        return try PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0) as NSData
    }

    static func unpack(_ data: Data) throws -> Any {
        try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
    }
}

// Read-only information for the apps command and the Live Activity instructions.
struct LegacyActivity {
    private let apps: [String: String]
    let hidden: Set<String>

    init(_ fields: [String: Any]) throws {
        var names = [String: String]()
        if let raw = fields["DisplayInUseState"] {
            guard let data = raw as? Data, let state = try? LegacyUndo.unpack(data) as? [String: Any],
                  state["version"] as? Int == 1, let entries = state["clients"] as? [[String: Any]] else { throw LegacyUndo.invalid }
            for entry in entries {
                guard let client = entry["client"] as? [String: Any], let identity = client["identityKey"] as? String,
                      let prefix = ["bundle:", "path:"].first(where: { identity.hasPrefix($0) }) else { throw LegacyUndo.invalid }
                let id = String(identity.dropFirst(prefix.count))
                guard !id.isEmpty, id.rangeOfCharacter(from: .controlCharacters) == nil else { throw LegacyUndo.invalid }
                let name = (client["displayName"] as? String ?? "")
                    .components(separatedBy: .controlCharacters).joined(separator: " ").trimmingCharacters(in: .whitespaces)
                names[id] = name.isEmpty ? id : name
            }
        }
        apps = names
        hidden = Set(fields[LegacyUndo.clients] as? [String] ?? [])
    }

    func mutedApps(limitedTo ids: [String]?) -> [String] {
        let muted = ids.map { hidden.intersection($0) } ?? hidden
        return muted.compactMap { id -> String? in
            guard let name = apps[id] else { return nil }
            // Path-based clients may have no display name. Keep full paths out of the window.
            return name.hasPrefix("/") ? (name as NSString).lastPathComponent : name
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var list: String {
        guard !apps.isEmpty else { return "macOS lists no apps right now." }
        return apps.sorted {
            $0.value == $1.value ? $0.key < $1.key : $0.value.localizedStandardCompare($1.value) == .orderedAscending
        }.map { id, name in
            "\(name)  [\(id)]" + (hidden.contains(id) ? "  (Live Activity off)" : "")
        }.joined(separator: "\n")
    }
}
