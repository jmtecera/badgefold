import AppKit

// Run on a Mac with a GUI. This test never grants access or edits actual preferences.
@main
struct PickerSmoke {
    @MainActor static func main() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent("Preferences", isDirectory: true)
        let file = folder.appendingPathComponent("com.apple.universalaccess.plist")
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        for target in [file, folder.appendingPathComponent("another.plist")] {
            try pack(["fixture": true]).write(to: target)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        for (target, isFolder) in [(file, false), (folder, true)] {
            let panel = Consent.panel(for: target, folder: isFolder, action: "Preview")
            panel.message = "BadgeFold is testing a temporary folder. This window closes automatically."
            var matched = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                let picked = panel.urls.first ?? (isFolder ? panel.directoryURL : nil)
                matched = panel.isVisible && panel.canChooseDirectories == isFolder &&
                    panel.canChooseFiles != isFolder &&
                    picked?.standardizedFileURL.path == target.standardizedFileURL.path
                panel.cancel(nil)
            }
            guard panel.runModal() == .cancel && matched else {
                throw Problem("Unexpected initial selection for " + target.lastPathComponent)
            }
            print("PASS preselected " + target.lastPathComponent)
        }
    }
}
