import AppKit
import Darwin
import Foundation

#if !TESTING
@main
struct Main {
    @MainActor static func main() {
        do {
            let args = Array(CommandLine.arguments.dropFirst())
            let fromFinder = getppid() == 1 && Bundle.main.bundleURL.pathExtension == "app"
            let launch = try Launch(args, fromFinder: fromFinder)
            if case let .command(command) = launch {
                if command.action == .version { print(version); return }
                if command.action == .help { print(usage); return }
            }
            guard getuid() != 0 else { throw Problem("Run badgefold without sudo.") }
            guard #available(macOS 27.3, *) else {
                throw Problem("BadgeFold needs macOS 27.3 or later.", "Update under System Settings > General > Software Update.")
            }
            // Ask Launch Services to focus an existing window or launch the app.
            // A shell command should return immediately and leave Terminal usable.
            if case .window = launch, !fromFinder, let binary = Bundle.main.executableURL,
               let bundle = Launch.application(for: binary) {
                guard NSWorkspace.shared.open(bundle) else {
                    throw Problem("Couldn't open the window.", "Use the menu instead: badgefold --tui")
                }
                if Terminal.available { print("BadgeFold opened.") }
                return
            }
            let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
            let engine = Engine(library: library, request: Consent.request, refresh: Refresh.menuBar)
            switch launch {
            case .window: BadgeFoldWindow.open(engine.tool)
            case .terminal: try Terminal.run(engine.tool)
            case .command(let command): print(try command.run(engine.tool, apps: engine.legacy.appList))
            }
        } catch {
            FileHandle.standardError.write(Data("badgefold: \(error.localizedDescription)\n".utf8))
            exit((error as? Problem)?.code ?? 1)
        }
    }
}
#endif
