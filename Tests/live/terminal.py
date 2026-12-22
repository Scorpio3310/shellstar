#!/usr/bin/env python3
"""Types into a harness's own terminal, for the live steps that begin there.

    terminal.py <step>… -- <command>…

A step is "text" to type, "wait:text" to wait for on the screen (again for each time it is asked for), "key:esc",
"key:return", "key:ctrl-c", "sleep:2", or "still:" for the screen to be. What the terminal showed is printed at the end. The program is ended then.
"""
import os, pty, re, select, signal, struct, sys, time, fcntl, termios

cut = sys.argv.index("--")
steps, command = sys.argv[1:cut], sys.argv[cut + 1:]
KEYS = {"esc": b"\x1b", "return": b"\r", "ctrl-c": b"\x03"}
pid, fd = pty.fork()
if pid == 0:
    os.environ["TERM"] = "xterm-256color"
    # Keep to This Folder is told of the chat's own terminal, whose name nobody knew before now.
    command = [word.replace("TTY=/dev/ttys000", "TTY=" + os.ttyname(0)) if word.startswith("TTY=") else word for word in command]
    os.execvp(command[0], command)
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 130, 0, 0))
raw, seen = b"", 0


def read(seconds):
    """Reads what comes for so long, and answers what a program asks its terminal."""
    global raw
    end = time.time() + seconds
    while time.time() < end:
        if not select.select([fd], [], [], 0.05)[0]:
            continue
        try:
            piece = os.read(fd, 65536)
        except OSError:
            return False
        if not piece:
            return False
        raw += piece
        for asked, answer in ((b"\x1b[6n", b"\x1b[1;1R"), (b"\x1b[c", b"\x1b[?62;22c"), (b"\x1b]10;?", b"\x1b]10;rgb:0000/0000/0000\x1b\\"),
                              (b"\x1b]11;?", b"\x1b]11;rgb:ffff/ffff/ffff\x1b\\"), (b"\x1b[?u", b"\x1b[?0u")):
            if asked in piece:
                os.write(fd, answer)
    return True


def plain():
    text = re.sub(r"\x1b\][^\x07\x1b]*(\x07|\x1b\\)", "", raw.decode("utf-8", "replace"))
    text = re.sub(r"\x1b\[[0-9;?<>=]*[ -/]*[@-~]", " ", text)
    return re.sub(r"[ \t]+", " ", re.sub(r"\x1b.", "", text))


def settle():
    """Waits until the screen is still, twenty seconds at the most."""
    end = time.time() + 20
    while time.time() < end:
        before = len(raw)
        read(1.2)
        if len(raw) == before:
            return


class Closed(Exception):
    """The chat is closed from outside, by ending this program, or its own has ended."""


def closed(*_):
    raise Closed


def press(keys):
    """Types them. A program that has ended takes none, and what it showed is still told."""
    try:
        os.write(fd, keys)
    except OSError:
        raise Closed from None


signal.signal(signal.SIGTERM, closed)
failed = False
try:
    for step in steps:
        kind, _, rest = step.partition(":")
        if kind == "wait":
            end = time.time() + 40
            while plain().find(rest, seen) < 0 and time.time() < end:
                if not read(0.2):
                    break
            at = plain().find(rest, seen)
            if at < 0:
                print(f"never showed: {rest}")
                failed = True
                break
            seen = at + len(rest)
        elif step == "still:":
            settle()
        elif kind == "sleep":
            read(float(rest))
        elif kind == "key":
            press(KEYS[rest])
            read(0.4)
        else:
            # Typed once the program has drawn what it had to: a Return that comes before is taken for a part of the text.
            settle()
            before = len(plain())
            press(step.encode())
            # A program takes keys that come all at once for a paste, and a Return right after them for a line of it.
            read(1.5)
            # One that had drawn its field but did not read yet, as OpenCode now and then, shows none of it: once more.
            words = [word for word in re.findall(r"[\w.]+", step) if len(word) > 3]
            if words and not any(word in plain()[before:] for word in words):
                read(3)
                if not any(word in plain()[before:] for word in words):
                    press(step.encode())
                    read(1.5)
except Closed:
    pass
signal.signal(signal.SIGTERM, signal.SIG_IGN)
read(1)
try:
    os.killpg(pid, signal.SIGHUP)
    time.sleep(1)
    os.killpg(pid, signal.SIGKILL)
except OSError:
    pass
print(re.sub(r"\n\s*\n+", "\n", plain())[-3000:])
sys.exit(1 if failed else 0)
