import CoreGraphics
import Darwin
import Foundation

let usage = """
BadgeFold \(version)

  badgefold             Open the Mac window
  badgefold hide        Hide the app control badge
  badgefold show        Restore the badge
  badgefold status      Check the saved menu bar setting
  badgefold apps        List apps and mark those with Live Activity off
  badgefold --tui       Open the terminal menu

Your apps keep their permissions. You lose the warning when an app controls your Mac.
Hiding the badge briefly refreshes the menu bar. No background app stays running.

Add --dry-run to preview hide or show. Use --prompt to allow a local permission
dialog in a script. Before uninstalling, run badgefold show.
"""

extension BadgeStatus {
    var report: String {
        var lines: [String] = []
        switch hidden {
        case true: lines.append("Hide App Control Badge is on.")
        case false: lines.append("Hide App Control Badge is off.")
        case nil: lines.append("The menu bar setting hasn’t been checked. Open BadgeFold to allow access.")
        }
        if migration { lines.append("The next change will finish the upgrade from an earlier BadgeFold.") }
        if let note { lines.append(note) }
        if manualRestore { lines.append("Turn Live Activity back on for apps muted by an earlier BadgeFold.") }
        if !mutedApps.isEmpty { lines.append("Run badgefold apps to see which apps have Live Activity off.") }
        if manualRestore || !mutedApps.isEmpty {
            lines.append("In \(Self.activitySettings), click ⓘ beside each affected app and turn on Live Activity.")
        }
        return lines.joined(separator: "\n")
    }
}

struct Command {
    enum Action: Equatable { case status, apps, set(Bool), version, help }
    let action: Action
    let dry: Bool
    var prompt: Bool

    init(_ arguments: [String]) throws {
        dry = arguments.contains("--dry-run")
        prompt = arguments.contains("--prompt")
        let words = arguments.filter { $0 != "--dry-run" && $0 != "--prompt" }
        switch words {
        case [], ["status"], ["check"]: action = .status
        case ["apps"]: action = .apps
        case ["--version"], ["-V"], ["version"]: action = .version
        case ["--help"], ["-h"], ["help"]: action = .help
        case ["hide"], ["keep"], ["hide", "all"], ["hide", "badge"]: action = .set(true)
        case ["show"], ["show", "all"], ["show", "badge"]: action = .set(false)
        default:
            throw Problem("BadgeFold now changes one menu bar setting for all apps.", "Use badgefold hide, show or status.", code: 64)
        }
        if dry || prompt {
            guard case .set = action, arguments.count == words.count + 1 else {
                throw Problem("Use either --prompt or --dry-run with hide or show.", code: 64)
            }
        }
    }

    func run(_ tool: BadgeFold, apps: () throws -> String) throws -> String {
        switch action {
        case .help: return usage
        case .version: return version
        case .status: return try tool.read().report
        case .apps: return try apps()
        case .set(let hide):
            if dry {
                let state = try tool.read()
                if state.hidden == hide && !state.migration { return "The setting already matches. Nothing would change." }
                var text = hide ? "Would hide the badge and refresh the menu bar." : "Would restore the badge."
                if state.hidden == nil { text += " macOS would ask for the menu bar settings folder." }
                if state.migration { text += " Earlier BadgeFold icon settings would be restored. Additional approvals may be needed." }
                if state.manualRestore { text += " You’ll need to turn Live Activity back on yourself in System Settings." }
                return text
            }
            return try tool.setHidden(hide, prompt) { _ in }.report
        }
    }
}

// Choose the interface before touching preferences or starting AppKit.
enum Launch {
    case terminal, window, command(Command)

    // Homebrew and make install both expose the executable through a symlink.
    // In that case Bundle.main points at bin, not the containing application.
    static func application(for executable: URL) -> URL? {
        let binary = executable.resolvingSymlinksInPath()
        let app = binary.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard app.pathExtension == "app", Bundle(url: app)?.executableURL?.path == binary.path else { return nil }
        return app
    }

    // Someone who is signed in at this Mac, not over SSH, can see a window or a macOS dialog.
    static var hasDesktop: Bool {
        let variables = ProcessInfo.processInfo.environment
        guard variables["SSH_CONNECTION"] == nil, variables["SSH_TTY"] == nil else { return false }
        return (CGSessionCopyCurrentDictionary() as? [String: Any])?["kCGSSessionOnConsoleKey"] as? Bool == true
    }

    // A shell gives every typed command a process group of its own. The commands in a script share
    // the group of the script, and in a pipe either end isn't a terminal.
    static var isTyped: Bool {
        Terminal.available && getpgrp() == getpid() && tcgetpgrp(STDIN_FILENO) == getpgrp() && getsid(0) != getpid()
    }

    init(_ args: [String], fromFinder: Bool = false, interactive: Bool = Terminal.available,
         typed: @autoclosure () -> Bool = Launch.isTyped, desktop: @autoclosure () -> Bool = Launch.hasDesktop) throws {
        switch args {
        case ["--gui"]:
            self = .window
        case ["--tui"]:
            guard interactive else { throw Problem("The menu needs a terminal.", "For a quick answer: badgefold status", code: 64) }
            self = .terminal
        case [] where fromFinder:
            self = .window
        case _ where fromFinder && args.count == 1 && args[0].hasPrefix("-psn_"):
            self = .window
        case [] where typed():
            self = desktop() ? .window : .terminal
        default:
            var command = try Command(args)
            guard !command.prompt || desktop() else {
                throw Problem("Opening macOS dialogs requires a local desktop.", "Run this command in Terminal on the Mac.", code: 77)
            }
            // Someone who types a change expects macOS to ask. A script has to say so.
            if case .set = command.action, !command.dry && !command.prompt {
                command.prompt = typed() && desktop()
            }
            self = .command(command)
        }
    }
}
