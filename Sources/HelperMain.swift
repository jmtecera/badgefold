#if BADGEFOLD_HELPER
import AppKit
import Foundation
import ServiceManagement

// Only this fixed-location app talks to Service Management. Its parent CLI
// may disappear during an upgrade without invalidating the login item.
@main
struct HelperMain {
    static let service = SMAppService.agent(plistName: HelperStore.label + ".plist")
    static let approval = Problem("Allow BadgeFold Helper under General → Login Items, then retry.", code: 77)

    static func unregister() throws {
        let state = service.status
        if state == .notRegistered { return }
        guard state != .notFound else { throw Problem("macOS couldn’t locate BadgeFold Helper in Login Items.") }
        let done = DispatchSemaphore(value: 0)
        var failure: Error?
        service.unregister { error in
            failure = error
            done.signal()
        }
        guard done.wait(timeout: .now() + 8) == .success else {
            throw Problem("Timed out while stopping BadgeFold Helper. Retry icon stop.")
        }
        if let failure { throw Problem("Couldn’t stop BadgeFold Helper. \(failure.localizedDescription)") }
    }

    static func register() throws {
        let state = service.status
        guard state != .requiresApproval else { throw approval }
        // A failed or expired session can leave a loaded but idle job.
        if state == .enabled {
            try unregister()
            Thread.sleep(forTimeInterval: 0.3)
        }
        guard service.status != .requiresApproval else { throw approval }
        do { try service.register() }
        catch {
            if service.status == .requiresApproval { throw approval }
            let e = error as NSError
            throw Problem("macOS couldn’t register BadgeFold Helper (\(e.domain) \(e.code)). Check Login Items and retry.")
        }
        guard service.status == .enabled else { throw approval }
    }

    @MainActor static func main() {
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            if args == ["--version"] { print(HelperStore.revision); return }
            guard getuid() != 0, #available(macOS 27.3, *) else { throw Problem("Run as a user on macOS 27.3 or later.") }
            let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
            let directory = library.appendingPathComponent("Application Support/BadgeFold")
            let store = HelperStore(directory: directory, payload: Bundle.main.bundleURL)
            guard Bundle.main.bundleURL.standardizedFileURL.path == store.app.path else {
                throw Problem("Enable the helper with badgefold icon keep.", code: 64)
            }
            try store.verifyInstalled()
            let cc = library.appendingPathComponent("Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist")
            let menu = Preference(file: cc, domain: cc.deletingPathExtension().path, key: trackedKey)
            let keeper = IconKeeper(file: store.state, install: { _ in throw Problem("Use badgefold icon keep.") },
                                    uninstall: unregister)
            let tool = BadgeFold(activity: menu, menu: menu, journal: directory.appendingPathComponent("restore.json"),
                                 authorize: { _,_ in throw Problem("No background permission requests.") },
                                 refresh: {}, keeper: keeper)
            switch args {
            case ["icon", "watch"]:
                guard getppid() == 1, ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == HelperStore.label,
                      let session = try IconSession.load(store.state) else { return }
                IconMonitor(tool: tool, id: session.id).run()
            case ["icon", "stop"]:
                // Allow recovery even after the main app has been uninstalled.
                try tool.locked(wait: true) {
                    let legacy = IconLoginItem(legacyPlist: library.appendingPathComponent("LaunchAgents/\(IconLoginItem.legacyLabel).plist"))
                    try IconKeeper.stopBoth(current: {
                        try keeper.stop()
                        try store.remove()
                    }, previous: { try legacy.retire(directory.appendingPathComponent("icon-keep.json")) })
                }
            case ["unregister"]:
                try unregister()
            case ["authorize"]:
                // Only a foreground, user-confirmed keep request calls this.
                // The stable app must create its own scoped bookmark.
                guard isatty(STDOUT_FILENO) == 0, let grant = try Consent.authorize(cc, action: "Keep Icon Hidden") else {
                    throw Problem("Use badgefold icon keep --prompt.", code: 64)
                }
                defer { grant.stopAccessingSecurityScopedResource() }
                FileHandle.standardOutput.write(try IconFileAccess.create(for: grant))
            default:
                guard args.count == 2, args[0] == "register",
                      let record = try IconSession.load(store.state), record.mode == .starting,
                      record.id == UUID(uuidString: args[1]) else {
                    throw Problem("Missing helper opt-in. Use badgefold icon keep.", code: 64)
                }
                try register()
            }
        } catch {
            let isRequest = ["authorize", "register", "unregister"].contains(CommandLine.arguments.dropFirst().first ?? "")
            let reply = isRequest ? FileHandle.standardOutput : FileHandle.standardError
            reply.write(Data((error.localizedDescription + "\n").utf8))
            exit((error as? Problem)?.code ?? 1)
        }
    }
}
#endif
