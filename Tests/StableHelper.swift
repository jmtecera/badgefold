import Foundation

// Exercise the packaged helper in a disposable Cellar and support directory.
// The only helper argument this test runs is --version. No job is registered.
@main
struct StableHelperTest {
    static let fm = FileManager.default
    static let identifier = "com.github.jmtecera.badgefold.helper"
    static let executablePath = "Contents/MacOS/BadgeFoldHelper"

    static func expect(_ name: String, _ condition: @autoclosure () throws -> Bool) throws {
        guard try condition() else { throw Problem("Failed: " + name) }
        print("PASS " + name)
    }

    static func reject(_ name: String, _ operation: () throws -> Void) throws {
        do { try operation() }
        catch { print("PASS " + name); return }
        throw Problem("Expected rejection: " + name)
    }

    static func inode(_ url: URL) throws -> UInt64 {
        let attrs = try fm.attributesOfItem(atPath: url.path)
        guard let value = attrs[.systemFileNumber] as? NSNumber else { throw Problem("Missing inode") }
        return value.uint64Value
    }

    static func codesign(_ args: [String]) throws -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        task.arguments = args
        task.standardError = FileHandle.nullDevice
        try task.run()
        task.waitUntilExit()
        return task.terminationStatus == 0
    }

    static func checkPackage(_ store: HelperStore) throws {
        let info = store.app.appendingPathComponent("Contents/Info.plist")
        let agent = store.app.appendingPathComponent("Contents/Library/LaunchAgents/\(identifier).reapply.plist")
        let icon = store.app.appendingPathComponent("Contents/Resources/BadgeFold.icns")
        guard let metadata = try unpack(Data(contentsOf: info)) as? Dict,
              let job = try unpack(Data(contentsOf: agent)) as? Dict else { throw Problem("Missing helper metadata") }
        try expect("helper has its own identity and version",
                   metadata["CFBundleIdentifier"] as? String == identifier &&
                   metadata["CFBundleShortVersionString"] as? String == HelperStore.revision &&
                   metadata["CFBundleVersion"] as? String == HelperStore.revision &&
                   metadata["CFBundleExecutable"] as? String == "BadgeFoldHelper")
        try expect("helper includes the Eclipse icon",
                   metadata["CFBundleIconFile"] as? String == "BadgeFold.icns" &&
                   Data(contentsOf: icon).prefix(4) == Data("icns".utf8))
        try expect("login item targets only the helper's relative executable",
                   job["Label"] as? String == identifier + ".reapply" && job["Program"] == nil &&
                   job["BundleProgram"] as? String == executablePath &&
                   job["ProgramArguments"] as? [String] == ["BadgeFoldHelper", "icon", "watch"] &&
                   store.executable.path == store.app.appendingPathComponent(executablePath).path &&
                   store.executable.resolvingSymlinksInPath().path == store.executable.path)
        try expect("copied bundle retains its signature", try codesign(["--verify", "--strict", store.app.path]))
    }

    static func checkVersion(_ store: HelperStore) throws {
        let task = Process()
        task.executableURL = store.executable
        task.arguments = ["--version"]
        let output = Pipe()
        task.standardOutput = output
        try task.run()
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let version = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        try expect("helper runs after removing the Cellar", task.terminationStatus == 0 && version == HelperStore.revision)
    }

    static func run() throws {
        let source = CommandLine.arguments.dropFirst().first ?? ".build/BadgeFold.app/Contents/Helpers/BadgeFold Helper.app"
        let payload = URL(fileURLWithPath: source)
        try expect("build includes a helper", fm.isExecutableFile(atPath: payload.appendingPathComponent(executablePath).path))
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("badgefold-\(UUID())")
        let support = root.appendingPathComponent("Application Support/BadgeFold")
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: support, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let undo = support.appendingPathComponent("restore.json")
        let original = Data("unrelated user state".utf8)
        try original.write(to: undo)

        func cellar(_ release: String) throws -> (URL, HelperStore) {
            let keg = root.appendingPathComponent("Cellar/badgefold/\(release)")
            let copy = keg.appendingPathComponent("libexec/BadgeFold.app/Contents/Helpers/BadgeFold Helper.app")
            try fm.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: payload, to: copy)
            return (keg, HelperStore(directory: support, payload: copy))
        }

        let (oldKeg, first) = try cellar("1.0")
        try expect("helper destination stays under private support",
                   first.app.standardizedFileURL.path.hasPrefix(support.standardizedFileURL.path + "/"))
        try expect("first install copies the helper", try first.install())
        try checkPackage(first)
        let bundleInode = try inode(first.app)
        let binaryInode = try inode(first.executable)
        try fm.removeItem(at: oldKeg)
        try checkVersion(first)

        let (newKeg, next) = try cellar("1.1")
        try expect("upgrading the main app keeps the same helper path", next.app == first.app)
        try expect("identical helper needs no update", try !next.install())
        try expect("same helper preserves bundle and executable inodes",
                   try inode(next.app) == bundleInode && inode(next.executable) == binaryInode)
        try fm.removeItem(at: newKeg)
        try checkVersion(next)

        let broken = root.appendingPathComponent("Damaged.app")
        try fm.copyItem(at: payload, to: broken)
        let damaged = broken.appendingPathComponent(executablePath)
        try Data("invalid executable".utf8).write(to: damaged, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: damaged.path)
        let invalid = HelperStore(directory: support, payload: broken)
        try reject("damaged payload cannot replace a working helper") { _ = try invalid.install() }
        try fm.removeItem(at: broken)
        try fm.copyItem(at: payload, to: broken)
        try original.write(to: broken.appendingPathComponent("Contents/Resources/BadgeFold.icns"), options: .atomic)
        try reject("tampered signed resources fail even with an unmodified executable") { _ = try invalid.install() }
        try expect("rejected update leaves the previous helper intact", try inode(next.executable) == binaryInode)
        try checkVersion(next)
        try next.remove()
        try expect("uninstall works after deleting both main app versions", !fm.fileExists(atPath: next.app.path))
        try expect("uninstall preserves unrelated files", try Data(contentsOf: undo) == original)

        let store = HelperStore(directory: support, payload: payload)
        try expect("reinstallation returns to the same location", try store.app == first.app && store.install())
        let receipt = support.appendingPathComponent("helper.sha256")
        let trusted = try Data(contentsOf: receipt)
        try original.write(to: receipt, options: .atomic)
        try reject("receipt mismatch blocks replacement") { _ = try store.install() }
        try reject("receipt mismatch blocks removal") { try store.remove() }
        try trusted.write(to: receipt, options: .atomic)
        try store.verifyInstalled()
        try store.remove()
        try expect("repeated removal keeps undo data", try Data(contentsOf: undo) == original)

        // An upgrade leaves the older helper in place until someone asks to update it.
        let older = root.appendingPathComponent("Older.app")
        try fm.copyItem(at: payload, to: older)
        let olderInfo = older.appendingPathComponent("Contents/Info.plist")
        var previous = try unpack(Data(contentsOf: olderInfo)) as? Dict ?? [:]
        previous["CFBundleVersion"] = "1.0.0"
        try pack(previous).write(to: olderInfo, options: .atomic)
        try expect("the older helper is signed", try codesign(["--force", "--sign", "-", "--timestamp=none", older.path]))
        try expect("the older helper installs", try HelperStore(directory: support, payload: older).install() && store.needsUpdate)
        let olderInode = try inode(store.executable)
        try reject("an older helper is never replaced in place") { _ = try store.install() }
        try expect("a refused replacement keeps the older helper", try inode(store.executable) == olderInode && store.needsUpdate)
        try store.remove()
        try expect("removing it makes room for the current helper", try store.install() && !store.needsUpdate)
        try store.remove()

        let elsewhere = root.appendingPathComponent("Elsewhere.app")
        try fm.copyItem(at: payload, to: elsewhere)
        try fm.createDirectory(at: store.app.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: store.app, withDestinationURL: elsewhere)
        try reject("installation rejects a symlink to a valid helper") { _ = try store.install() }
        try reject("removal refuses a symlinked helper") { try store.remove() }
        try expect("removal never follows an app symlink", fm.fileExists(atPath: elsewhere.appendingPathComponent(executablePath).path))
        if fm.fileExists(atPath: store.app.path) { try fm.removeItem(at: store.app) }
        try fm.copyItem(at: payload, to: store.app)
        let info = store.app.appendingPathComponent("Contents/Info.plist")
        var foreign = try unpack(Data(contentsOf: info)) as? Dict ?? [:]
        foreign["CFBundleIdentifier"] = "org.example.different-app"
        try pack(foreign).write(to: info, options: .atomic)
        let marker = store.app.appendingPathComponent("unrelated.txt")
        try original.write(to: marker)
        try reject("installation refuses a different app at the helper path") { _ = try store.install() }
        try reject("removal refuses an unrelated app") { try store.remove() }
        try expect("removal preserves a foreign destination", try Data(contentsOf: marker) == original)

        let link = root.appendingPathComponent("Redirected")
        let target = root.appendingPathComponent("Separate directory")
        try fm.createDirectory(at: target, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try fm.createSymbolicLink(at: link, withDestinationURL: target)
        let redirected = HelperStore(directory: link, payload: payload)
        try reject("installation refuses a redirected support directory") { _ = try redirected.install() }
        try expect("a redirected install creates nothing at its target", try fm.contentsOfDirectory(atPath: target.path).isEmpty)
    }

    static func main() {
        do { try run() }
        catch { print("FAIL", error); exit(1) }
    }
}
