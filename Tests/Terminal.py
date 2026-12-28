"""Exercise the real keyboard menu and local/SSH routing with in-memory settings."""
import os
import pty
import select
import signal
import subprocess
import sys
import termios
import time

binary = os.path.abspath(sys.argv[1])
footer = b"Q Quit\033[J"
on = b"Hide App Control Badge is on."
off = b"Hide App Control Badge is off."


def environment(**options):
    env = dict(os.environ, TERM="xterm-256color")
    for name in ("SSH_CONNECTION", "SSH_TTY", "NO_COLOR", "BADGEFOLD_FIXTURE"):
        env.pop(name, None)
    return dict(env, **options)


def wait_for(fd, marker):
    data = bytearray()
    deadline = time.monotonic() + 5
    while marker not in data:
        ready, _, _ = select.select([fd], [], [], max(0, deadline - time.monotonic()))
        if not ready:
            raise AssertionError(f"Timed out waiting for {marker!r} in {data!r}")
        chunk = os.read(fd, 8192)
        if not chunk:
            raise AssertionError(f"PTY closed before {marker!r} in {data!r}")
        data.extend(chunk)
    return bytes(data)


def menu(stop, mode="normal", color=True):
    master, slave = pty.openpty()
    saved = termios.tcgetattr(slave)
    env = environment(BADGEFOLD_FIXTURE=mode)
    if not color:
        env["NO_COLOR"] = "1"
    proc = subprocess.Popen([binary, "--tui"], stdin=slave, stdout=slave, stderr=slave, env=env)

    def key(value):
        os.write(master, value)
        return wait_for(master, footer)

    try:
        first = wait_for(master, footer)
        assert b"\033[?1049h\033[?25l" in first and b"BadgeFold" in first
        assert b"H Hide" in first and b"S Show" in first and b"checked" in first
        assert (b"\033[1;36m" in first) == color
        assert not termios.tcgetattr(slave)[3] & (termios.ECHO | termios.ICANON)
        if mode == "error":
            os.write(master, b"r")
        else:
            assert b"Saving" not in key(b"\r")  # Return mustn't trigger an unintentional change.
            hide = key(b"h")
            assert hide.count(b"Click Allow for the selected menu bar settings folder.") == 1
            if mode == "cancel":
                assert b"Cancelled" in hide and b"Saving" not in hide and b"checked" in key(b"r")
            else:
                assert on in hide and b"Saving" in hide and b"Refreshing" in hide
                assert hide.count(b"Click Allow to undo") == (1 if mode == "upgrade" else 0)
                assert on in key(b"R")
                show = key(b"S")
                assert off in show and b"Allow" not in show
                assert b"Allow" not in key(b"H") and off in key(b"s")
            if isinstance(stop, bytes):
                os.write(master, stop)
            else:
                proc.send_signal(stop)
        wait_for(master, b"\033[?25h\033[?1049l")
        assert proc.wait(timeout=3) == (1 if mode == "error" else 0)
        assert termios.tcgetattr(slave) == saved, "Terminal settings did not recover"
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        os.close(master)
        os.close(slave)


# A real foreground interactive shell, unlike a process with just a PTY,
# gives the command its own process group. No real window is created.
def typed(remote):
    env = environment(BADGEFOLD_TEST=binary)
    if remote:
        env["SSH_CONNECTION"] = "fixture"
    pid, fd = pty.fork()
    if pid == 0:
        os.execve("/bin/zsh", ["zsh", "-fi"], env)
    try:
        os.write(fd, b'"$BADGEFOLD_TEST"\r')
        if remote:
            wait_for(fd, footer)
            os.write(fd, b"h")
            result = wait_for(fd, footer)
            assert b"local approval is needed" in result and b"Click Allow" not in result
            os.write(fd, b"q")
            wait_for(fd, b"\033[?1049l")
        else:
            wait_for(fd, b"GUI selected")
        os.write(fd, b'"$BADGEFOLD_TEST" hide; exit\r')
        wait_for(fd, b"local approval is needed" if remote else on)
    finally:
        os.close(fd)
        os.waitpid(pid, 0)


def piped(*args, expected=0, **options):
    result = subprocess.run([binary, *args], capture_output=True, input=b"h\n", timeout=4, env=environment(**options))
    assert result.returncode == expected, (args, result)
    assert b"\x1b" not in result.stdout
    if expected:
        assert result.stderr and not result.stdout
    return result.stdout


typed(False)
typed(True)
print("PASS a typed command opens the window locally, with automatic prompts only on local changes")
print("PASS an SSH shell opens the menu and never requests desktop approval")

for stop, mode in [(b"q", "normal"), (b"\x03", "upgrade"), (b"\x1b", "cancel"),
                   (b"\x04", "normal"), (signal.SIGTERM, "normal"), (signal.SIGINT, "normal"), (None, "error")]:
    menu(stop, mode, color=mode == "normal")
    print("PASS PTY interaction and restoration on", repr(stop), mode)

status = piped("status")
assert b"checked" in status and piped() == status and piped("check") == status
assert b"Sample  [example.app]" in piped("apps")
assert piped("--gui").strip() == b"GUI selected"
assert b"badgefold --tui" in piped("--help")
print("PASS piped input is read-only and explicit commands select the intended interface")

piped("hide", expected=77)
piped("show", expected=77)
assert on in piped("hide", "--prompt") and off in piped("show", "--prompt")
piped("hide", "--prompt", expected=130, BADGEFOLD_FIXTURE="cancel")
for remote in ("SSH_TTY", "SSH_CONNECTION"):
    piped("hide", "--prompt", expected=77, **{remote: "fixture"})
assert b"menu bar settings folder" in piped("hide", "--dry-run")
assert b"Additional approvals" in piped("show", "--dry-run", BADGEFOLD_FIXTURE="upgrade")
print("PASS script approvals are explicit, cancellable, and local only")

for args in ("--tui", "--gui --tui", "--gui hide", "hide --full-disk-access", "show test.app",
             "hide icon", "hide blue", "icon stop", "icon watch", "keep count", "stop", "restore",
             "hide --dry-run --prompt", "hide --prompt --prompt", "status --prompt", "show -psn_typo"):
    piped(*args.split(), expected=64)
print("PASS old per-app, helper and partial commands cannot become whole-badge changes")
