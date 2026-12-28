import Foundation

let version = "0.8.1"

struct Problem: LocalizedError, Equatable {
    let message: String
    let advice: String?
    let code: Int32

    init(_ message: String, _ advice: String? = nil, code: Int32 = 1) {
        (self.message, self.advice, self.code) = (message, advice, code)
    }

    var errorDescription: String? { [message, advice].compactMap { $0 }.joined(separator: " ") }
    static let cancelled = Problem("Cancelled. No settings changed.", code: 130)
}

// nil means the app has not established access yet. Never report a setting we couldn't read.
struct BadgeStatus: Equatable {
    var hidden: Bool? = nil
    var migration = false
    var note: String? = nil
    // Recomputed on each read. Only show names when the user asks to see them.
    var mutedApps: [String] = []
    var manualRestore = false

    static let activitySettings = "System Settings → Privacy & Security → System & App Protection Override"
}

enum ChangeStep: Equatable { case menuAccess, previousAccess, saving, refreshing }

// The window, terminal and tests all use the same two operations. The second parameter
// of setHidden is false for scripts that cannot interact with a macOS file dialog.
struct BadgeFold {
    var read: () throws -> BadgeStatus
    var setHidden: (Bool, Bool, @escaping (ChangeStep) -> Void) throws -> BadgeStatus
}
