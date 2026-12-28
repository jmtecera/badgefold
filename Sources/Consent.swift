import AppKit

// Offer the menu bar folder or, on upgrade, the Control Center file. AppKit keeps a weak
// delegate reference, so the request owns the filter for the life of the sheet.
@MainActor
final class Consent: NSObject, NSOpenSavePanelDelegate {
    let panel = NSOpenPanel()
    let target: URL
    let directory: Bool

    init(_ target: URL, directory: Bool) {
        self.target = target.standardizedFileURL
        self.directory = directory
        super.init()
        panel.delegate = self
        panel.title = "BadgeFold"
        panel.prompt = "Allow"
        panel.message = directory
            ? "Allow BadgeFold to change the badge in your menu bar. The Preferences folder is already selected."
            : "Allow BadgeFold to restore the small icon setting changed by an earlier version. The Control Center file is already selected."
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.canChooseDirectories = directory
        panel.canChooseFiles = !directory
        panel.showsHiddenFiles = true
        panel.directoryURL = target
    }

    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return path == target.path || target.path.hasPrefix(path + "/")
    }

    func panel(_ sender: Any, validate url: URL) throws {
        // The panel can select a protected file before our process is allowed
        // to stat it. Validate the actual item after starting its security scope.
        guard url.isFileURL, url.standardizedFileURL.path == target.path else {
            throw Problem("Choose the item BadgeFold selected.", code: 77)
        }
    }

    nonisolated static func validate(_ url: URL, matches target: URL, directory: Bool) throws {
        var info = stat()
        let path = target.standardizedFileURL.path
        guard url.isFileURL, url.standardizedFileURL.path == path,
              target.resolvingSymlinksInPath().path == path,
              lstat(path, &info) == 0, info.st_uid == getuid(),
              (info.st_mode & S_IFMT) == (directory ? S_IFDIR : S_IFREG),
              directory || info.st_nlink == 1 else {
            throw Problem("Choose the item BadgeFold selected.", "Cancel and try again to return to it.", code: 77)
        }
    }

    private func selection(_ response: NSApplication.ModalResponse) throws -> URL {
        guard response == .OK, let selected = panel.url else { throw Problem.cancelled }
        try panel(panel, validate: selected)
        return selected
    }

    // Terminal requests run their own modal loop. The app's engine runs off the main
    // thread and waits for a sheet while the rest of AppKit continues to handle events.
    nonisolated static func request(_ url: URL, _ directory: Bool) throws -> URL {
        if Thread.isMainThread {
            return try MainActor.assumeIsolated {
                let app = NSApplication.shared
                if app.activationPolicy() != .regular { app.setActivationPolicy(.accessory) }
                app.activate()
                let request = Consent(url, directory: directory)
                return try request.selection(request.panel.runModal())
            }
        }
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var response: Result<URL, Error> = .failure(Problem.cancelled)
        DispatchQueue.main.async {
            // The app can lose key status while we check the saved bookmark.
            let owner = NSApp.windows.first { $0.isVisible && $0.delegate === NSApp.delegate }
            guard let window = owner ?? NSApp.mainWindow ?? NSApp.keyWindow, window.isVisible else { done.signal(); return }
            let request = Consent(url, directory: directory)
            #if TESTING
            request.panel.alphaValue = 0
            #endif
            request.panel.beginSheetModal(for: window) { result in
                response = Result { try request.selection(result) }
                done.signal()
            }
        }
        done.wait()
        return try response.get()
    }
}
