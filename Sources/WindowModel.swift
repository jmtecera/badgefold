import Combine
import Foundation

// Closing BadgeFold leaves only a saved preference. The window reads it again when
// it becomes active, so a change from Terminal shows up without a timer or a helper.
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

    var message: String {
        switch work {
        case .reading: return "Checking the menu bar setting…"
        case .changing(_, .menuAccess): return "Click Allow for the selected menu bar settings folder."
        case .changing(_, .previousAccess): return "Click Allow to undo the old BadgeFold changes."
        case .changing(_, .saving): return "Saving the menu bar setting…"
        case .changing(_, .refreshing): return "Refreshing the menu bar…"
        case .changing(let hidden, nil): return hidden ? "Preparing to hide the badge…" : "Restoring the badge…"
        case nil: break
        }
        if let issue { return issue }
        if let note = status.note { return note }
        if status.migration {
            return isOn ? "Finish the update to undo the old settings. The menu bar will briefly refresh."
                : "Turn this on to replace your old setup. macOS may ask for extra approvals."
        }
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
                if onActivation, case .success(let current) = result,
                   current.hidden == self.status.hidden, current.migration == self.status.migration,
                   (self.failedTarget != nil && current == self.status || self.changeNotice && current.note == nil) {
                    self.work = nil
                    return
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
