import Darwin
import Foundation

private var stopping: sig_atomic_t = 0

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

    static func run(_ tool: BadgeFold, desktop: Bool = Launch.hasDesktop) throws {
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
        var notice = ""
        while stopping == 0 {
            let state = try tool.read()
            let message = (notice.isEmpty ? state.report : notice).replacingOccurrences(of: "\n", with: "\r\n")
            let title = getenv("NO_COLOR") == nil ? "\u{1b}[1;36mBadgeFold\u{1b}[0m" : "BadgeFold"
            write("\u{1b}[H\(title)\r\n\r\n\(message)\r\n\r\nH Hide    S Show    R Refresh    Q Quit\u{1b}[J")
            var input: UInt8?
            while input == nil && stopping == 0 { input = byte(timeout: 200) }
            guard let input, stopping == 0 else { break }
            notice = ""
            switch input {
            case 3, 4, 27, 81, 113: return
            case 72, 104, 83, 115:
                do {
                    let result = try tool.setHidden(input == 72 || input == 104, desktop) { step in
                        let text: String
                        switch step {
                        case .menuAccess: text = "Click Allow for the selected menu bar settings folder."
                        case .previousAccess: text = "Click Allow to undo the previous Control Center setting."
                        case .saving: text = "Saving…"
                        case .refreshing: text = "Refreshing the menu bar…"
                        }
                        write("\u{1b}[H\(title)\r\n\r\n\(text)\u{1b}[J")
                    }
                    notice = result.report
                } catch { notice = error.localizedDescription }
            default: break
            }
        }
    }
}
