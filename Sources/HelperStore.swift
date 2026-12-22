import CryptoKit
import Darwin
import Foundation
import Security

// The embedded copy travels with the CLI. Only the installed copy owns a
// login item. Its path, identity and revision are independent of the Cellar.
struct HelperStore {
    static let identifier = "com.github.jmtecera.badgefold.helper"
    static let label = identifier + ".reapply"
    static let name = "BadgeFold Helper.app"
    static let revision = "1.0.1"
    static let updateInstructions = "To update BadgeFold Helper, run badgefold icon stop, then badgefold icon keep --prompt."
    static let program = "Contents/MacOS/BadgeFoldHelper"

    let directory: URL
    let payload: URL
    var app: URL { directory.appendingPathComponent(Self.name) }
    var executable: URL { app.appendingPathComponent(Self.program) }
    var state: URL { directory.appendingPathComponent("helper-session.json") }
    private var receipt: URL { directory.appendingPathComponent("helper.sha256") }
    private var fm: FileManager { .default }

    // A fixed-location helper stays in place across main app upgrades.
    // Report this separately from migration of the older bundled login item.
    // Read the installed copy, not the session: replacing it clears the session
    // first, and an interrupted update must still be offered.
    var needsUpdate: Bool { installedVersion.map { $0 != Self.revision } ?? false }

    private var installedVersion: String? {
        guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")) else { return nil }
        return ((try? unpack(data)) as? Dict)?["CFBundleVersion"] as? String
    }

    static func current(directory: URL) -> Self {
        let app = Bundle.main.executableURL.flatMap(Launch.application) ?? Bundle.main.bundleURL
        return Self(directory: directory, payload: app.appendingPathComponent("Contents/Helpers/\(name)"))
    }

    private func exists(_ path: URL) throws -> Bool {
        var info = stat()
        if lstat(path.path, &info) == 0 { return true }
        if errno == ENOENT { return false }
        throw Problem("Couldn’t inspect the BadgeFold helper.")
    }

    private func checkDirectory() throws {
        var info = stat()
        guard lstat(directory.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR,
              info.st_uid == getuid(), info.st_mode & 0o022 == 0,
              directory.standardizedFileURL.path == directory.resolvingSymlinksInPath().path else {
            throw Problem("The BadgeFold support directory is linked, shared or owned by another user.")
        }
    }

    // Verify the signed resources as well as the executable. Never run a
    // different app or recursively delete extra files at the reserved path.
    private func validate(_ bundle: URL) throws -> Data {
        let invalid = Problem("BadgeFold Helper is damaged or unrecognized. Leaving it alone.")
        let agent = "Contents/Library/LaunchAgents/\(Self.label).plist"
        let files: Set<String> = [Self.program, "Contents/Info.plist", agent,
                                  "Contents/Resources/BadgeFold.icns", "Contents/_CodeSignature/CodeResources"]
        var found = Set<String>()
        func inspect(_ url: URL, _ prefix: String) throws {
            var info = stat()
            guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else { throw invalid }
            for name in try fm.contentsOfDirectory(atPath: url.path) {
                let item = url.appendingPathComponent(name)
                let key = prefix + name
                if files.contains(key), IconFileAccess.isRegularFile(item) { found.insert(key) }
                else if files.contains(where: { $0.hasPrefix(key + "/") }) { try inspect(item, key + "/") }
                else { throw invalid }
            }
        }
        try inspect(bundle, "")
        let binary = bundle.appendingPathComponent(Self.program)
        var code: SecStaticCode?
        guard files == found, fm.isExecutableFile(atPath: binary.path),
              SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess,
              let code, SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures), nil) == errSecSuccess,
              let info = try unpack(Data(contentsOf: bundle.appendingPathComponent("Contents/Info.plist"))) as? Dict,
              info["CFBundleIdentifier"] as? String == Self.identifier,
              info["CFBundleExecutable"] as? String == binary.lastPathComponent,
              let job = try unpack(Data(contentsOf: bundle.appendingPathComponent(agent))) as? Dict,
              job["Label"] as? String == Self.label, job["BundleProgram"] as? String == Self.program,
              job["ProgramArguments"] as? [String] == ["BadgeFoldHelper", "icon", "watch"],
              job["Program"] == nil else { throw invalid }
        return Data(SHA256.hash(data: try Data(contentsOf: binary)))
    }

    func verifyInstalled() throws {
        try checkDirectory()
        guard IconFileAccess.isRegularFile(receipt), try Data(contentsOf: receipt) == validate(app) else {
            throw Problem("The installed helper no longer matches its installation record.")
        }
    }

    @discardableResult
    func install() throws -> Bool {
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try checkDirectory()
        let digest = try validate(payload)
        if try exists(app) {
            try verifyInstalled()
            guard installedVersion == Self.revision else { throw Problem(Self.updateInstructions) }
            return false
        }
        if try exists(receipt) { throw Problem("The helper is missing. Run badgefold icon stop before retrying.") }
        let work = directory.appendingPathComponent(".install-" + UUID().uuidString)
        try fm.createDirectory(at: work, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: work) }
        let staged = work.appendingPathComponent(Self.name)
        try fm.copyItem(at: payload, to: staged)
        guard try validate(staged) == digest else { throw Problem("Couldn’t verify the copied helper.") }
        try digest.write(to: receipt, options: .withoutOverwriting)
        do { try fm.moveItem(at: staged, to: app) }
        catch { try? fm.removeItem(at: receipt); throw error }
        return true
    }

    func remove() throws {
        if try !exists(directory) { return }
        try checkDirectory()
        if try exists(app) {
            try verifyInstalled()
            try fm.removeItem(at: app)
        }
        if try exists(receipt) {
            guard IconFileAccess.isRegularFile(receipt) else { throw Problem("Unexpected helper receipt.") }
            try fm.removeItem(at: receipt)
        }
    }
}

extension HelperStore {
    // The management process must never try to acquire the foreground
    // command's settings lock. The worker verifies its own access after launch.
    @discardableResult
    func run(_ args: [String]) throws -> Data {
        try verifyInstalled()
        let child = Process()
        child.executableURL = executable
        child.arguments = args
        child.standardInput = FileHandle.nullDevice
        let output = Pipe()
        child.standardOutput = output
        // One reply pipe prevents AppKit diagnostics from filling stderr
        // while the caller waits for a file picker. Never log bookmark data.
        child.standardError = FileHandle.nullDevice
        try child.run()
        let timeout = DispatchWorkItem { if child.isRunning { child.terminate() } }
        defer { timeout.cancel() }
        if args != ["authorize"] {
            DispatchQueue.global().asyncAfter(deadline: .now() + 15, execute: timeout)
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        child.waitUntilExit()
        guard child.terminationReason == .exit else { throw Problem("BadgeFold Helper stopped unexpectedly.") }
        guard child.terminationStatus == 0 else {
            let detail = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw Problem(detail.isEmpty ? "BadgeFold Helper didn’t respond." : detail, code: child.terminationStatus)
        }
        return data
    }

    // Create the bookmark in the process that will reopen it at login.
    func approve() throws -> Data {
        let created = try install()
        do {
            let grant = try run(["authorize"])
            guard !grant.isEmpty else { throw Problem("No file approval was returned.", code: 77) }
            return grant
        } catch {
            if created { try? remove() }
            throw error
        }
    }

    func ownsProcess(_ pid: pid_t) -> Bool {
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return length > 0 && String(cString: buffer) == executable.path
    }
}
