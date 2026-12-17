import Foundation

enum Key: Equatable {
    case up, down, enter, space, back, quit, reload, prompt, other
}

struct Menu {
    struct Row {
        let label: String
        let detail: String
        init(_ label: String, _ detail: String = "") {
            self.label = label
            self.detail = detail
        }
    }

    enum Page { case home, apps, undo, review }
    struct Step {
        let args: [String]
        let title: String
        let detail: String
        let needsAccess: Bool
    }

    let tool: BadgeFold
    private(set) var page: Page = .home
    private(set) var cursor = 0
    private(set) var selected: Set<String> = []
    private(set) var notice = ""
    private(set) var steps: [Step] = []
    private var activity: Activity
    private var record: Undo
    private var completed = ""

    init(_ tool: BadgeFold) throws {
        self.tool = tool
        activity = try Activity(tool.activity.read())
        record = try Undo.load(tool.journal)
    }

    private var ids: [String] {
        activity.apps.keys.sorted {
            let a = activity.apps[$0]!, b = activity.apps[$1]!
            return a == b ? $0 < $1 : a.localizedStandardCompare(b) == .orderedAscending
        }
    }
    private var unmuted: [String] { ids.filter { !activity.hidden.contains($0) } }
    private var undoActions: [[String]] {
        var actions: [[String]] = []
        if !record.added.isEmpty { actions.append(["restore"]) }
        if record.icon != nil { actions.append(["icon", "restore"]) }
        return actions
    }

    var readOnlyList: Bool { unmuted.isEmpty }

    var heading: Row {
        switch page {
        case .home: return Row("BadgeFold", ids.isEmpty ? "No apps" : "\(ids.count - unmuted.count)/\(ids.count) muted")
        case .apps: return Row("Apps", readOnlyList ? "All muted" : "\(selected.count) selected")
        case .undo: return Row("Undo", "Saved changes")
        case .review: return Row("BadgeFold", completed.isEmpty ? "Review" : "Step 2 of 2")
        }
    }

    var rows: [Row] {
        switch page {
        case .home:
            let count = unmuted.isEmpty ? Row("Refresh count") : Row("Hide count", "All apps")
            let both = unmuted.isEmpty
                ? Row("Hide small icon", record.icon == nil ? "All apps" : "Requested")
                : Row("Hide both", "Count + icon")
            var list = [count, both, Row(unmuted.isEmpty ? "View apps" : "Choose apps", "›")]
            if !undoActions.isEmpty { list.append(Row("Undo", "›")) }
            return list
        case .apps:
            return ids.map { id in
                let name = activity.apps[id]!
                if activity.hidden.contains(id) { return Row("    " + name, "Muted") }
                return Row((selected.contains(id) ? "[•] " : "[ ] ") + name)
            }
        case .undo:
            var list = undoActions.map { $0.first == "icon" ? Row("Restore small icon") : Row("Restore count", "\(record.added.count) apps") }
            if list.count > 1 { list.append(Row("Restore both")) }
            return list
        case .review: return []
        }
    }

    mutating func reload(_ message: String = "") throws {
        self = try Menu(tool)
        notice = message
    }

    private func step(_ args: [String]) -> Step {
        let icon = args.first == "icon"
        let hide = args[icon ? 1 : 0] == "hide"
        let target = icon ? tool.menu.file : tool.activity.file
        let title = (hide ? "Hide " : "Restore ") + (icon ? "small icon?" : "blue count?")
        let names = hide ? Array(args.dropFirst()) : record.added
        let detail = icon ? "Affects all apps" : names.map { activity.apps[$0] ?? $0 }.joined(separator: ", ")
        return Step(args: args, title: title, detail: detail, needsAccess: !tool.hasAccess(target))
    }

    private mutating func review(_ actions: [[String]]) {
        steps = actions.map { step($0) }
        page = .review
        cursor = 0
    }

    // Each protected step needs a fresh P key. Return never opens a panel,
    // even if access is revoked between reviewing and applying a change.
    private mutating func apply(_ key: Key) throws {
        guard let current = steps.first,
              key == (current.needsAccess ? .prompt : .enter) else { return }
        let args = current.args + (current.needsAccess ? ["--prompt"] : [])
        do {
            let result = try tool.run(Command(args))
            steps.removeFirst()
            if steps.isEmpty {
                try reload(completed + result)
            } else {
                completed = result + " "
                notice = result
            }
        } catch {
            try reload(completed + error.localizedDescription)
        }
    }

    // Return false to leave the alternate screen.
    mutating func handle(_ key: Key) throws -> Bool {
        if key == .quit || (page == .home && key == .back) { return false }
        if key == .reload || key == .back {
            try reload(completed)
            return true
        }
        if page == .review { try apply(key); return true }
        notice = ""
        let n = rows.count
        guard n > 0 else { return true }
        switch key {
        case .down: cursor = (cursor + 1) % n
        case .up: cursor = (cursor + n - 1) % n
        case .space where page == .apps:
            let id = ids[cursor]
            if !activity.hidden.contains(id) {
                if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
            }
        case .enter:
            switch page {
            case .home:
                switch cursor {
                case 0:
                    if ids.isEmpty { try reload("No apps to mute.") }
                    else if unmuted.isEmpty {
                        tool.refresh()
                        try reload("Refresh requested.")
                    } else { review([["hide"] + unmuted]) }
                case 1:
                    review((unmuted.isEmpty ? [] : [["hide"] + unmuted]) + [["icon", "hide"]])
                case 2:
                    if ids.isEmpty { notice = "No apps listed." }
                    else { page = .apps; cursor = 0 }
                default: page = .undo; cursor = 0
                }
            case .apps:
                if !selected.isEmpty { review([["hide"] + selected.sorted()]) }
                else { notice = unmuted.isEmpty ? "All apps are muted." : "Select apps with Space." }
            case .undo:
                let actions = undoActions
                review(cursor < actions.count ? [actions[cursor]] : actions)
            case .review: break
            }
        default: break
        }
        return true
    }
}
