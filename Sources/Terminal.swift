import Darwin
import Foundation

private var stopping: sig_atomic_t = 0

// Keep formatting outside the menu logic. Terminal strings can contain app names,
// so strip control sequences and measure output in display cells, not bytes.
struct Screen {
    let columns: Int
    let lines: Int
    let color: Bool

    init(columns: Int, lines: Int, color: Bool) {
        self.columns = columns
        self.lines = lines
        self.color = color
    }

    static func current() -> Screen {
        var size = winsize()
        _ = ioctl(STDOUT_FILENO, TIOCGWINSZ, &size)
        return Screen(columns: size.ws_col == 0 ? 80 : Int(size.ws_col),
                      lines: size.ws_row == 0 ? 24 : Int(size.ws_row),
                      color: getenv("NO_COLOR") == nil)
    }

    var topMargin: Int { lines > 10 ? 1 : 0 }

    private func paint(_ text: String, _ code: String) -> String {
        color ? "\u{1b}[\(code)m\(text)\u{1b}[0m" : text
    }

    static func fit(_ text: String, width: Int) -> String {
        guard width > 0 else { return "" }
        let safe = text.components(separatedBy: .controlCharacters).joined(separator: " ")
        var result = ""
        var used = 0
        var lastSize = 0
        for character in safe {
            let size = max(1, character.unicodeScalars.map { Int(wcwidth(wchar_t($0.value))) }.max() ?? 1)
            if used + size > width {
                if used == width { result.removeLast(); used -= lastSize }
                return result + "…" + String(repeating: " ", count: max(0, width - used - 1))
            }
            used += size
            lastSize = size
            result.append(character)
        }
        return result + String(repeating: " ", count: width - used)
    }

    func render(_ menu: Menu) -> String {
        if columns < 30 || lines < 9 { return "Resize terminal, q quits" }
        let width = min(54, columns - 4)
        let blue = "1;38;5;75", orange = "38;5;209", dim = "38;5;245"
        let rule = paint(String(repeating: "─", count: width), dim)
        let heading = menu.heading
        var output = [
            paint("▰", blue) + paint("• ", orange) + paint(heading.label, "1")
                + String(repeating: " ", count: max(1, width - 3 - heading.label.count - heading.detail.count))
                + paint(heading.detail, dim),
            rule
        ]
        let compact = width < 40
        var help: String
        if let step = menu.steps.first {
            output.append(paint("  " + step.title, "1"))
            output.append("  " + Screen.fit(step.detail, width: width - 2))
            output.append("  " + paint(Screen.fit(step.note, width: width - 2), dim))
            if step.needsAccess {
                output.append("  " + Screen.fit(compact ? "Then click Allow." : "macOS will ask next. Click Allow in its dialog.",
                                                width: width - 2))
            }
            help = (step.needsAccess ? "↵ Continue" : "↵ Apply") + "   Esc Back"
        } else {
            let rows = menu.rows
            let limit = min(10, lines - topMargin - 4 - (menu.notice.isEmpty ? 0 : 1))
            let start = min(max(0, menu.cursor - limit + 1), max(0, rows.count - limit))
            let end = min(rows.count, start + limit)
            for i in start..<end {
                let row = rows[i]
                let selected = i == menu.cursor
                let cramped = row.detail.count + row.label.count + 5 > width
                let label = cramped ? (row.shortLabel ?? row.label) : row.label
                let detail = cramped && row.shortLabel == nil && menu.page != .apps ? "" : row.detail
                let left = (selected ? " › " : "   ") + Screen.fit(label, width: width - detail.count - 5)
                let right = " " + detail + " "
                output.append(selected ? paint(left + right, "1;38;5;117;48;5;24")
                                       : left + paint(right, dim))
            }
            switch menu.page {
            case .home: help = compact ? "↑↓ Move  ↵ Pick  q Quit" : "↑↓ Move   ↵ Select   r Reload   q Quit"
            case .helper: help = compact ? "↑↓ Move  ↵ Pick  Esc Back" : "↑↓ Move   ↵ Select   Esc Back"
            case .apps:
                help = compact ? "Space Mark  ↵ OK  Esc Back" : "Space Mark   ↵ Review   Esc Back"
                if menu.readOnlyList { help = "↑↓ Move   Esc Back" }
                if rows.count > limit && !compact { help += "   \(menu.cursor + 1)/\(rows.count)" }
            case .undo: help = compact ? "↑↓ Move  ↵ Undo  Esc Back" : "↑↓ Move   ↵ Undo   Esc Back"
            case .review: help = ""
            }
        }
        output.append(rule)
        if !menu.notice.isEmpty { output.append(paint(Screen.fit(menu.notice, width: width), orange)) }
        output.append(paint(Screen.fit(help, width: width), dim))
        let margin = String(repeating: "\u{1b}[K\r\n", count: topMargin)
        return margin + output.map { "  " + $0 }.joined(separator: "\u{1b}[K\r\n")
    }
}

enum Terminal {
    static var available: Bool {
        isatty(STDIN_FILENO) == 1 && isatty(STDOUT_FILENO) == 1 &&
        ProcessInfo.processInfo.environment["TERM"] != "dumb"
    }

    private static func write(_ text: String) {
        FileHandle.standardOutput.write(Data(text.utf8))
    }

    private static func byte(timeout: Int32) -> UInt8? {
        var fd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        let result = poll(&fd, 1, timeout)
        if result == 0 || (result < 0 && errno == EINTR) { return nil }
        var value: UInt8 = 0
        if result < 0 || Darwin.read(STDIN_FILENO, &value, 1) != 1 { return 4 }
        return value
    }

    private static func key() -> Key? {
        guard let byte = byte(timeout: 200) else { return nil }
        switch byte {
        case 3, 4, 113, 81: return .quit
        case 10, 13: return .enter
        case 107: return .up
        case 106: return .down
        case 112, 80: return .prompt
        case 114, 82: return .reload
        case 32: return .space
        case 27:
            guard let prefix = self.byte(timeout: 55) else { return .back }
            guard prefix == 91 || prefix == 79 else { return .other }
            // Consume the complete sequence so a key suffix can't become a command.
            for _ in 0..<16 {
                guard let code = self.byte(timeout: 55) else { break }
                if code == 65 { return .up }
                if code == 66 { return .down }
                if code >= 64 { break }
            }
            return .other
        default: return .other
        }
    }

    static func run(_ tool: BadgeFold) throws {
        var menu = try Menu(tool)
        _ = setlocale(LC_CTYPE, "")
        var saved = termios()
        guard tcgetattr(STDIN_FILENO, &saved) == 0 else { throw Problem("Can't read terminal settings.") }
        var raw = saved
        raw.c_lflag &= ~tcflag_t(ICANON | ECHO | IEXTEN | ISIG)
        raw.c_iflag &= ~tcflag_t(IXON | ICRNL)
        raw.c_oflag &= ~tcflag_t(OPOST)
        withUnsafeMutableBytes(of: &raw.c_cc) { bytes in
            bytes[Int(VMIN)] = 1
            bytes[Int(VTIME)] = 0
        }
        stopping = 0
        let previous = [SIGINT, SIGTERM, SIGHUP, SIGQUIT].map { sig in
            (sig, signal(sig, { _ in stopping = 1 }))
        }
        defer { for (sig, handler) in previous { signal(sig, handler) } }
        guard tcsetattr(STDIN_FILENO, TCSANOW, &raw) == 0 else { throw Problem("Can't configure the terminal.") }
        defer {
            tcsetattr(STDIN_FILENO, TCSAFLUSH, &saved)
            write("\u{1b}[0m\u{1b}[?25h\u{1b}[?1049l")
        }
        write("\u{1b}[?1049h\u{1b}[?25l")
        var oldFrame = ""
        while stopping == 0 {
            let screen = Screen.current()
            let frame = screen.render(menu)
            if frame != oldFrame {
                write("\u{1b}[H" + frame + "\u{1b}[J")
                oldFrame = frame
            }
            guard let key = key(), stopping == 0 else { continue }
            if key == .quit { break }
            if screen.columns < 30 || screen.lines < 9 { continue }
            if try !menu.handle(key) { break }
        }
    }
}
