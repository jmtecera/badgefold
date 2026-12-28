import AppKit
import Darwin

// A Live Activity already drawn by macOS may stay until the menu bar is recreated.
// Refresh only the current user's two system UI processes. Control Center shares
// the connection used for the volume and brightness overlays.
enum Refresh {
    enum Component: String, CaseIterable {
        case menu = "MenuBarAgent"
        case controls = "ControlCenter"

        var identifier: String { self == .menu ? "com.apple.MenuBarAgent" : "com.apple.controlcenter" }
        var path: String { "/System/Library/CoreServices/\(rawValue).app/Contents/MacOS/\(rawValue)" }
    }

    static func menuBar() -> Bool {
        refresh { component in
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: component.identifier)
            let matches = apps.filter { $0.executableURL?.path == component.path && !$0.isTerminated }
            guard matches.count == 1, let app = matches.first else { return false }
            let pid = app.processIdentifier
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
                  info.pbi_uid == getuid(), proc_pidpath(pid, &path, UInt32(path.count)) > 0,
                  String(cString: path) == component.path else { return false }
            return kill(pid, SIGTERM) == 0
        }
    }

    static func refresh(_ terminate: (Component) -> Bool) -> Bool {
        terminate(.menu) && terminate(.controls)
    }
}
