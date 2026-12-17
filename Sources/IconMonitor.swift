import AppKit
import Darwin
import Foundation

enum IconCheck {
    case repair, reapply

    // Both agents can relaunch during ordinary use, without a new session.
    static func onLaunch(of bundleID: String?) -> Self? {
        guard bundleID == iconID || bundleID == "com.apple.MenuBarAgent" else { return nil }
        return .repair
    }

    func visibilityChanges(from allowed: Bool?) -> [Bool] {
        switch self {
        case .repair:
            // Never opt the icon back in, even when the whole entry disappeared.
            return allowed == false ? [] : [false]
        case .reapply:
            // After login or unlock the menu extra can be visible even
            // though the saved setting is false. Force a transition then.
            return allowed == true ? [false] : [true, false]
        }
    }
}

// All callbacks run on the main run loop. A burst of wake/unlock events
// gets one delayed refresh, after macOS has recreated its menu extra.
final class IconMonitor {
    private let tool: BadgeFold
    private let id: UUID
    private var pending: DispatchWorkItem?
    private var nextCheck: IconCheck = .repair
    private var locked = false
    private var retryCount = 0
    private var watching: DispatchSourceFileSystemObject?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var running = true

    init(tool: BadgeFold, id: UUID) {
        self.tool = tool
        self.id = id
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ handler: @escaping (Notification) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main, using: handler)
        observers.append((center,token))
    }

    func run() {
        guard let keeper = tool.keeper, let state = try? IconSession.load(keeper.file), state.id == id else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        let system = DistributedNotificationCenter.default()
        observe(system, .init("com.apple.screenIsLocked")) { [weak self] _ in self?.locked = true }
        observe(system, .init("com.apple.screenIsUnlocked")) { [weak self] _ in
            self?.locked = false
            self?.schedule(.reapply)
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            observe(workspace, name) { [weak self] _ in self?.schedule(.reapply) }
        }
        observe(workspace, NSWorkspace.didLaunchApplicationNotification) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let check = IconCheck.onLaunch(of: app.bundleIdentifier) else { return }
            self?.schedule(check)
        }

        // A fallback read catches missed filesystem notifications. Only
        // write when the stored preference actually needs to change.
        let check = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.schedule(.repair) }
        check.tolerance = 10
        RunLoop.current.add(check, forMode: .common)
        schedule(.reapply)
        CFRunLoopRun()
        check.invalidate()
        pending?.cancel()
        watching?.cancel()
        for (center, token) in observers { center.removeObserver(token) }
    }

    private func watchFile() {
        guard watching == nil else { return }
        let grant = tool.savedIconAccess()
        defer { grant?.url.stopAccessingSecurityScopedResource() }
        guard tool.hasAccess(tool.menu.file) else { return }
        let descriptor = open(tool.menu.file.path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
            eventMask: [.write, .delete, .rename, .revoke, .link], queue: .main)
        source.setCancelHandler { close(descriptor) }
        source.setEventHandler { [weak self] in
            guard let self, self.watching?.handle == descriptor else { return }
            // The descriptor may refer to the previous inode. Bind to the
            // approved file again after the coalesced preference check.
            self.watching?.cancel()
            self.watching = nil
            self.schedule(.repair)
        }
        watching = source
        source.resume()
    }

    private func schedule(_ check: IconCheck) {
        guard running else { return }
        if check == .reapply { nextCheck = .reapply }
        else if pending != nil { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.checkSetting() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (nextCheck == .reapply ? 0.8 : 0.4), execute: work)
    }

    private func stop() {
        running = false
        CFRunLoopStop(CFRunLoopGetMain())
    }

    private func checkSetting() {
        pending = nil
        guard running else { return }
        // A lost distributed unlock notification must not leave the worker idle.
        // Use the session hint when available, including on the fallback timer.
        if let state = CGSessionCopyCurrentDictionary() as? [String: Any] {
            let screenLocked = state["CGSSessionScreenIsLocked"] as? Bool ?? false
            if locked && !screenLocked { nextCheck = .reapply }
            locked = screenLocked
        }
        guard !locked else { return }
        do {
            let result = try tool.reconcileIcon(session: id, check: nextCheck)
            switch result {
            case .active:
                retryCount = 0
                nextCheck = .repair
                watchFile()
            case .needsAccess, .off:
                stop()
            case .failed:
                // A transient read or write failure shouldn't lose a wake refresh.
                if retryCount < 3 {
                    retryCount += 1
                    schedule(nextCheck)
                } else {
                    // Don't carry a stale wake refresh into later routine checks.
                    nextCheck = .repair
                    watching?.cancel()
                    watching = nil
                }
            default: stop()
            }
        } catch let error as Problem where error.code == 75 {
            schedule(nextCheck)
        } catch {
            stop()
        }
    }
}
