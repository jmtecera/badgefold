import Foundation

// Only the routing, commands and terminal are real. No desktop, settings
// files, app launches, or access to a user's account are required.
@main
struct TerminalHarness {
    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit((error as? Problem)?.code ?? 1)
        }
    }

    static func run() throws {
        let env = ProcessInfo.processInfo.environment
        let desktop = env["SSH_CONNECTION"] == nil && env["SSH_TTY"] == nil
        let mode = env["BADGEFOLD_FIXTURE"]
        var state = BadgeStatus(migration: mode == "upgrade")
        var reads = 0
        let tool = BadgeFold(read: {
            reads += 1
            if mode == "error" && reads > 1 { throw Problem("Cannot read test settings.") }
            return state
        }, setHidden: { hide, prompt, progress in
            if state.hidden == nil {
                guard prompt else { throw Problem("A local approval is needed.", code: 77) }
                progress(.menuAccess)
                if mode == "cancel" { throw Problem.cancelled }
                if state.migration { progress(.previousAccess) }
            }
            progress(.saving)
            if hide && state.hidden != true { progress(.refreshing) }
            state = BadgeStatus(hidden: hide)
            return state
        })
        switch try Launch(Array(CommandLine.arguments.dropFirst()), desktop: desktop) {
        case .terminal: try Terminal.run(tool, desktop: desktop)
        case .command(let command): print(try command.run(tool) { "Sample  [example.app]" })
        case .window: print("GUI selected")
        }
    }
}
