import Foundation

// Every test uses a distinct absolute domain in a disposable directory. No real
// menu bar settings, access requests, login items or menu bar restarts are involved.
@main
private enum MenuBarTests {
    static let manager = FileManager.default
    static let key = "MenuBarDeniedLiveActivityBundleIDs"
    static let indicator = "com.apple.accessibility.AXVisualSupportAgent"

    static func check(_ title: String, _ condition: @autoclosure () throws -> Bool) throws {
        guard try condition() else { throw Problem("Failed: " + title) }
        print("PASS " + title)
    }

    static func rejected(_ title: String, code: Int32? = nil, _ call: () throws -> Void) throws {
        do { try call() }
        catch let error as Problem where code == nil || code == error.code { print("PASS " + title); return }
        throw Problem("Expected a refusal: " + title)
    }

    struct Fixture {
        let folder: URL
        var file: URL { folder.appendingPathComponent("com.apple.MenuBar.plist") }
        var bar: MenuBar { MenuBar(folder: folder) }

        init(_ root: URL, _ fields: Any? = nil) throws {
            folder = root.appendingPathComponent(UUID().uuidString)
            try manager.createDirectory(at: folder, withIntermediateDirectories: false)
            if let fields { try save(fields) }
        }

        func save(_ fields: Any) throws {
            let bytes = try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0)
            try bytes.write(to: file, options: .atomic)
        }

        func read() throws -> NSDictionary {
            guard let fields = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? NSDictionary
            else { throw Problem("Unexpected test file") }
            return fields
        }
    }

    static func realPreferences(_ root: URL) throws {
        let empty = try Fixture(root)
        try check("an absent file has no hidden badge", try !empty.bar.isHidden())
        try empty.bar.checkWritable()
        try check("checking a new folder does not create a file", !manager.fileExists(atPath: empty.file.path))
        try check("showing an already visible badge creates no file", try !empty.bar.setHidden(false) && !manager.fileExists(atPath: empty.file.path))
        try check("a first hide creates the menu bar preference", try empty.bar.setHidden(true))
        try check("the actual preference is a list with exactly one ID", try empty.read().isEqual(to: [key: [indicator]]))
        try check("a fresh adapter sees the saved hide", try empty.bar.isHidden())
        try check("hiding twice changes nothing", try !empty.bar.setHidden(true))
        try check("restoring the last entry removes the key", try empty.bar.setHidden(false) && empty.read()[key] == nil)
        try check("a fresh adapter sees the restored setting", try !empty.bar.isHidden())

        let other = ["org.test.One", "org.test.Two", "org.test.One", indicator + ".other"]
        let original: [String: Any] = [key: other, "Other": ["number": 9, "data": Data([2, 3])] as [String: Any]]
        let existing = try Fixture(root, original)
        try check("hide preserves order and duplicates in other activities", try existing.bar.setHidden(true)
                  && existing.read()[key] as? [String] == other + [indicator])
        try check("show restores nested and unrelated values exactly", try existing.bar.setHidden(false) && existing.read().isEqual(to: original))
        let duplicate = try Fixture(root, [key: [indicator] + other + [indicator]])
        try check("an existing hide is not rewritten", try !duplicate.bar.setHidden(true))
        try check("show removes only exact indicator entries", try duplicate.bar.setHidden(false) && duplicate.read()[key] as? [String] == other)
        let sibling = try Fixture(root, ["unknown": true])
        try check("adding the key leaves a neighboring boolean alone", try sibling.bar.setHidden(true) && sibling.read()["unknown"] as? Bool == true)
        try check("restoring a previously absent key preserves neighboring values",
                  try sibling.bar.setHidden(false) && sibling.read().isEqual(to: ["unknown": true]))
    }

    static func badFiles(_ root: URL) throws {
        let unexpected: [Any] = [[indicator], [key: 1], [key: indicator], [key: ["one", false] as [Any]], [key: [""]]]
        for (index, fields) in unexpected.enumerated() {
            let invalid = try Fixture(root, fields)
            let bytes = try Data(contentsOf: invalid.file)
            try rejected("unrecognized preference shape \(index) is rejected") { try invalid.bar.setHidden(true) }
            try check("unrecognized preference shape \(index) is preserved", try Data(contentsOf: invalid.file) == bytes)
        }
        let invalid = try Fixture(root)
        try Data("bad data".utf8).write(to: invalid.file)
        try rejected("invalid plist is not an empty list") { try invalid.bar.setHidden(true) }
        let target = try Fixture(root, [key: ["one"]])
        let symlink = try Fixture(root)
        try manager.createSymbolicLink(at: symlink.file, withDestinationURL: target.file)
        try rejected("a linked preference file is rejected") { try symlink.bar.setHidden(true) }
        let alias = root.appendingPathComponent("alias")
        try manager.createSymbolicLink(at: alias, withDestinationURL: target.folder)
        try rejected("a linked preferences folder is rejected") { try MenuBar(folder: alias).setHidden(true) }
        let hardLink = try Fixture(root)
        try manager.linkItem(at: target.file, to: hardLink.file)
        try rejected("a hard-linked file is rejected") { try hardLink.bar.setHidden(true) }
        try check("no linked target was changed", try target.read().isEqual(to: [key: ["one"]]))
        let directory = try Fixture(root)
        try manager.createDirectory(at: directory.file, withIntermediateDirectories: false)
        try rejected("a directory masquerading as a plist is rejected") { try directory.bar.setHidden(true) }

        let restricted = try Fixture(root, [key: ["one"]])
        var writes = 0
        var bar = restricted.bar
        bar.writeValue = { _ in writes += 1 }
        guard chmod(restricted.folder.path, 0) == 0 else { throw Problem("Couldn't restrict test folder") }
        defer { chmod(restricted.folder.path, 0o700) }
        try rejected("an unreadable folder requires access", code: 77) { try bar.setHidden(true) }
        guard chmod(restricted.folder.path, 0o500) == 0 else { throw Problem("Couldn't make test folder read-only") }
        try check("a read-only folder still supports status", try !bar.isHidden())
        try rejected("a read-only folder needs renewed write access", code: 77) { try bar.checkWritable() }
        try rejected("a read-only folder can't receive a change", code: 77) { try bar.setHidden(true) }
        guard chmod(restricted.folder.path, 0o700) == 0, chmod(restricted.file.path, 0o400) == 0 else {
            throw Problem("Couldn't make test file read-only")
        }
        try rejected("a read-only file needs renewed write access", code: 77) { try bar.checkWritable() }
        try rejected("a read-only file can't receive a change", code: 77) { try bar.setHidden(true) }
        try check("insufficient access never sends a write to the preference service", writes == 0)
    }

    static func refusalAndContention(_ root: URL) throws {
        let original = ["example.One"]
        let expected = original + [indicator]
        let f = try Fixture(root, [key: original])
        var writes: [[String]?] = []
        var perceived: [String]? = original
        var bar = f.bar
        bar.saveTimeout = 0
        bar.synchronize = { false }
        bar.readValue = { perceived }
        bar.writeValue = { writes.append($0); perceived = $0 }
        try rejected("refused synchronization requires access", code: 77) { try bar.setHidden(true) }
        bar.synchronize = { true }
        perceived = nil
        try rejected("a missing cached value cannot erase a saved list", code: 75) { try bar.setHidden(true) }
        var reads = 0
        bar.readValue = { reads += 1; return reads == 1 ? original : ["external"] }
        try rejected("a preference change between reads cancels the write", code: 75) { try bar.setHidden(true) }
        try check("no writes before the two reads agree", writes.isEmpty)

        perceived = original
        bar.readValue = { perceived }
        try rejected("a cached write alone cannot count as saved") { try bar.setHidden(true) }
        try check("a refused save restores only the cache value BadgeFold changed", writes == [expected, original])

        writes = []
        bar.writeValue = { writes.append($0); perceived = ["external"] }
        try rejected("a concurrent cache edit is a conflict", code: 75) { try bar.setHidden(true) }
        try check("a conflict never rolls back someone else's cache edit", writes == [expected])
        writes = []
        perceived = original
        bar.writeValue = { writes.append($0); perceived = $0; try! f.save([key: ["external"]]) }
        try rejected("a concurrent disk edit is a conflict", code: 75) { try bar.setHidden(true) }
        try check("a conflicting disk edit is preserved", try writes == [expected] && f.read()[key] as? [String] == ["external"])

        try f.save([key: original])
        writes = []
        perceived = original
        var flushes = 0
        bar.saveTimeout = 1
        bar.writeValue = { writes.append($0); perceived = $0 }
        bar.synchronize = {
            flushes += 1
            if flushes == 3 { try! f.save([key: expected]) }
            return flushes != 2
        }
        try check("a delayed disk save is verified without writing twice", try bar.setHidden(true) && writes == [expected] && flushes == 3)
    }

    static func main() {
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try manager.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? manager.removeItem(at: root) }
            try realPreferences(root)
            try badFiles(root)
            try refusalAndContention(root)
        } catch {
            print("FAIL", error.localizedDescription)
            exit(1)
        }
    }
}
