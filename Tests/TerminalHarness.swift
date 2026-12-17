import Foundation

// The CI runner may have no logged-in desktop or app-control history.
@main
struct TerminalHarness {
    static func main() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("activity.plist")
        let clients = [["client": ["identityKey": "bundle:org.example.test", "displayName": "Example"]]]
        let data = try pack(["version": 1, "clients": clients] as Dict)
        try pack(["DisplayInUseState": data]).write(to: file)
        let pref = Preference(file: file, domain: file.deletingPathExtension().path, key: hiddenKey)
        let tool = BadgeFold(activity: pref, menu: pref, journal: folder.appendingPathComponent("restore.json"),
                             authorize: { _, _, _ in fatalError("Tests must not open macOS dialogs") },
                             refresh: { fatalError("Tests must not refresh macOS preferences") }, hasAccess: { _ in false })
        try tool.start(Command([]))
    }
}
