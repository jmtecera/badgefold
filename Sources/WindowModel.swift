import Combine
import Foundation

// Reread settings on activation so changes made elsewhere appear without a timer.
@MainActor
final class WindowModel: ObservableObject {
    enum Work: Equatable {
        case reading
        case changing(Bool, ChangeStep?)
    }

    private let tool: BadgeFold
    @Published private(set) var status = BadgeStatus()
    @Published private(set) var work: Work?
    @Published private(set) var issue: String?
    private var failedTarget: Bool?
    private var changeNotice = false
    var whenFinished: (() -> Void)?

    init(_ tool: BadgeFold) { self.tool = tool }

    var isBusy: Bool { work != nil }
    var isChanging: Bool { if case .changing = work { true } else { false } }
    // An in-flight request never counts as a saved change.
    var isOn: Bool { status.hidden == true }
    var canRestore: Bool { !isBusy && (status.hidden != false || status.migration) }

    var activityHelp: String? {
        guard !isBusy, issue == nil, status.hidden != nil, !status.migration else { return nil }
        if !status.mutedApps.isEmpty { return "Show Apps" }
        return status.manualRestore ? "How to Fix" : nil
    }

    var message: String {
        switch work {
        case .reading: return "Checking the menu bar setting…"
        case .changing(_, .menuAccess): return "Click Allow for the selected menu bar settings folder."
        case .changing(_, .previousAccess): return "Click Allow to restore the old Control Center setting."
        case .changing(_, .saving): return "Saving the menu bar setting…"
        case .changing(_, .refreshing): return "Refreshing the menu bar…"
        case .changing(let hidden, nil): return hidden ? "Preparing to hide the badge…" : "Restoring the badge…"
        case nil: break
        }
        if let issue { return issue }
        if let note = status.note { return note }
        if status.migration {
            if status.manualRestore {
                return isOn ? "After updating, turn Live Activity back on in System Settings."
                    : "Turn this on to update, then turn Live Activity back on in System Settings."
            }
            return isOn ? "Finish the update to undo the old settings. The menu bar will briefly refresh."
                : "Turn this on to replace your old setup. macOS may ask for extra approvals."
        }
        if !status.mutedApps.isEmpty {
            let count = status.mutedApps.count == 1 ? "1 app" : "\(status.mutedApps.count) apps"
            if !isOn { return "To restore your settings, turn Live Activity back on for \(count)." }
            return "To hide the small icon, turn on Live Activity for \(count)."
        }
        if status.manualRestore { return "Turn Live Activity back on for apps an older version of BadgeFold muted." }
        if isOn { return "Setting saved. You can close BadgeFold." }
        if status.hidden == nil { return "Click Allow for the selected folder when asked. The menu bar will briefly refresh." }
        return "The badge is set to show. Turning this on briefly refreshes the menu bar."
    }

    // Most people only see the switch. Recovery stays on the same screen.
    var action: String? {
        if isBusy { return nil }
        if issue != nil { return "Try Again" }
        if status.migration && isOn { return "Finish Update" }
        if status.hidden == nil && status.note != nil { return "Restore" }
        return nil
    }

    func recover() {
        guard action != nil else { return }
        if issue != nil {
            if let failedTarget { change(failedTarget) }
            else { refresh() }
        } else { change(isOn) }
    }

    func refresh(onActivation: Bool = false) {
        guard !isBusy else { return }
        work = .reading
        let service = tool
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try service.read() }
            DispatchQueue.main.async {
                // Returning from another app shouldn't dismiss a retry or a notice about
                // a failed menu bar refresh. A changed setting always takes precedence.
                if onActivation, case .success(var current) = result, self.failedTarget != nil || self.changeNotice {
                    if self.changeNotice && current.note == nil { current.note = self.status.note }
                    if current == self.status {
                        self.work = nil
                        return
                    }
                }
                self.finish(result, target: nil)
            }
        }
    }

    func change(_ hidden: Bool) {
        guard !isBusy else { return }
        work = .changing(hidden, nil)
        issue = nil
        let service = tool
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result {
                try service.setHidden(hidden, true) { step in
                    DispatchQueue.main.async { self.work = .changing(hidden, step) }
                }
            }
            // A write might have succeeded before a refresh failed. Never guess that the
            // previous value is still current, even when the user cancelled a later dialog.
            var current: BadgeStatus?
            if case .failure = result { current = try? service.read() }
            let reread = current
            DispatchQueue.main.async { self.finish(result, target: hidden, reread: reread) }
        }
    }

    private func finish(_ result: Result<BadgeStatus, Error>, target: Bool?, reread: BadgeStatus? = nil) {
        switch result {
        case .success(let current):
            status = current
            issue = nil
            failedTarget = nil
            changeNotice = target != nil && current.note != nil
        case .failure(let error):
            changeNotice = false
            status = reread ?? BadgeStatus()
            let cancelled = (error as? Problem)?.code == 130
            if let problem = error as? Problem, problem.advice == "Try again." {
                issue = problem.message
            } else { issue = cancelled ? nil : error.localizedDescription }
            failedTarget = cancelled ? nil : target
        }
        work = nil
        let done = whenFinished
        whenFinished = nil
        done?()
    }
}
