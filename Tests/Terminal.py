"""Drive the executable through a real PTY. Navigation only, no grants or changes."""
import fcntl
import os
import pty
import select
import signal
import struct
import subprocess
import sys
import termios
import time

binary = sys.argv[1]


def size(fd, rows, cols):
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))


def wait_for(fd, marker):
    data = bytearray()
    deadline = time.monotonic() + 5
    while marker not in data:
        ready, _, _ = select.select([fd], [], [], max(0, deadline - time.monotonic()))
        if not ready:
            raise AssertionError(f"Timed out waiting for {marker!r}")
        data.extend(os.read(fd, 8192))
    return bytes(data)


def run(stop, color, *args):
    master, slave = pty.openpty()
    saved = termios.tcgetattr(slave)
    size(slave, 24, 72)
    env = dict(os.environ, TERM="xterm-256color")
    if color:
        env.pop("NO_COLOR", None)
    else:
        env["NO_COLOR"] = "1"
    proc = subprocess.Popen([binary, *args], stdin=slave, stdout=slave, stderr=slave, env=env)
    try:
        first = wait_for(master, b"Reload")
        assert b"\033[?1049h" in first and b"BadgeFold" in first
        assert (b"38;5;" in first) == color
        assert not termios.tcgetattr(slave)[3] & termios.ECHO
        os.write(master, b"\033[B")
        wait_for(master, b"Reload")
        os.write(master, b"\033[A")
        wait_for(master, b"Reload")
        os.write(master, b"\r")
        wait_for(master, b"Esc Back")
        os.write(master, b"\033")
        wait_for(master, b"Reload")
        size(slave, 7, 25)
        wait_for(master, b"Resize")
        size(slave, 14, 52)
        wait_for(master, b"Reload")
        if isinstance(stop, bytes):
            os.write(master, stop)
        else:
            proc.send_signal(stop)
        wait_for(master, b"\033[?1049l")
        assert proc.wait(timeout=3) == 0
        assert termios.tcgetattr(slave) == saved, "Terminal settings did not recover"
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()
        os.close(master)
        os.close(slave)


for action, colored, args in [
    (b"q", True, []),
    (b"\x03", False, []),
    (b"\x1b", True, ["--tui"]),
    (signal.SIGTERM, False, ["--tui"]),
]:
    run(action, colored, *args)
    print("PASS PTY navigation, resize and restore on", repr(action), *args)


def piped(*args, expected=0):
    result = subprocess.run([binary, *args], capture_output=True, input=b"p\n", timeout=4)
    assert result.returncode == expected, (args, result)
    assert b"\x1b" not in result.stdout
    return result.stdout


status = piped("status")
assert b"BadgeFold" in status and piped() == status
print("PASS piped stdin stays read-only")
assert piped("--gui").strip() == b"GUI selected"
print("PASS explicit GUI launch without a terminal")
piped("--tui", expected=64)
piped("--gui", "--tui", expected=64)
piped("--gui", "hide", expected=64)
print("PASS invalid display modes rejected")
