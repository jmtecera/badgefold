import Foundation
import Combine

enum BadgeSetting: String, CaseIterable {
    case count = "Hide blue count"
    case icon = "Hide small icon"
    case keep = "Reapply after unlock"

    var hint: String {
        switch self {
        case .count: return "Mute the blue Live Activity for currently listed apps."
        case .icon: return "Shows your saved preference. Turning this off also stops the login helper."
        case .keep: return "Reapply the small icon preference at login and after unlock."
        }
    }
}

struct Review {
    let title: String
    let message: String
    let button: String
    let arguments: [String]
    // Remove the installed helper before running the arguments.
    var replacesHelper = false
}

@MainActor
final class WindowModel: ObservableObject {
    let tool: BadgeFold
    @Published var review: Review?
    @Published var showingInfo = false
    @Published var showingSwitches = false
    @Published var busy: BadgeSetting?
    @Published var problem: String?
    @Published private var countHidden = false
    @Published private(set) var apps: [String] = []
    @Published private(set) var undo = Undo()
    @Published private(set) var mode = IconMode.off
    @Published private(set) var knownIcon: Bool?
    @Published private(set) var needsUpdate = false

    init(_ tool: BadgeFold) {
        self.tool = tool
        read()
    }

    var canRefresh: Bool { busy == nil && review == nil && problem == nil && !showingInfo }

    // An older helper has to be replaced before it can be resumed.
    var retry: Bool { !needsUpdate && [.needsAccess, .failed, .paused].contains(mode) }

    // Read saved preferences only where already authorized. Don't open a
    // bookmark or launch an approval panel just to display the window.
    func read(checkIcon: Bool = false) {
        guard busy == nil else { return }
        mode = tool.iconMode
        needsUpdate = tool.keeper?.needsUpdate() ?? false
        do {
            undo = try Undo.load(tool.journal)
            if access(tool.activity.file.path, R_OK) == 0 {
                let data = try Activity(tool.activity.read())
                apps = data.apps.keys.sorted()
                countHidden = !apps.isEmpty && Set(apps).isSubset(of: data.hidden)
            } else {
                apps = []
                countHidden = false
            }
            if checkIcon && access(tool.menu.file.path, R_OK) == 0 {
                let menu = try MenuItems(tool.menu.read())
                knownIcon = menu.allowed.map { !$0 }
            }
        } catch { problem = error.localizedDescription }
    }

    func isOn(_ item: BadgeSetting) -> Bool {
        switch item {
        case .count: return countHidden
        case .icon: return knownIcon ?? (undo.icon != nil || mode == .active)
        case .keep: return mode != .off
        }
    }

    // Offer the whole job behind one button until something is hidden
    // or the individual switches are opened.
    var offersSetup: Bool {
        !showingSwitches && !apps.isEmpty && !BadgeSetting.allCases.contains(where: isOn)
    }

    var setupMessage: String {
        let twice = !tool.hasAccess(tool.activity.file) && tool.helperBookmark == nil
        return "This hides the blue count and the small icon, so you won’t see when an app controls your Mac. " +
            "A login helper keeps the icon hidden after unlock. " +
            (twice ? "macOS will ask twice: click Allow both times." : "If macOS asks, click Allow.")
    }

    // The helper hides the icon as well as keeping it hidden. The count and the
    // helper are the only approvals needed, one file each.
    func setUp() {
        guard canRefresh, offersSetup else { return }
        perform(["hide"] + apps + ["--prompt"], .count) { [weak self] in
            self?.perform(["icon", "keep", "--prompt"], .keep)
        }
    }

    // No work is dispatched from the view's body or an implicit toggle binding.
    func change(_ item: BadgeSetting, on: Bool) {
        guard busy == nil else { return }
        showingSwitches = true
        problem = nil
        read()
        guard problem == nil else { return }
        switch item {
        case .count:
            if on && apps.isEmpty {
                problem = "No apps are reporting control activity yet. Refresh when your utilities are running."
                return
            }
            if !on && undo.added.isEmpty {
                request(["show"] + apps, item, title: "Show the blue count?",
                        message: "These apps were muted outside BadgeFold. Enable the Live Activity for the \(apps.count) listed apps?",
                        confirm: true)
            } else {
                request(on ? ["hide"] + apps : ["restore"], item, title: on ? "Hide the blue count?" : "Restore the count?",
                        message: on ? "Mute the Live Activity for the \(apps.count) listed apps. They keep their access." : "Undo the count changes made by BadgeFold.")
            }
        case .icon:
            if !on && undo.icon == nil {
                problem = "This icon setting predates BadgeFold. There’s no saved change to restore."
                return
            }
            request(["icon", on ? "hide" : "restore"], item,
                    title: on ? "Hide the small icon?" : "Restore the icon?",
                    message: on ? "This hides the app control indicator for all apps. Their permissions stay the same." :
                        (mode == .off ? "Restore the previous menu bar setting." : "This stops the login helper and restores the previous icon setting."),
                    confirm: mode != .off && !on)
        case .keep:
            if on { keep() }
            else { perform(["icon", "stop"], item) }
        }
    }

    func restoreCount() {
        guard canRefresh else { return }
        if undo.added.isEmpty {
            problem = "BadgeFold has no saved count settings to restore."
            return
        }
        request(["restore"], .count, title: "Restore count settings?",
                message: "Undo the changes BadgeFold made to the blue count.", confirm: true)
    }

    func keep() {
        guard review == nil && problem == nil && busy == nil else { return }
        showingSwitches = true
        if needsUpdate {
            review = Review(title: "Update the login helper?",
                            message: "This installs the helper made for this version of BadgeFold and keeps your settings. " +
                                "macOS will ask for the Control Center file again: click Allow.",
                            button: "Update", arguments: ["icon", "keep", "--prompt"], replacesHelper: true)
            return
        }
        request(["icon", "keep"], .keep, title: "Reapply after unlock?",
                message: "BadgeFold will install a login helper in your Library to hide the small icon after unlock.", confirm: true)
    }

    private func request(_ args: [String], _ item: BadgeSetting, title: String, message: String, confirm: Bool = false) {
        let icon = item != .count
        let file = icon ? tool.menu.file : tool.activity.file
        let needsGrant = item == .keep ? tool.helperBookmark == nil :
            !tool.hasAccess(file) && !(icon && tool.hasSavedIconAccess)
        if needsGrant {
            let reason = item == .keep ? "It saves access to one Control Center file until you turn this off." :
                "Allow one change to " + (icon ? "the Control Center file." : "the Live Activity settings file.")
            review = Review(title: title, message: message + " " + reason,
                            button: "Review File…",
                            arguments: args + ["--prompt"])
        } else if confirm {
            review = Review(title: title, message: message, button: item == .keep ? "Enable" : "Continue", arguments: args)
        } else { perform(args, item) }
    }

    func approve() {
        guard let step = review else { return }
        review = nil
        let item: BadgeSetting = step.arguments.first == "icon" ? (step.arguments[1] == "keep" ? .keep : .icon) : .count
        guard step.replacesHelper else { return perform(step.arguments, item) }
        // The helper asks for its file from its installed location, so the old one goes first.
        perform(["icon", "stop"], item) { [weak self] in
            self?.perform(step.arguments, item, ifCancelled: "The update needs your approval, so the login helper is off for now. " +
                "Turn on Reapply after unlock to finish.")
        }
    }

    func reload() {
        guard busy == nil else { return }
        problem = nil
        read(checkIcon: true)
        if isOn(.count) { tool.refresh() }
    }

    private func perform(_ arguments: [String], _ item: BadgeSetting, ifCancelled notice: String? = nil,
                         then next: (() -> Void)? = nil) {
        guard busy == nil else { return }
        busy = item
        let service = tool
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try service.run(Command(arguments)) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = nil
                if item != .count { self.knownIcon = nil }
                self.read(checkIcon: item != .count)
                if case .failure(let error) = result {
                    let cancelled = (error as? Problem)?.code == 130
                    if let message = cancelled ? notice : error.localizedDescription { self.problem = message }
                } else { next?() }
            }
        }
    }
}
