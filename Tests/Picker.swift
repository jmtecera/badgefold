import AppKit

// Run on a Mac with a GUI. This test never grants access or edits actual preferences.
@main
struct PickerSmoke {
    @MainActor static func main() throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent("Preferences", isDirectory: true)
        let count = folder.appendingPathComponent("com.apple.universalaccess.plist")
        let icon = folder.appendingPathComponent("group.com.apple.controlcenter.plist")
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        for target in [count, icon] {
            try pack(["fixture": true]).write(to: target)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        for (target, action) in [(count, "Hide Count"), (icon, "Keep Icon Hidden")] {
            let panel = Consent.panel(for: target, action: action)
            panel.message = "BadgeFold is testing a temporary file. This window closes automatically."
            var matched = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                matched = panel.isVisible && !panel.canChooseDirectories && panel.canChooseFiles &&
                    !panel.allowsMultipleSelection && panel.urls.count == 1 &&
                    panel.urls.first?.standardizedFileURL.path == target.standardizedFileURL.path
                panel.cancel(nil)
            }
            guard panel.runModal() == .cancel && matched else {
                throw Problem("Unexpected initial selection for " + target.lastPathComponent)
            }
            print("PASS preselected " + target.lastPathComponent)
        }
    }
}
