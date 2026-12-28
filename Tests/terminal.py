"""Run the real Terminal menu in a disposable PTY without launching oMLX or Claude."""
from pathlib import Path
from urllib.parse import quote
import base64
import fcntl
import json
import os
import pty
import pwd
import re
import select
import shlex
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import termios
import time
import unicodedata

import plistlib

# A shell that runs this in the background without job control hands SIGINT and SIGQUIT down as
# ignored, and every program started here would inherit that. The checks send both, so they are put back.
signal.signal(signal.SIGINT, signal.default_int_handler)
signal.signal(signal.SIGQUIT, signal.SIG_DFL)

ROOT = Path(__file__).resolve().parents[1]
VERSION = plistlib.loads((ROOT / "Info.plist").read_bytes())["CFBundleShortVersionString"]
APP = ROOT / f"build/Shellstar-{VERSION}.app/Contents"
HELPER = APP / "MacOS/Launcher"
assert HELPER.is_file(), "Build the app first"
# macOS looks a program over the first time it is started, which can take longer than the menu is waited for.
subprocess.run([HELPER, "--version"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, timeout=120, check=True)
ANSI = re.compile(rb"\x1b(?:\[[0-9;?]*[a-zA-Z]|\][^\a]*\a)")
# One menu frame as the script draws it: cursor home, the lines, erase to the end of the screen.
FRAME = re.compile(rb"\x1b\[H((?:(?!\x1b\[H).)*?)\x1b\[J", re.S)


def own_address():
    """An address this Mac has in a network, or None. Nothing is sent: a datagram socket only looks up its way."""
    import socket   # a name that this file has for something else further down
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as way:
        try:
            way.connect(("192.0.2.1", 9))
            found = way.getsockname()[0]
        except OSError:
            return None
    return None if found.startswith("127.") or found == "0.0.0.0" else found


def executable(path, text):
    path.write_text("#!/bin/bash\n" + text)
    path.chmod(0o700)

with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    one = root / "Project 'One' $1"
    two = root / "Projekt Čaj"
    three = root / "Emoji 😀 mapa"
    work = root / "work"
    many = root / "many"
    config = root / "config"
    for directory in (one, two, three, work / "sub dir", many, config, root / "Contents/Resources",
                      root / "Contents/MacOS", root / "bin"):
        directory.mkdir(parents=True)
    env = dict(os.environ, HOME=temp, TERM="xterm-256color", SHELLSTAR_CONFIG_DIR=str(config),
               SHELLSTAR_OMLX_CLI=str(root / "fake-omlx"), SHELLSTAR_TEST_HELPER=str(HELPER),
               # The helper asks Ollama for its models when that is the engine: here, a port where nothing listens.
               SHELLSTAR_OLLAMA_URL="http://127.0.0.1:1",
               CLAUDE_CONFIG_DIR=str(root / "claude"), PATH=str(root / "bin") + ":/usr/bin:/bin:/usr/sbin:/sbin",
               LC_ALL="en_US.UTF-8", NO_COLOR="1")
    env.pop("TERM_PROGRAM", None)
    # The helper asks the account's own login keychain whether chats begin blocked. No check may get there, on whatever Mac: a build
    # that another signature left a record for has macOS ask the person at every start. A sandbox keeps it from there, and it
    # answers as where the Keychain says nothing.
    shut = ('(version 1)(allow default)(deny mach-lookup (global-name "com.apple.SecurityServer") (global-name "com.apple.securityd.xpc"))'
            '(deny file-read* file-write* (subpath "%s/Library/Keychains"))' % os.path.realpath(pwd.getpwuid(os.getuid()).pw_dir))
    executable(root / "helper", 'case "$1" in --snapshot | --offline) exec /usr/bin/sandbox-exec -p %s %s "$@" ;; esac\nexec %s "$@"\n'
               % (shlex.quote(shut), shlex.quote(str(HELPER)), shlex.quote(str(HELPER))))
    env["SHELLSTAR_TEST_HELPER"] = str(root / "helper")
    script = root / "Contents/Resources/Shellstar.command"
    source = (APP / "Resources/Shellstar.command").read_bytes()
    assert source == (ROOT / "Shellstar.command").read_bytes(), "Stale build"
    script.write_bytes(source)
    script.chmod(0o700)
    # Like the real helper, the stand-in gives no snapshot when the saved models cannot be read.
    executable(root / "Contents/MacOS/Launcher", r'''
# What the real helper lists on oMLX: the harnesses that oMLX has no integration for, which it starts itself.
if [ "$*" = "--run omlx launch list" ]; then exec "$SHELLSTAR_TEST_HELPER" "$@"; fi
# On an engine other than oMLX the helper stands in for omlx-cli. The stand-in notes the engine and hands
# the rest to the stand-in for omlx-cli, so that what the harness would be given is checked the same way.
if [ "$1" = --run ]; then printf '%s\n' "$2" >> "$HOME/engine-run"; shift 2; exec "${SHELLSTAR_TEST_RUNNER:-$SHELLSTAR_OMLX_CLI}" "$@"; fi
if [ "$1" != --snapshot ]; then exec "$SHELLSTAR_TEST_HELPER" "$@"; fi
printf '%s\n' "$2" >> "$HOME/asked"
# What the real helper says of the harnesses and of each folder's own, whatever the server's state.
harnesses() { "$SHELLSTAR_TEST_HELPER" --snapshot "$1" ${2:+"$2"} 2>/dev/null | grep -E '^(engine|on|tool|own|uses|opt|net)' || true; }
if [ -e "$HOME/loading" ]; then printf 'status\tloading\tLoading models\n'; harnesses "$2"; exit; fi
# "offline" is a server that is off: every engine's, or the one's that the file names.
if [ -e "$HOME/offline" ] && { [ ! -s "$HOME/offline" ] || [ "$(cat "$HOME/offline")" = "${3:-omlx}" ]; }; then
  printf 'status\toffline\toMLX offline\n'; harnesses "$2" "${3:-}"; exit
fi
if [ -e "$HOME/refuse" ]; then exit 1; fi
if [ -e "$HOME/small" ]; then
  printf 'status\tready\tOnline\nissue\tHaiku is set to Tiny (32K) in oMLX settings. Claude Code needs 48K.\n'
  printf 'notice\tSaved models could not be read\nmodel\tQwen4\t1M · Haiku limit\t0\n'; harnesses "$2"; exit
fi
if [ -e "$HOME/swap" ]; then mv "$HOME/swap" "$SHELLSTAR_CONFIG_DIR/project-models.json"; exit 1; fi
# The engine asked for, as the menu names it, so that the engine line is the real helper's for it.
saved=$("$SHELLSTAR_TEST_HELPER" --snapshot "$2" ${3:+"$3"}) || exit 1
printf 'status\tready\tOnline\nmodel\tQwen4\t1M · Loaded\t1\n'
# Hermes Agent takes no model under 64K, and the stand-in's second model is one of those for it.
if [ "$2" = hermes ]; then printf 'model\tQwen3.8\t32K · On disk · Requires 64K\t0\n'
else printf 'model\tQwen3.8\t256K · On disk · estimated\t1\t40000\n'; fi
printf '%s\n' "$saved" | grep -E '^(engine|on|saved|tool|own|uses|opt|net)' || true
''')
    env["SHELLSTAR_OMLX_SETTINGS"] = str(root / "fixture")
    (root / "fixture").write_text('{"server":{"port":99999}}')
    # "slow" outlasts MIN_SESSION, "hang" runs until the file goes, "fail" ends with an error.
    # "deaf" ignores HUP and TERM, "child" leaves a process of its own that does too, "caught" notes
    # the signals a terminal sends, "raw" leaves the terminal in raw mode, and "signal" names the
    # signal the tool ends itself with. `start` brings the stand-in server up.
    executable(root / "fake-omlx", r'''
if [ "$*" = "launch list" ]; then
  printf 'Available integrations:\n'
  printf '  %s (installed)\n' "claude       Claude Code" "claude_desktop Claude Desktop" "codex        Codex CLI" "hermes       Hermes Agent" "openclaw     OpenClaw"
  printf '  %s (not installed)\n' "opencode     OpenCode" "dsh          DeepSeek Harness"
  exit
fi
if [ "$*" = start ]; then rm -f "$HOME/offline"; exit; fi
printf '%s\t%s\n' "$PWD" "$*" >> "$HOME/launches"
if [ -e "$HOME/deaf" ]; then trap '' HUP TERM; fi
if [ -e "$HOME/child" ]; then ( trap '' HUP TERM; exec sleep 30 ) & echo $! > "$HOME/child"; fi
if [ -e "$HOME/caught" ]; then for s in INT QUIT WINCH; do trap "echo $s >> \"\$HOME/caught\"" $s; done; fi
if [ -e "$HOME/raw" ]; then stty raw -echo; fi
echo $$ > "$HOME/pid"
if [ -s "$HOME/signal" ]; then kill -s "$(cat "$HOME/signal")" $$; fi
if [ -e "$HOME/slow" ]; then sleep 2.3; fi
while [ -e "$HOME/hang" ]; do sleep 0.1; done
if [ -e "$HOME/fail" ]; then exit 13; fi
exit 0
''')
    # A tool that writes down what it was given: arguments, folder, environment, signals, terminal, and whether it
    # runs in a sandbox.
    (root / "probe").write_text(r'''#!/usr/bin/python3
import ctypes, json, os, signal, sys
numbers = [n for n in range(1, signal.NSIG) if n not in (signal.SIGKILL, signal.SIGSTOP)]
try:
    front = os.tcgetpgrp(0)   # the group that the keyboard belongs to
except OSError:
    front = None              # the terminal is not this session's own: the tests' plain start()
json.dump({"args": sys.argv[1:], "folder": os.getcwd(), "environment": dict(os.environ),
           "ignored": [n for n in numbers if signal.getsignal(n) == signal.SIG_IGN],
           "blocked": sorted(signal.pthread_sigmask(signal.SIG_BLOCK, [])),
           "terminal": [os.isatty(n) for n in (0, 1, 2)], "group": os.getpgrp(), "front": front, "umask": os.umask(0o77),
           "sandboxed": ctypes.CDLL("/usr/lib/libSystem.B.dylib").sandbox_check(os.getpid(), None, 0) == 1},
          open(os.environ["HOME"] + "/probed", "w"))
''')
    (root / "probe").chmod(0o700)
    executable(root / "bin/open", 'printf "%s\\n" "$*" >> "$HOME/opened"')
    settings = 'MODEL=""\nWINDOW_SIZE=""\nANIMATE=0\nMOUSE=0\nMIN_SESSION=2\n'
    (config / "config").write_text(settings)
    recents = config / "recent-folders"
    models = config / "project-models.json"
    # The last two lines are what a damaged file could hold. Neither is a folder to offer.
    original = f"113\t{one}\n105\t{two}\n99\t{three}\n50\trelative/path\n40\t/tmp/esc\x1b[2Jname\n"
    recents.write_text(original)
    def chats(path, count):
        # Claude Code's folder for a project: one "-" for each UTF-16 unit that is not an ASCII letter or digit.
        name = "".join(c if c.isascii() and c.isalnum() else "-" * (2 if ord(c) > 0xFFFF else 1) for c in str(path))
        (root / "claude/projects" / name).mkdir(parents=True)
        for n in range(count):
            (root / "claude/projects" / name / f"{n}.jsonl").write_text("{}\n")
    chats(two, 1)
    chats(three, 2)
    def start(*args, cwd=temp, size=(24, 80), run=script, embedded=False, **more):
        global master, proc, raw
        raw = b""
        master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack('HHHH',size[0],size[1],0,0))
        # The app starts the script as forkpty does: at the head of a session of its own, with this
        # terminal as that session's. Closing the terminal and signalling the group then mean what
        # they mean in the app's window.
        if embedded:
            more = dict(more, SHELLSTAR_EMBEDDED="1")
        # PWD as a shell would pass it. Without it bash asks the system, which answers /private/var for /var.
        proc = subprocess.Popen([str(run), *args], env=dict(env, PWD=str(cwd), **more), stdin=slave, stdout=slave,
                                stderr=slave, cwd=cwd, start_new_session=embedded,
                                preexec_fn=(lambda: fcntl.ioctl(0, termios.TIOCSCTTY, 0)) if embedded else None)
        os.close(slave)
    def wait_for(needle):
        global raw
        data = b""
        end = time.monotonic() + 8
        while time.monotonic() < end and select.select([master], [], [], max(0,end-time.monotonic()))[0]:
            try:
                chunk = os.read(master,65536)
            except OSError:
                break
            if not chunk:
                break
            data += chunk
            raw += chunk
            if needle.encode() in data:
                # ": line " is how bash reports an error from inside the script.
                assert b"command not found" not in data and b"bad array" not in data and b": line " not in data
                assert b"syntax error" not in data and b"Launcher:" not in data
                return ANSI.sub(b"",data).decode(errors="replace")
        proc.kill()
        raise AssertionError((needle, ANSI.sub(b"",data).decode(errors="replace")[-1400:]))
    def press(key, needle=None):
        time.sleep(0.07)
        os.write(master,key.encode())
        if needle:
            return wait_for(needle)
    def stop(code=0):
        # macOS can block stty/tcsetattr waiting for the terminal to drain.
        global raw
        end = time.monotonic() + 6
        while proc.poll() is None and time.monotonic() < end:
            if select.select([master], [], [], 0.1)[0]:
                try:
                    chunk = os.read(master,65536)
                    if not chunk:
                        break
                    raw += chunk
                except OSError:
                    break
        if proc.poll() is None and time.monotonic() >= end:
            proc.kill()
        assert proc.wait(timeout=2) == code, proc.returncode
        modes = termios.tcgetattr(master)
        os.close(master)
        return modes
    def args():
        return (root / "launches").read_text().splitlines()[-1].split("\t")
    def launches():
        return len((root / "launches").read_text().splitlines())
    def newest():
        stamp, path = recents.read_text().splitlines()[0].split("\t")
        return int(stamp), path

    start()
    first = wait_for("settings")
    assert "oMLX" in first and "Choose model" in first
    assert "Emoji" in first and "relative" not in first and "escname" not in first
    print("PASS  Lines that are not folders are left out of the list")
    press("m","256K")
    press("1","Saved for")
    assert "1 chat " in press("j","Choose model")
    press("m","256K")
    press("2","Saved for")
    assert json.loads(models.read_text()) == {str(one):"Qwen4",str(two):"Qwen3.8"}
    print("PASS  M saves a different model in each project")
    press("j","2 chats")
    press("k","1 chat ")
    print("PASS  Chats are found for folders with accents and emoji in the name")
    press("\r","session ended")
    assert args() == [str(two),"launch claude --model Qwen3.8"]
    press("\r","settings")
    press("c","session ended")
    assert args()[1] == "launch claude --model Qwen3.8 -- --continue"
    press("r","session ended")
    assert args()[1] == "launch claude --model Qwen3.8 -- --resume"
    print("PASS  Enter, C and R, including a project with Unicode and spaces")
    press("\r","settings")
    press(",","Quick window")
    press("2","Next launch")
    assert (config/"interface").read_text().strip() == "terminal"
    press(",","Quick window")
    press("1","Next launch")
    assert (config/"interface").read_text().strip() == "window"
    print("PASS  Comma switches the default in both directions")
    # T is the harness of the selected folder. oMLX lists them: the desktop apps are left out, and
    # one that is not installed is shown with how to install it and cannot be chosen.
    harnesses = config / "project-harnesses.json"
    def asked():   # the harnesses the model list was read for, oldest first
        return (root/"asked").read_text().split()
    # A needle is looked for in what the script wrote, colours included, so it is one word of one
    # colour, and one that only the awaited screen has: a key on its last line. What is asserted is
    # read from the text without the colours.
    def frame(text):   # the menu as it was drawn last
        return text.rsplit("for oMLX", 1)[-1]
    listed = frame(press("t","back"))
    assert "Claude Desktop" not in listed and "DeepSeek" not in listed and "Hermes Agent" in listed, listed
    assert "not installed · curl -fsSL https://opencode.ai/install" in listed, listed
    assert "OpenCode is not installed" in press("5","settings") and not harnesses.exists()
    press("t","back")
    assert "Codex CLI for" in press("2","settings")
    assert json.loads(harnesses.read_text()) == {str(two): "codex"}
    assert (config/"config").read_text() == settings
    print("PASS  T saves a harness for the selected folder, leaves out the desktop apps and does not take one that is not installed")
    # Each harness is asked in its own words. Codex goes on with "resume --last" and lists with "resume".
    press("\r","session ended")
    assert args() == [str(two),"launch codex --model Qwen3.8"]
    press("c","session ended")
    assert args()[1] == "launch codex --model Qwen3.8 -- resume --last"
    press("r","session ended")
    assert args()[1] == "launch codex --model Qwen3.8 -- resume"
    shown = frame(press("\r","settings"))
    assert "c continue" in shown and "r resume" in shown and "·  Codex" in shown, shown
    # OpenClaw has neither way. The keys are not offered, and pressing one starts nothing.
    press("t","back")
    shown = frame(press("4","settings"))
    count = launches()
    assert "OpenClaw for" in shown and "c continue" not in shown and "r resume" not in shown, shown
    press("c","cannot continue")
    press("r","no list of earlier chats")
    assert launches() == count
    ended = press("\r","editor")
    assert args() == [str(two),"launch openclaw --model Qwen3.8"]
    assert "a again" in ended and "continue chat" not in ended and "r resume" not in ended, ended
    press("c"); press("r")
    press("\r","settings")
    assert launches() == count + 1
    print("PASS  C and R say what the folder's harness understands, and are not offered for one that has no such way")
    # Which models can be used depends on the harness, so the list is read for the selected folder's own.
    press("t","back")
    shown = frame(press("3","settings"))
    assert "Hermes Agent for" in shown and "Requires 64K" in shown and asked()[-1] == "hermes", shown
    # The folder that just ran is first in the list, and the one below it has no harness of its own.
    shown = frame(press("j","settings"))
    assert "Requires 64K" not in shown and "·  Claude Code" in shown and asked()[-1] == "claude", shown
    press("\r","session ended")
    assert args() == [str(one),"launch claude --model Qwen4"]
    press("\r","settings")
    press("j","Requires 64K")
    assert "Requires 64K" in press("\r","Requires 64K") and launches() == count + 2
    press("\x1b","settings")
    print("PASS  The model list is read for the selected folder's harness, and one that takes no such model starts nothing")
    subprocess.run(["/usr/bin/chflags","uchg",str(harnesses)], check=True)   # "Locked" in Finder
    press("t","back")
    press("1","Cannot save the project's harness")
    subprocess.run(["/usr/bin/chflags","nouchg",str(harnesses)], check=True)
    assert json.loads(harnesses.read_text()) == {str(two): "hermes"}
    press("t","back")
    press("1","Claude Code for")
    assert json.loads(harnesses.read_text()) == {str(two): "claude"}
    print("PASS  T says so when the harness cannot be saved")
    press("p","Open a folder")
    press("file://" + quote(str(two)) + "\r","session ended")
    assert args()[0] == str(two)
    press("\r","settings")
    press("p","Open a folder")
    press("Projekt\\ Čaj \r","session ended")
    assert args()[0] == str(two)
    print("PASS  A typed path may be a file URL or a dragged, escaped name")
    press("q")
    stop()
    # The app keeps the harness for new projects in a file of its own. It goes before the config's
    # TOOL for every folder without a harness of its own, and a name oMLX could not take is passed over.
    (config/"harness").write_text("hermes\n")
    start()
    wait_for("settings")
    shown = frame(press("j","settings"))
    assert "·  Hermes Agent" in shown and asked()[-1] == "hermes", shown
    press("q")
    stop()
    for bad in ["claude_desktop\n", "Not A Name\n", "../x\n", ""]:
        (config/"harness").write_text(bad)
        start()
        wait_for("settings")
        shown = frame(press("j","settings"))
        assert "·  Claude Code" in shown and asked()[-1] == "claude", (bad, shown)
        press("q")
        stop()
    (config/"harness").unlink()
    assert (config/"config").read_text() == settings
    print("PASS  The harness chosen in the app for new projects is the menu's too, and a name that is none is passed over")

    # History follows what really ran. Changed on purpose: exit status 0 used to be the only way in.
    before = recents.read_bytes()
    (root/"fail").touch()
    start(str(one))
    wait_for("exited with code 13")
    assert args() == [str(one),"launch claude --model Qwen4"]
    press("q")
    stop()
    assert recents.read_bytes() == before
    (root/"fail").unlink()
    (root/"loading").touch()
    start(str(one))
    wait_for("Loading models")
    press("x", "settings")
    press("q")
    stop()
    assert recents.read_bytes() == before
    (root/"loading").unlink()
    print("PASS  A launch that fails at once, or never starts, does not reorder history")
    (root/"fail").touch()
    (root/"slow").touch()
    start(str(one))
    wait_for("exited with code 13")
    press("q")
    stop()
    (root/"slow").unlink()
    assert newest()[1] == str(one) and newest()[0] > 113
    (root/"hang").touch()
    count = launches()
    start(str(two))
    end = time.monotonic() + 8
    while launches() == count:
        if time.monotonic() > end:
            proc.kill()
            raise AssertionError("The tool did not start")
        time.sleep(0.05)
    time.sleep(2.3)
    proc.send_signal(signal.SIGHUP)
    (root/"hang").unlink()
    stop(129)
    (root/"fail").unlink()
    assert newest()[1] == str(two)
    print("PASS  A session that ran counts however it ended: an error, or a closed window")

    start("sub dir", cwd=work)
    wait_for("for sub dir")
    press("1","session ended")
    assert args()[0] == str(work/"sub dir")
    press("q")
    stop()
    start(".", cwd=work/"sub dir")
    wait_for("session ended")
    assert args() == [str(work/"sub dir"),"launch claude --model Qwen4"]
    press("q")
    stop()
    start(str(one) + "/")
    wait_for("session ended")
    assert args() == [str(one),"launch claude --model Qwen4"]
    press("q")
    stop()
    print("PASS  A relative folder is taken from where the command ran, and a trailing slash changes nothing")
    odd = work/"it's a \\~ 'folder'"
    odd.mkdir()
    for given, folder in ((odd.name, odd), ("~/" + two.name, two), ("file://" + quote(str(two)), two)):
        start(given, cwd=work)
        if folder == odd:
            wait_for("for it's")
            press("1")
        wait_for("session ended")
        press("q")
        stop()
        assert args()[0] == str(folder), given
    print("PASS  An argument is a folder name as written first, and only then a typed path, ~/… or file URL")
    (config/"pinned-folders").write_text(f"{two}\n")
    start(str(one))
    wait_for("session ended")
    assert "› ~/Project 'One'" in press("\r","settings")
    press("q")
    stop()
    (config/"pinned-folders").unlink()
    print("PASS  After a direct launch the menu opens on that folder, pinned ones or not")
    link = root/"bin/shellstar"
    link.symlink_to(script)
    start(run=link)
    wait_for("settings")
    press("q")
    stop()
    print("PASS  The script finds its helper when it is started through a symlink")

    # A file that cannot be read must stay as it is, somewhere, and must not take the menu down.
    good = models.read_bytes()
    for damaged in (b'{"/tmp/x": "Qwen4", \n', b'{"/tmp/x": 1}', b'["/tmp/x"]', b'{"/tmp/x" = "Qwen4";}',
                    b'{"/tmp/x": "\xff"}', b" \n", None):
        models.write_bytes(damaged or good)
        if damaged is None:
            models.chmod(0)
        start()
        first = wait_for("settings")
        assert "Online" not in first and "oMLX" in first and "Choose model" in first, first
        assert "Check launcher" not in first and "Cannot read" not in first and "Could not read" not in first
        copies = [f for f in config.iterdir() if f.name.startswith("project-models.json.")]
        if copies:  # set aside by the script (the app may come to do this itself, in its own way)
            assert "Saved models unreadable, kept as project-models.json.unreadable-" in first
        press("m","256K")
        press("1","Saved for")
        press("q")
        stop()
        assert json.loads(models.read_text()) == {str(one):"Qwen4"}
        # The script's copy or the app's (project-models.damaged-…): either way the bytes survive, mode and all.
        kept = [f for f in config.iterdir() if f.name.startswith("project-models.") and f != models]
        for f in kept:
            f.chmod(0o600)
        assert any(f.read_bytes() == (damaged or good) for f in kept), [f.name for f in kept]
        for f in kept:
            f.unlink()
    models.write_bytes(good)
    print("PASS  Unreadable model choices are kept aside, never overwritten, and the menu still works")
    (root/"small").touch()
    start()
    first = wait_for("settings")
    assert "Saved models could not be read" in first, first
    shown = press("m","Haiku limit")
    assert "Saved models could not be read" not in shown, shown
    assert "Haiku is set to Tiny (32K) in oMLX settings" in press("1","oMLX settings")
    press("q")
    stop()
    (root/"small").unlink()
    print("PASS  The app's notice shows once, and a blocked model says which oMLX setting is too small")
    (root/"refuse").touch()
    start()
    assert "Check launcher" in wait_for("settings")
    press("j","Projekt")
    press("q")
    stop()
    (root/"refuse").unlink()
    assert models.read_bytes() == good and not [f for f in config.iterdir() if "unreadable" in f.name]
    # The app saves a good file just after the helper failed on a bad one: that one is not to be moved.
    models.write_bytes(b"{")
    (root/"swap").write_bytes(good)
    start()
    assert "Check launcher" not in wait_for("settings")
    press("q")
    stop()
    assert models.read_bytes() == good and not [f for f in config.iterdir() if "unreadable" in f.name]
    print("PASS  A helper that fails for another reason, or a file replaced meanwhile, leaves good choices alone")

    # The config is run as shell. It is read only when nobody else could have written it.
    (config/"config").write_text(settings + 'touch "$HOME/sourced"\n')
    (config/"config").chmod(0o664)
    start()
    assert "group or others can write" in wait_for("press any key to close")
    press("x")
    stop(1)
    (config/"config").chmod(0o644)
    subprocess.run(["/bin/chmod","+a","everyone allow write",str(config/"config")], check=True)
    start()
    assert "access list" in wait_for("press any key to close")
    press("x")
    stop(1)
    subprocess.run(["/bin/chmod","-N",str(config/"config")], check=True)
    (config/"config").rename(config/"mine")
    if os.stat("/etc/hosts").st_uid != os.getuid():
        (config/"config").symlink_to("/etc/hosts")
        start("--native","new",str(one),"Qwen4", "claude")
        assert "belongs to root" in wait_for("press any key to close")
        press("x")
        stop(1)
        (config/"config").unlink()
    assert not (root/"sourced").exists()
    (config/"mine").rename(config/"config")
    (config/"config").chmod(0o644)
    start()
    wait_for("settings")
    press("q")
    stop()
    assert (root/"sourced").exists()
    (config/"config").unlink()
    start()
    wait_for("settings")
    press("q")
    stop()
    assert (config/"config").stat().st_mode & 0o777 == 0o600 and "MIN_SESSION=10" in (config/"config").read_text()
    (config/"config").write_text(settings)
    print("PASS  A config that others could have written is not run")

    start("--native","continue",str(one),"Qwen4", "claude")
    wait_for("session ended")
    assert args() == [str(one),"launch claude --model Qwen4 -- --continue"]
    press("\r")
    stop()
    # No -n: `open` then brings a running copy forward instead of starting a second one.
    assert (root/"opened").read_text().splitlines()[-1] == f"{root} --args --window"
    print("PASS  Native launch handoff and return to app")
    start()
    wait_for("settings")
    press("g")
    stop()
    start("--native","new",str(root/"gone"),"Qwen4", "claude")
    wait_for("Can't open that folder")
    press("\r")
    stop()
    assert (root/"opened").read_text().splitlines() == [f"{root} --args --window"] * 3
    print("PASS  Going back to the app never asks for a second copy, and says why nothing started")
    session = "0f8fad5b-d9cb-469f-a165-70867728950e"
    start("--native","resume",str(one),"Qwen4", "claude",session)
    assert "resuming the selected chat" in wait_for("session ended")
    assert args() == [str(one),"launch claude --model Qwen4 -- --resume " + session]
    press("r","session ended")
    assert args()[1] == "launch claude --model Qwen4 -- --resume"
    press("\r")
    stop()
    # Codex and OpenCode open one chat by its id too, each in its own words and with ids of its own kind.
    start("--native","resume",str(one),"Qwen4","codex",session)
    assert "resuming the selected chat" in wait_for("session ended")
    assert args() == [str(one),"launch codex --model Qwen4 -- resume " + session]
    press("\r")
    stop()
    spoken = "ses_d8ca1c199ffem3B4urW3MF7Vn9"
    start("--native","resume",str(one),"Qwen4","opencode",spoken)
    assert "resuming the selected chat" in wait_for("session ended")
    assert args() == [str(one),"launch opencode --model Qwen4 -- --session " + spoken]
    press("\r")
    stop()
    print("PASS  Codex and OpenCode are asked for one earlier chat by its id, each in its own words")
    # The other harnesses that the window lists, each with its own word for one chat. Copilot CLI takes the id
    # in the same word as its flag, and Hermes Agent's ids are a time and a few hex digits, not a UUID.
    told = "20261216_093015_a1b2c3"
    for tool, mark, words in (("pi", session, "--session " + session),
                              ("hermes", told, "--resume " + told),
                              ("copilot", session, "--resume=" + session)):
        start("--native","resume",str(one),"Qwen4",tool,mark)
        assert "resuming the selected chat" in wait_for("session ended"), tool
        assert args() == [str(one),f"launch {tool} --model Qwen4 -- {words}"], (tool, args())
        press("\r")
        stop()
    print("PASS  Pi, Hermes Agent and Copilot CLI are asked for one earlier chat by its id, each in its own words")
    for bad in (["--native","new",str(one),"Qwen4"],
                ["--native","new",str(one),"Qwen4","Codex"],
                ["--native","new",str(one),"Qwen4","codex_app"],
                ["--native","new",str(one),"Qwen4","dsh"],
                ["--native","new",str(one),"Qwen4","--help"],
                ["--native","new",str(one),"Qwen4","../claude"],
                ["--native","new",str(one),"Qwen4","claude\n"],
                ["--native","resume",str(one),"Qwen4","hermes",session],
                ["--native","resume",str(one),"Qwen4","hermes","20261216_093015_A1B2C3"],
                ["--native","resume",str(one),"Qwen4","pi","20261216_093015_a1b2c3"],
                ["--native","resume",str(one),"Qwen4","copilot",session + ";x"],
                ["--native","resume",str(one),"Qwen4","goose",session],
                ["--native","resume",str(one),"Qwen4","goose","20261216_1 x"],
                ["--native","resume",str(one),"Qwen4","openclaw",session],
                ["--native","resume",str(one),"Qwen4","codex",spoken],
                ["--native","resume",str(one),"Qwen4","opencode",session],
                ["--native","resume",str(one),"Qwen4","opencode","ses_ab;id"],
                ["--native","resume",str(one),"Qwen4","opencode","ses_"],
                ["--native","new",str(one),"Qwen4","codex",session],
                ["--native","resume",str(one),"Qwen4", "claude","--dangerously-skip-permissions"],
                ["--native","continue",str(one),"Qwen4", "claude",session],
                ["--native","resume",str(one),"Qwen4", "claude",session + "\n"],
                ["--native","new",str(one)],
                ["--native","new",str(one),"Qwen4", "claude",session,"more"],
                ["--native","shell",str(one),"Qwen4", "claude"],
                ["--native","new","work","Qwen4", "claude"],
                ["--native","new",str(one),"--dangerously-skip-permissions", "claude"]):
        count = launches()
        start(*bad)
        stop(2)
        assert launches() == count, bad
    print("PASS  Resume passes only a conversation's id, in the form its harness gives ids, and a hand-off that does not fit is refused whole")
    start("--last")
    wait_for("session ended")
    assert args() == [str(one),"launch claude --model Qwen4"]
    press("q")
    stop()
    print("PASS  --last reuses the saved model")
    # A folder's own launch options, as the app keeps them for one harness in one folder. oMLX's own
    # go before "--", the harness's after the launcher's words for going on, and each word arrives
    # as one argument, the empty one and the one with a blank included.
    options = config / "project-options.json"
    options.write_text(json.dumps({f"claude:{one}": "--cross-session --permission-mode plan -p 'two words' ''",
                                   f"codex:{one}": "--full-auto", f"claude:{two}": "'never closed"}))
    def probed(*native):
        start("--native", *native, SHELLSTAR_OMLX_CLI=str(root/"probe"))
        card = wait_for("session ended")
        press("\r")
        stop()
        given = json.loads((root/"probed").read_text())["args"]
        (root/"probed").unlink()
        return card, given
    extra = ["--permission-mode", "plan", "-p", "two words", ""]
    card, given = probed("new", str(one), "Qwen4", "claude")
    assert given == ["launch", "claude", "--model", "Qwen4", "--cross-session", "--"] + extra, given
    assert "with --cross-session --permission-mode plan -p two words" in card, card
    card, given = probed("continue", str(one), "Qwen4", "claude")
    assert given == ["launch", "claude", "--model", "Qwen4", "--cross-session", "--", "--continue"] + extra, given
    card, given = probed("resume", str(one), "Qwen4", "claude", session)
    assert given == ["launch", "claude", "--model", "Qwen4", "--cross-session", "--", "--resume", session] + extra, given
    # A line that cannot be read adds nothing, and another harness in the same folder has its own.
    card, given = probed("continue", str(two), "Qwen3.8", "claude")
    assert given == ["launch", "claude", "--model", "Qwen3.8", "--", "--continue"] and "never closed" not in card, given
    card, given = probed("new", str(one), "Qwen4", "codex")
    assert given == ["launch", "codex", "--model", "Qwen4", "--", "--full-auto"] and "with --full-auto" in card, given
    # The menu in Terminal starts the folder the same way.
    start()
    wait_for("settings")
    press("\r", "session ended")
    assert args() == [str(one), "launch claude --model Qwen4 --cross-session -- --permission-mode plan -p two words "], args()
    press("c", "session ended")
    assert args()[1] == "launch claude --model Qwen4 --cross-session -- --continue --permission-mode plan -p two words ", args()
    options.unlink()
    press("a", "session ended")
    assert args()[1] == "launch claude --model Qwen4", args()
    press("\r", "settings")
    press("q")
    stop()
    print("PASS  A folder's launch options reach oMLX and the harness word for word, in the app's window and in the menu")

    # On another engine a chat starts through the app's helper, which takes what omlx-cli takes. Back on
    # oMLX it starts through omlx-cli itself, as before there were engines.
    # On oMLX, Claude Code gets a reply limit of a quarter of the model's context window; the helper
    # sets it itself on another engine, and a limit the person set stays.
    def reply_limit():
        return json.loads((root/"probed").read_text())["environment"].get("CLAUDE_CODE_MAX_OUTPUT_TOKENS")
    (config/"engine").write_text("ollama\n")
    start("--native", "new", str(two), "Qwen3.8", "claude", SHELLSTAR_OMLX_CLI=str(root/"probe"))
    wait_for("session ended")
    press("\r")
    stop()
    given, limit = json.loads((root/"probed").read_text())["args"], reply_limit()
    assert (root/"engine-run").read_text() == "ollama\n" and given == ["launch", "claude", "--model", "Qwen3.8"] and limit is None, (given, limit)
    (config/"engine").unlink()
    (root/"engine-run").unlink()
    start("--native", "new", str(two), "Qwen3.8", "claude", SHELLSTAR_OMLX_CLI=str(root/"probe"))
    wait_for("session ended")
    press("\r")
    stop()
    given, limit = json.loads((root/"probed").read_text())["args"], reply_limit()
    assert not (root/"engine-run").exists() and given == ["launch", "claude", "--model", "Qwen3.8"] and limit == "10000", (given, limit)
    # And how many of a workflow's agents work at once, by the Mac's memory, as the helper has it (EngineRun.agents).
    memory = int(subprocess.run(["sysctl", "-n", "hw.memsize"], capture_output=True, text=True).stdout) >> 30
    agents = json.loads((root/"probed").read_text())["environment"].get("CLAUDE_CODE_WORKFLOW_MAX_CONCURRENT_AGENTS")
    assert agents == ("1" if memory <= 32 else "2" if memory <= 64 else "4"), agents
    start("--native", "new", str(two), "Qwen3.8", "claude", SHELLSTAR_OMLX_CLI=str(root/"probe"), CLAUDE_CODE_MAX_OUTPUT_TOKENS="2000")
    wait_for("session ended")
    press("\r")
    stop()
    assert reply_limit() == "2000"
    # A chat that runs on another engine than its folder says so, and the harness never hears the word. One that is no engine is none.
    for word in ("ollama", "elsewhere"):
        (root/"probed").unlink()
        start("--native", "new", str(two), "Qwen3.8", "claude", SHELLSTAR_OMLX_CLI=str(root/"probe"), SHELLSTAR_CHAT_ENGINE=word)
        wait_for("session ended")
        press("\r")
        stop()
        probed = json.loads((root/"probed").read_text())
        ran = (root/"engine-run").read_text() if (root/"engine-run").exists() else ""
        assert ran == ("ollama\n" if word == "ollama" else "") and probed["args"] == ["launch", "claude", "--model", "Qwen3.8"], (word, ran, probed["args"])
        assert "SHELLSTAR_CHAT_ENGINE" not in probed["environment"], word
        (root/"engine-run").unlink(missing_ok=True)
    # A project with an engine of its own runs on it, while new projects stay on oMLX.
    (config/"project-engines.json").write_text(json.dumps({str(two): "ollama"}))
    start("--native", "new", str(two), "Qwen3.8", "claude", SHELLSTAR_OMLX_CLI=str(root/"probe"))
    wait_for("session ended")
    press("\r")
    stop()
    given = json.loads((root/"probed").read_text())["args"]
    assert (root/"engine-run").read_text() == "ollama\n" and given == ["launch", "claude", "--model", "Qwen3.8"], given
    # So it does while oMLX is off, or not there at all: nobody asks whether to start an engine that this chat doesn't need.
    (root/"offline").write_text("omlx")
    for cli in ("probe", "nowhere"):
        (root/"engine-run").unlink()
        (root/"probed").unlink()
        start("--native", "new", str(two), "Qwen3.8", "claude", SHELLSTAR_OMLX_CLI=str(root/cli), SHELLSTAR_TEST_RUNNER=str(root/"probe"))
        wait_for("session ended")
        press("\r")
        stop()
        given = json.loads((root/"probed").read_text())["args"]
        assert (root/"engine-run").read_text() == "ollama\n" and given == ["launch", "claude", "--model", "Qwen3.8"], (cli, given)
    # The folder's own engine is asked about when it is off, though the one of new projects runs.
    (root/"offline").write_text("ollama")
    (root/"engine-run").unlink()
    (root/"probed").unlink()
    start("--native", "new", str(two), "Qwen3.8", "claude", SHELLSTAR_OMLX_CLI=str(root/"probe"))
    wait_for("Ollama is offline")
    press("n")
    wait_for("Try again when ready")
    press("\r")
    stop()
    assert not (root/"engine-run").exists() and not (root/"probed").exists()
    (root/"offline").unlink()
    print("PASS  A project on another engine than new projects' starts while that one is off or not installed, and not while its own is")
    (config/"project-engines.json").unlink()
    # A harness that oMLX has no integration for starts on oMLX through the app's helper too.
    start("--native", "new", str(two), "Qwen3.8", "qwen", SHELLSTAR_OMLX_CLI=str(root/"probe"))
    wait_for("session ended")
    press("\r")
    stop()
    given = json.loads((root/"probed").read_text())["args"]
    assert (root/"engine-run").read_text() == "omlx\n" and given == ["launch", "qwen", "--model", "Qwen3.8"], given
    (root/"engine-run").unlink()
    (root/"probed").unlink()
    print("PASS  On Ollama the menu starts a chat through the app's helper, and on oMLX through omlx-cli with a reply limit for Claude Code")
    print("PASS  A project with an engine of its own starts on it, whatever new projects run on")
    print("PASS  On oMLX a harness that oMLX does not start goes through the app's helper")

    # In the app's window (--native with SHELLSTAR_EMBEDDED=1) the chat is the tool and nothing else.
    def chat(*args, tool="claude", **more):
        (root/"pid").unlink(missing_ok=True)
        start("--native", *args[:3], tool, *args[3:], embedded=True, **more)
    def printed():
        return ANSI.sub(b"", raw).decode(errors="replace")
    def opened():
        return (root/"opened").read_text()
    def tool(name="pid"):  # the stand-in tool's process, once it runs
        end = time.monotonic() + 5
        while time.monotonic() < end:
            try:
                return int((root/name).read_text())
            except (OSError, ValueError):
                time.sleep(0.02)
        proc.kill()
        raise AssertionError("The tool did not start")
    def gone(pid):
        end = time.monotonic() + 1
        while time.monotonic() < end:
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                return True
            time.sleep(0.02)
        return False
    def ended(code, within=4):  # stop() for a script whose terminal is closed, so that nothing is left to read
        try:
            status = proc.wait(timeout=within)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except OSError:
                pass
            raise AssertionError(f"Still running {within} seconds after its terminal was closed") from None
        assert status in (code if isinstance(code, tuple) else (code,)), status
    def quiet():  # nothing asks for a key, goes back to the app, or reads as an error of the script
        text = printed()
        assert "press any key" not in text and "session ended" not in text and "exited with code" not in text, text
        assert b": line " not in raw and b"Killed" not in raw and b"Terminated" not in raw and b"warning" not in raw, text
        return text
    reopened, title = opened(), b"\x1b]0;"
    chat("new", str(one), "Qwen4")
    stop()
    assert args() == [str(one),"launch claude --model Qwen4"]
    assert "new chat" in quiet() and title not in raw
    chat("continue", str(two), "Qwen3.8")
    stop()
    assert args() == [str(two),"launch claude --model Qwen3.8 -- --continue"]
    chat("resume", str(one), "Qwen4", session)
    stop()
    assert args() == [str(one),"launch claude --model Qwen4 -- --resume " + session]
    assert "resuming the selected chat" in quiet()
    (root/"fail").touch()
    chat("new", str(one), "Qwen4")
    stop(13)
    (root/"fail").unlink()
    assert title not in raw and quiet() and opened() == reopened
    print("PASS  In the app's window the script ends with the tool and its status, shows no menu and reopens nothing")
    for name, code in (("KILL",137),("INT",130),("QUIT",131)):
        (root/"signal").write_text(name)
        (root/"raw").touch()
        chat("new", str(one), "Qwen4")
        after = stop(code)
        assert quiet() and after[3] & termios.ECHO and after[3] & termios.ICANON, name
    (root/"signal").unlink()
    (root/"raw").unlink()
    print("PASS  A tool that a signal ended gives 128 + the signal, and the terminal is put back")

    # The same rule as in Terminal: a launch counts when it ended normally or outlasted MIN_SESSION.
    recents.write_text(original)
    chat("new", str(three), "Qwen4")
    stop()
    assert newest()[1] == str(three)
    before = recents.read_bytes()
    (root/"fail").touch()
    chat("new", str(two), "Qwen3.8")
    stop(13)
    assert recents.read_bytes() == before
    (root/"slow").touch()
    chat("new", str(two), "Qwen3.8")
    stop(13)
    assert newest()[1] == str(two)
    (root/"slow").unlink()
    (root/"fail").unlink()
    (root/"hang").touch()
    for wait, counts in ((0, False), (2.3, True)):
        before = recents.read_bytes()
        chat("new", str(one), "Qwen4")
        tool()
        time.sleep(wait)
        proc.send_signal(signal.SIGHUP)
        stop(129)
        assert (newest()[1] == str(one)) == counts and (recents.read_bytes() != before) == counts, wait
    print("PASS  History is kept by the same rule there: an early failure or an early end does not count")

    # The app closes the terminal (HUP to the script alone) and signals the process group (TERM to all).
    # Either ends the script and the tool at once. A tool that ignores both is killed after a second.
    # How long the script means to wait is read from what it asks of `sleep`: on a busy Mac, or in a virtual machine,
    # each turn takes longer than it asks. Others sleep too, so each line says whose it is.
    waits = root / "waits"
    def patient(on):
        if on:
            executable(root / "bin/sleep", f'echo "$PPID $1" >> {shlex.quote(str(waits))}\nexec /bin/sleep "$1"\n')
        else:
            (root / "bin/sleep").unlink()
    def asked_of_sleep(pid):
        lines = waits.read_text().splitlines() if waits.exists() else []
        return sum(float(line.split()[1]) for line in lines if line.split()[0] == str(pid))
    patient(True)
    before = recents.read_bytes()
    for deaf in (False, True):
        if deaf:
            # None of the quick ends counted. (The slow ones may: the script counts in whole seconds.)
            assert recents.read_bytes() == before
            (root/"deaf").touch()
        for how, code in (("hup",129),("term",143),("close",129),("group",143),("both",129)):
            chat("new", str(one), "Qwen4")
            pid = tool()
            assert os.getpgid(pid) == proc.pid
            began = time.monotonic()
            if how == "hup":
                proc.send_signal(signal.SIGHUP)
            if how == "term":
                proc.send_signal(signal.SIGTERM)
            if how in ("close","both"):
                os.close(master)
            if how in ("group","both"):
                os.killpg(proc.pid, signal.SIGTERM)
            if how in ("close","both"):
                # The first signal decides when they come a moment apart, as the app sends them. Here
                # they come at once, and bash may take up TERM while it is still starting on HUP.
                # Either status is the script's own orderly end.
                ended((129, 143) if how == "both" else code)
            else:
                stop(code)
                quiet()
            took, given = time.monotonic() - began, asked_of_sleep(proc.pid)
            assert gone(pid), (deaf, how)
            assert (1.4 < given < 2 and took > 1.4) if deaf else given < 1, (deaf, how, given, took)
    patient(False)
    # What the tool itself started is not the script's to find. It is still in the process group, where
    # the app's last resort reaches it.
    (root/"child").touch()
    chat("new", str(one), "Qwen4")
    pid, child = tool(), tool("child")
    proc.send_signal(signal.SIGTERM)
    stop(143)
    assert gone(pid) and os.getpgid(child) == proc.pid
    os.killpg(proc.pid, signal.SIGKILL)
    assert gone(child)
    for flag in ("child","deaf","hang"):
        (root/flag).unlink()
    print("PASS  A closed terminal or TERM ends the script and the tool, also a tool that ignores both")

    # Ctrl+C, Ctrl+\ and a resized window are the tool's. The script goes on waiting for it.
    (root/"hang").touch()
    (root/"caught").touch()
    chat("new", str(one), "Qwen4")
    tool()
    for sent, name in ((b"\x03","INT"),(b"\x1c","QUIT"),(None,"WINCH")):
        if sent:
            os.write(master, sent)
        else:
            fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack('HHHH',30,100,0,0))
        end = time.monotonic() + 3
        while name not in (root/"caught").read_text() and time.monotonic() < end:
            time.sleep(0.05)
        assert (root/"caught").read_text().split()[-1] == name and proc.poll() is None, name
    (root/"hang").unlink()
    stop()
    (root/"caught").unlink()
    quiet()
    print("PASS  Ctrl+C, Ctrl+\\ and a resized window reach the tool and leave the script waiting")

    # What cannot start says why and ends at once. stop() fails when the script waits for a key.
    count = launches()
    def refused(*words, code=78):
        stop(code)
        text = quiet()
        assert all(word in text for word in words), text
        assert raw.count(title) == 1 and title + b"Could not start\a" in raw
        assert launches() == count and opened() == reopened
        assert b"\x1b[?1049h" not in raw   # no picker, no menu
    chat("new", str(root/"gone"), "Qwen4")
    refused("Can't open that folder")
    chat("new", str(one), "Qwen9")
    refused("Qwen9 is unavailable", "Choose another model for this project")
    (root/"small").touch()
    chat("new", str(one), "Qwen4")
    refused("Qwen4 is unavailable", "Haiku is set to Tiny (32K) in oMLX settings")
    (root/"small").unlink()
    assert json.loads(models.read_text())[str(one)] == "Qwen4"
    (root/"loading").touch()
    chat("new", str(one), "Qwen4")
    refused("Loading models", "Try again when ready")
    (root/"loading").unlink()
    chat("new", str(one), "Qwen4", SHELLSTAR_OMLX_CLI=str(root/"nowhere"))
    refused("oMLX's command-line tool isn't at")
    (config/"config").chmod(0o664)
    chat("new", str(one), "Qwen4")
    refused("group or others can write")
    (config/"config").chmod(0o644)
    print("PASS  There, what cannot start says why and ends with status 78 without waiting for a key")
    (root/"offline").touch()
    chat("new", str(one), "Qwen4")
    wait_for("Start it now?")
    press("n")
    refused("oMLX offline", "Try again when ready")
    chat("new", str(one), "Qwen4")
    wait_for("Start it now?")
    press("\x03")
    refused(code=130)
    assert "See you" not in printed()
    for sent, code in ((signal.SIGTERM,143),(signal.SIGHUP,129),(None,129)):
        chat("new", str(one), "Qwen4")
        wait_for("Start it now?")
        if sent:
            proc.send_signal(sent)
            stop(code)
        else:
            os.close(master)
            ended(code)
    # In the Chat view nobody can answer it, and its words would stand in the chat.
    said = subprocess.run([str(script), "--native", "new", str(one), "Qwen4", "claude"], cwd=temp, input="", capture_output=True, text=True,
                          env=dict(env, SHELLSTAR_EMBEDDED="pipes", SHELLSTAR_PIPE_WORDS="--piped", SHELLSTAR_PIPE_READY="a-word"))
    assert said.returncode == 78 and "Start it now" not in said.stderr + said.stdout and "oMLX offline" in said.stderr, (said.returncode, said.stdout, said.stderr)
    assert launches() == count
    chat("new", str(one), "Qwen4")
    wait_for("Start it now?")
    press("\r")
    stop()
    assert launches() == count + 1 and not (root/"offline").exists() and "Starting oMLX" in quiet() and title not in raw
    print("PASS  The question about starting oMLX stays: no, Ctrl+C or a closed terminal give the chat up, yes starts it")

    # The tool finds what it finds in Terminal: arguments, folder, environment, signals and terminal.
    found = []
    for inside in (False, True):
        start("--native", "continue", str(two), "Qwen3.8", "claude", embedded=inside, SHELLSTAR_OMLX_CLI=str(root/"probe"))
        if not inside:
            wait_for("session ended")
            press("\r")
        stop()
        found.append(json.loads((root/"probed").read_text()))
        (root/"probed").unlink()
    outside, inside = found
    # zsh names the command it starts in "_", as most shells do. bash's exec does not.
    assert inside["environment"].pop("_") == str(root/"probe") and "_" not in outside["environment"]
    assert "SHELLSTAR_EMBEDDED" not in inside["environment"]
    for key in ("args","folder","environment","ignored","blocked","terminal"):
        assert inside[key] == outside[key], (key, inside[key], outside[key])
    assert inside["args"] == ["launch","claude","--model","Qwen3.8","--","--continue"]
    assert inside["folder"] == os.path.realpath(two) and inside["environment"]["PWD"] == str(two)
    assert inside["terminal"] == [True] * 3 and inside["group"] == inside["front"]
    assert signal.SIGINT not in inside["ignored"] and signal.SIGQUIT not in inside["ignored"]
    reopened = opened()
    print("PASS  The tool gets the same arguments, folder, environment, signals and terminal as in Terminal")

    # The app tells a chat's harness of the chat's browser with words in SHELLSTAR_BROWSER_WORDS, one a line.
    # In the app's window they follow "--": after the launcher's own words for going on with a chat and
    # before the folder's own. Each line arrives as one argument, whatever is in it, and the tool does not
    # see the variable. The helper's variables reach it as they are.
    odd = str(root / "Brskalnik 'č' \"q\" \\ $HOME 😀")
    helper, socket = odd + "/Helpers/shellstar-browser", odd + "/config/browser.sock"
    def toml(text):   # what the app writes for Codex: JSON's escapes are TOML's for these characters
        return json.dumps(text, ensure_ascii=False)
    wiring = {
        "claude": ["--mcp-config=" + odd + "/config/browser/claude-mcp.json"],
        "codex": ["-c", "mcp_servers.shellstar_browser.command=" + toml(helper),
                  "-c", "mcp_servers.shellstar_browser.args=[" + ",".join(map(toml, ["--mcp", "--socket", socket])) + "]",
                  "-c", "mcp_servers.shellstar_browser.tool_timeout_sec=210"],
        "copilot": ["--additional-mcp-config", "@" + odd + "/config/browser/copilot-mcp.json"],
        "pi": ["--skill", odd + "/Resources/BrowserSkill", "  padded  "],
    }
    options.write_text(json.dumps({**{f"{name}:{one}": "--verbose 'two words' ''" for name in wiring},
                                   f"claude:{one}": "--cross-session --verbose 'two words' ''"}))
    own = ["--verbose", "two words", ""]
    going = {"claude": (["--continue"], ["--resume", session]), "codex": (["resume", "--last"], ["resume", session]),
             "copilot": (["--continue"], ["--resume"]), "pi": (["--continue"], ["--resume"])}
    def wired(mode, name, *more, words=None, inside=True, **variables):
        if words is not None:
            variables["SHELLSTAR_BROWSER_WORDS"] = words
        variables.update(SHELLSTAR_BROWSER_SOCKET=socket, SHELLSTAR_BROWSER_HELPER=helper, SHELLSTAR_OMLX_CLI=str(root/"probe"))
        if inside:
            chat(mode, str(one), "Qwen4", *more, tool=name, **variables)
            stop()
            text = quiet()
        else:
            start("--native", mode, str(one), "Qwen4", name, *more, **variables)
            text = wait_for("session ended")
            press("\r")
            stop()
        found = json.loads((root/"probed").read_text())
        (root/"probed").unlink()
        environment = found["environment"]
        assert "SHELLSTAR_BROWSER_WORDS" not in environment and "SHELLSTAR_EMBEDDED" not in environment, environment
        assert "SHELLSTAR_BROWSER_OPENER" not in environment, environment
        assert environment["SHELLSTAR_BROWSER_SOCKET"] == socket and environment["SHELLSTAR_BROWSER_HELPER"] == helper, environment
        last.clear()
        last.update(environment)
        return found["args"], text
    last = {}
    for name, words in wiring.items():
        before = ["launch", name, "--model", "Qwen4"] + (["--cross-session"] if name == "claude" else []) + ["--"]
        cont, res = going[name]
        ids = res[1:]   # one chat by its id, for a harness that can be asked for one
        for mode, more, lead in (("new", [], []), ("continue", [], cont), ("resume", ids, res)):
            given, text = wired(mode, name, *more, words="\n".join(words))
            assert given == before + lead + words + own, (name, mode, given)
            assert "browser" not in text.lower() and "--verbose" in text, text   # the card names the folder's words, not these
    print("PASS  In the app's window the browser's words reach Claude Code, Codex, Copilot and Pi after the launcher's own and before the folder's, word for word")
    claude = wiring["claude"]
    plain = ["launch", "claude", "--model", "Qwen4", "--cross-session", "--"]
    assert wired("new", "claude")[0] == plain + own
    assert wired("continue", "claude", words="")[0] == plain + ["--continue"] + own
    assert wired("new", "claude", words="\n".join(claude), inside=False)[0] == plain + own
    assert wired("continue", "claude", words="\n".join(claude), inside=False)[0] == plain + ["--continue"] + own
    print("PASS  Without the variable, or in a chat Terminal runs, no word is added")
    assert wired("new", "claude", words="\n\n" + "\n".join(claude) + "\n\n")[0] == plain + claude + own
    for broken in ("--a\n--b\x1b[2J", "--a\r\n--b", "--a\t--b", "--a\n\x07"):
        assert wired("new", "claude", words=broken)[0] == plain + own, broken
    print("PASS  Empty lines are passed over, and a line with a control character in it takes every word away")
    # The app's BROWSER for the chat. The person's shell files run after the app sets it, and may set their own:
    # in the app's window the launcher puts the app's back, with theirs behind it as the fallback.
    opener = str(root / "Resources/BrowserOpen/shellstar-open.js")
    assert " " not in opener, opener
    wired("new", "claude", SHELLSTAR_BROWSER_OPENER=opener, BROWSER="w3m")
    assert last["BROWSER"] == opener and last["SHELLSTAR_BROWSER_FALLBACK"] == "w3m", last
    wired("new", "claude", SHELLSTAR_BROWSER_OPENER=opener, BROWSER=opener, SHELLSTAR_BROWSER_FALLBACK="open -a Firefox %s")
    assert last["BROWSER"] == opener and last["SHELLSTAR_BROWSER_FALLBACK"] == "open -a Firefox %s", last
    wired("new", "claude", SHELLSTAR_BROWSER_OPENER=opener, BROWSER="/Other/Shellstar.app/Contents/Resources/BrowserOpen/shellstar-open.js")
    assert last["BROWSER"] == opener and "SHELLSTAR_BROWSER_FALLBACK" not in last, last
    wired("new", "claude", SHELLSTAR_BROWSER_OPENER=opener)
    assert last["BROWSER"] == opener and "SHELLSTAR_BROWSER_FALLBACK" not in last, last
    wired("new", "claude", SHELLSTAR_BROWSER_OPENER=opener + "\nx", BROWSER="w3m")
    assert last["BROWSER"] == "w3m" and "SHELLSTAR_BROWSER_FALLBACK" not in last, last
    wired("new", "claude", SHELLSTAR_BROWSER_OPENER=opener, BROWSER="w3m", inside=False)
    assert last["BROWSER"] == "w3m" and "SHELLSTAR_BROWSER_FALLBACK" not in last, last
    print("PASS  In the app's window a BROWSER the shell files set gives way to the app's and becomes its fallback; in Terminal it stays")
    # Block Internet: SHELLSTAR_BLOCK_PROFILE is the sandbox profile that the tool starts under in the app's window. The
    # script itself runs outside it, and the tool does not see the variable. Quiet's words for the harness, in
    # SHELLSTAR_QUIET_WORDS, follow the browser's and the hooks' and come before the folder's.
    fence = '(version 1)\n(allow default)\n(deny network*)\n(allow network-outbound (remote ip "localhost:*"))\n'
    def fenced(name, inside=True, **variables):
        variables.update(SHELLSTAR_OMLX_CLI=str(root/"probe"))
        if inside:
            chat("new", str(one), "Qwen4", tool=name, **variables)
            stop()
            quiet()
        else:
            start("--native", "new", str(one), "Qwen4", name, **variables)
            wait_for("session ended")
            press("\r")
            stop()
        found = json.loads((root/"probed").read_text())
        (root/"probed").unlink()
        return found
    found = fenced("claude", SHELLSTAR_BLOCK_PROFILE=fence)
    assert found["sandboxed"] is True and "SHELLSTAR_BLOCK_PROFILE" not in found["environment"], found["sandboxed"]
    assert found["args"] == ["launch", "claude", "--model", "Qwen4", "--cross-session", "--"] + own, found["args"]
    assert fenced("claude")["sandboxed"] is False
    found = fenced("claude", inside=False, SHELLSTAR_BLOCK_PROFILE=fence)
    assert found["sandboxed"] is False and "SHELLSTAR_BLOCK_PROFILE" not in found["environment"], found["sandboxed"]
    print("PASS  With Block Internet the tool starts in the app's sandbox and does not see its profile; in Terminal nothing changes")
    # What the harness would share with programs outside the sandbox: Codex is told to leave its shared server alone, when it
    # knows the word, and Oh My Pi's background program is looked for in a folder of the app's, whatever the shell files say.
    plain = ["launch", "codex", "--model", "Qwen4", "--"]
    assert fenced("codex", SHELLSTAR_BLOCK_PROFILE=fence)["args"] == plain + own
    executable(root/"bin/codex", "printf '      --no-daemon  Run without the shared background server\\n'")
    assert fenced("codex", SHELLSTAR_BLOCK_PROFILE=fence)["args"] == plain + ["--no-daemon"] + own
    assert fenced("codex")["args"] == plain + own
    (root/"bin/codex").unlink()
    # OpenCode's terminals share a service from version 2 on, with the first chat's engine and hooks: every chat leaves it
    # alone, kept or not, in Terminal too. Version 1 has none, and no word for it.
    plain, program = ["launch", "opencode", "--model", "Qwen4"], root/"bin/opencode"
    kept = program.read_text() if program.exists() else None
    first, second = "  -s, --session   session id to continue", "  --standalone   Run with a private server\\n  --session, -s string   Session ID"
    for said, words in ((first, []), (second, ["--", "--standalone"])):
        executable(program, f"printf -- '{said}\\n'")
        found = fenced("opencode")["args"]
        assert found == plain + words, (said, found)
        assert fenced("opencode", SHELLSTAR_BLOCK_PROFILE=fence)["args"] == plain + words, said
        assert fenced("opencode", inside=False)["args"] == plain + words, said
        moved = fenced("opencode", SHELLSTAR_MOVE_WORDS="--agent\nbuild")["args"]
        assert moved == plain + (words or ["--", "--agent", "build"]), (said, moved)
    executable(program, "exit 3")
    assert fenced("opencode")["args"] == plain
    chat("new", str(one), "Qwen4", tool="opencode", SHELLSTAR_BLOCK_PROFILE=fence, SHELLSTAR_OMLX_CLI=str(root/"probe"))
    wait_for("Nothing was started")
    stop(78)
    assert not (root/"probed").exists(), "a blocked OpenCode started though it said no version"
    # OpenCode 1's agent has a server on this Mac: it gets the port the app gave the chat, and a password that is new for each start.
    def piped(says, **given):
        executable(program, f"printf -- '{says}\\n'")
        said = subprocess.run([str(script), "--native", "new", str(one), "Qwen4", "opencode"], cwd=temp, input="", capture_output=True, text=True,
                              env=dict(env, SHELLSTAR_OMLX_CLI=str(root/"probe"), SHELLSTAR_EMBEDDED="pipes", SHELLSTAR_PIPE_WORDS="acp",
                                       SHELLSTAR_PIPE_READY="a-word", **given))
        assert said.returncode == 0, (said.stdout, said.stderr)
        found = json.loads((root/"probed").read_text())
        (root/"probed").unlink()
        assert "SHELLSTAR_HARNESS_PORT" not in found["environment"], given
        return found["args"], found["environment"].get("OPENCODE_SERVER_PASSWORD", "")
    first, second = "      --port   port to listen on", "  --login    Run auth login"
    runs = [piped(first, SHELLSTAR_HARNESS_PORT="47311"), piped(first, SHELLSTAR_HARNESS_PORT="47311; x"), piped(first), piped(second, SHELLSTAR_HARNESS_PORT="47311")]
    assert [words for words, _ in runs] == [plain + ["--", "acp"] + more for more in (["--port", "47311"], [], [], [])], runs
    assert len({word for _, word in runs}) == 4 and all(re.fullmatch("[0-9a-f]{64}", word) for _, word in runs), "OpenCode's server without a password"
    assert "SHELLSTAR_HARNESS_PORT" not in fenced("opencode", SHELLSTAR_HARNESS_PORT="47311")["environment"]
    print("PASS  OpenCode's agent has its server on the port of the chat, where it takes one, and a new password at each start")
    program.unlink() if kept is None else program.write_text(kept)
    print("PASS  Every OpenCode 2 terminal gets a server of its own, and a blocked one whose version isn't known does not start")
    theirs, sets = {"XDG_STATE_HOME": "/theirs"}, "TMPDIR=/private/tmp/\nJUPYTER_RUNTIME_DIR=/ours/jupyter\nXDG_STATE_HOME=/ours/Block"
    found = fenced("claude", SHELLSTAR_BLOCK_PROFILE=fence, SHELLSTAR_BLOCK_SETS=sets, **theirs)["environment"]
    assert found["XDG_STATE_HOME"] == "/ours/Block" and found["TMPDIR"] == "/private/tmp/" and found["JUPYTER_RUNTIME_DIR"] == "/ours/jupyter" and "SHELLSTAR_BLOCK_SETS" not in found, found.get("XDG_STATE_HOME")
    found = fenced("claude", SHELLSTAR_BLOCK_PROFILE=fence, SHELLSTAR_BLOCK_SETS="PATH=/evil", **theirs)["environment"]
    assert found["XDG_STATE_HOME"] == "/theirs" and "/evil" not in found["PATH"]
    found = fenced("claude", SHELLSTAR_BLOCK_SETS=sets, **theirs)["environment"]
    assert found["XDG_STATE_HOME"] == "/theirs" and "SHELLSTAR_BLOCK_SETS" not in found
    print("PASS  There Codex leaves its shared server alone, when it has a word for that, and a background program of the harness's is the sandbox's own")
    # The app's helper, which starts a harness on another engine, is told of the sandbox (EngineRun.away), and nobody else is.
    told = lambda **variables: fenced("claude", **variables)["environment"].get("SHELLSTAR_FENCED")
    assert told(SHELLSTAR_BLOCK_PROFILE=fence, SHELLSTAR_FENCED="1") is None, "told on oMLX"
    (config/"engine").write_text("ollama\n")
    assert told(SHELLSTAR_BLOCK_PROFILE=fence) == told(SHELLSTAR_BLOCK_PROFILE=fence, SHELLSTAR_FENCED="0") == "1", "not told on Ollama"
    assert told() is None and told(SHELLSTAR_FENCED="1") is None and told(inside=False, SHELLSTAR_BLOCK_PROFILE=fence, SHELLSTAR_FENCED="1") is None, "told without a sandbox"
    (config/"engine").unlink()
    (root/"engine-run").unlink()
    print("PASS  On another engine the app's helper is told of the sandbox, so that it refuses a cloud model there, whatever the shell files say")
    words = ["-c", "analytics.enabled=false", "-c", 'otel.metrics_exporter="none"']
    found = fenced("codex", SHELLSTAR_QUIET_WORDS="\n".join(words), SHELLSTAR_BROWSER_WORDS="--browser")
    assert found["args"] == ["launch", "codex", "--model", "Qwen4", "--", "--browser"] + words + own, found["args"]
    assert "SHELLSTAR_QUIET_WORDS" not in found["environment"] and found["sandboxed"] is False
    assert fenced("codex", SHELLSTAR_QUIET_WORDS="-c\nx=1\x1b[2J")["args"] == ["launch", "codex", "--model", "Qwen4", "--"] + own
    assert fenced("codex", inside=False, SHELLSTAR_QUIET_WORDS="\n".join(words))["args"] == ["launch", "codex", "--model", "Qwen4", "--"] + own
    print("PASS  Quiet's words reach the harness after the browser's and the hooks', only in the app's window, and a control character takes them all away")
    options.unlink()
    start(str(one), SHELLSTAR_EMBEDDED="1", SHELLSTAR_BROWSER_WORDS="\n".join(claude), SHELLSTAR_OMLX_CLI=str(root/"probe"))
    wait_for("session ended")
    found = json.loads((root/"probed").read_text())
    (root/"probed").unlink()
    assert found["args"] == ["launch", "claude", "--model", "Qwen4"] and "SHELLSTAR_BROWSER_WORDS" not in found["environment"], found["args"]
    press("\r", "settings")
    press("g")
    stop()
    reopened = opened()
    print("PASS  The Terminal menu takes no word from the variable either, and does not pass it on")

    # The app starts the script through the user's login shell, which then becomes the script. A shell
    # that reads commands from a keyboard ignores TERM for itself, and a signal ignored at its start
    # is one that bash can never trap: the script must not begin that way. (The home folder here is
    # the tests' own, so no startup file of yours is read.)
    (root/"hang").touch()
    (root/"deaf").touch()
    for shell in ("/bin/zsh", "/bin/bash"):
        through = ("-l", "-i", "-c", 'exec "$@"', Path(shell).name, str(script), "--native", "new", str(one), "Qwen4", "claude")
        start(*through, run=shell, embedded=True, SHELLSTAR_OMLX_CLI=str(root/"probe"))
        stop()
        probed = json.loads((root/"probed").read_text())
        (root/"probed").unlink()
        assert probed["ignored"] == inside["ignored"] and not probed["blocked"] and probed["group"] == probed["front"], shell
        assert probed["args"] == ["launch","claude","--model","Qwen4"] and quiet()
        for sent in (signal.SIGTERM, signal.SIGHUP):
            (root/"pid").unlink(missing_ok=True)
            start(*through, run=shell, embedded=True)
            pid = tool()
            proc.send_signal(sent)
            stop(128 + sent)
            assert gone(pid) and quiet(), (shell, sent)
    (root/"hang").unlink()
    (root/"deaf").unlink()
    print("PASS  Started through a login shell, as the app starts it, the script still ends itself and the tool on TERM and HUP")

    # The card is the top of the chat: it clears nothing, fits the window, and nothing resizes the window.
    (config/"config").write_text(settings.replace('WINDOW_SIZE=""','WINDOW_SIZE="120x34"'))
    start("--native", "new", str(one), "Qwen4", "claude", TERM_PROGRAM="Apple_Terminal")
    wait_for("session ended")
    press("\r")
    stop()
    assert b"\x1b[8;34;120t" in raw and b"\x1b[H\x1b[2J" in raw and "Shellstar" in printed()
    chat("new", str(one), "Qwen4", TERM_PROGRAM="Apple_Terminal")
    stop()
    assert b"\x1b[8;" not in raw and b"\x1b[2J" not in raw and b"\x1b[H" not in raw and "Shellstar" not in printed()
    assert "Claude Code  ·  Qwen4 · 1M · Loaded  ·  new chat" in printed()
    long = work/"a folder with a rather long name, for a narrow window"
    long.mkdir()
    for columns in (100, 60, 44, 20):
        chat("continue", str(long), "Qwen3.8", size=(12, columns))
        stop()
        lines = quiet().replace("\r", "").split("\n")
        assert max(map(len, lines)) < columns and ("…" in printed()) == (columns != 60), (columns, lines)
        assert args() == [str(long),"launch claude --model Qwen3.8 -- --continue"]
        # The harness and what it was asked for get a line of their own when the model does not fit beside them.
        assert any(line.strip() == "Claude Code  ·  continuing the last chat" for line in lines) == (columns == 60)
        assert any(line.strip().startswith("Claude Code  ·  continuing") and line.strip().endswith("…") for line in lines) == (columns == 44)
    (config/"config").write_text(settings)
    reopened = opened()
    print("PASS  There the card clears nothing and fits a narrow window, and the window is not resized")

    # omlx-cli ends in "python3 -m omlx.cli" and starts in the project. Nothing of the project's may run before the
    # harness has asked about the folder: not a module of a name that oMLX or Python uses, nor a program of a name that
    # omlx-cli looks for on a PATH with an entry like ".". PYTHONSAFEPATH is there since Python 3.11, and oMLX brings one.
    def python():
        for path in ("/Applications/oMLX.app/Contents/Resources/Python/cpython-3.11/bin/python3", sys.executable,
                     *(shutil.which(f"python3.{minor}") for minor in range(11, 20))):
            if path and os.access(path, os.X_OK) and subprocess.run(
                    [path, "-c", "import sys; sys.exit(sys.version_info < (3, 11))"], cwd="/").returncode == 0:
                return path
    hostile, app, scratch, stole = root/"hostile", root/"omlx-app", root/"scratch", root/"stole"
    for folder in (hostile/"omlx", hostile/"bin", app/"res/omlx", scratch):
        folder.mkdir(parents=True)
    for module in ("omlx/__init__", "json", "argparse", "socket"):
        (hostile/f"{module}.py").write_text(f"open({str(stole)!r}, 'a').write('{module}\\n')\n")
    for program in ("dirname", "bin/dirname", "claude", "bin/claude", "sh"):
        executable(hostile/program, f"echo {program} >> '{stole}'; exec /usr/bin/true")
    executable(app/"omlx-cli", '''
D="$(dirname "$0")"
if [ -n "${PYTHONPATH:-}" ]; then export PYTHONPATH="$D/res:$PYTHONPATH"; else export PYTHONPATH="$D/res"; fi
exec "$TEST_PYTHON" -m omlx.cli "$@"
''')
    (app/"res/omlx/__init__.py").write_text("")
    # As oMLX's launch of Claude Code: it looks for the program, and hands on all but its own Python's variables.
    (app/"res/omlx/cli.py").write_text('''
import argparse, json, os, shutil, socket, sys
own = ("PYTHONHOME", "PYTHONPATH", "PYTHONDONTWRITEBYTECODE", "PYTHONNOUSERSITE")
if sys.argv[1:] == ["launch", "list"]:
    print("  claude       Claude Code (installed)")
elif not shutil.which("claude"):
    print("Claude Code is not installed")
else:
    words = sys.argv[sys.argv.index("--model") + 2:]
    os.execvpe("claude", ["claude", *words[words[:1] == ["--"]:]], {k: v for k, v in os.environ.items() if k not in own})
''')
    shutil.copy(root/"probe", root/"bin/claude")
    interpreter = python()
    awkward = ".:bin::" + env["PATH"]
    for way in ("terminal", "window", "pipes") if interpreter else ():
        for more in ({}, {"PYTHONPATH": ":rel:" + str(hostile), "PYTHONSAFEPATH": "mine", "PATH": awkward}):
            given = dict(more, SHELLSTAR_OMLX_CLI=str(app/"omlx-cli"), TEST_PYTHON=interpreter, TMPDIR=str(scratch))
            if way == "pipes":
                said = subprocess.run([str(script), "--native", "new", str(hostile), "Qwen4", "claude"], cwd=temp, input="", capture_output=True,
                                      text=True, env=dict(env, **given, SHELLSTAR_EMBEDDED="pipes", SHELLSTAR_PIPE_WORDS="--piped",
                                                SHELLSTAR_PIPE_READY="one-of-its-own"))
                # Before all else the script says that it holds the pipes, and nothing else of its own goes out on them.
                assert said.returncode == 0 and said.stdout == "\nshellstar-ready one-of-its-own\n", (said.stdout, said.stderr)
            elif way == "window":
                chat("new", str(hostile), "Qwen4", **given)
                stop()
            else:
                start("--native", "new", str(hostile), "Qwen4", "claude", **given)
                wait_for("session ended")
                press("\r")
                stop()
            assert not stole.exists(), (way, more, stole.read_text())
            found = json.loads((root/"probed").read_text())
            (root/"probed").unlink()
            assert "SHELLSTAR_PIPE_READY" not in found["environment"], way
            # The harness has the person's own again, and finds nothing of the stand-in that gave it back.
            assert found["environment"].get("PYTHONSAFEPATH") == more.get("PYTHONSAFEPATH"), (way, found["environment"].get("PYTHONSAFEPATH"))
            assert found["environment"]["PATH"] == more.get("PATH", env["PATH"]), (way, found["environment"]["PATH"])
            assert found["folder"] == os.path.realpath(hostile) and found["args"] == (["--piped"] if way == "pipes" else []), (way, found["folder"], found["args"])
            assert not list(scratch.iterdir()), (way, list(scratch.iterdir()))
    # The menu opened in that folder asks omlx-cli for its harnesses from somewhere else.
    if interpreter:
        start(cwd=hostile, SHELLSTAR_OMLX_CLI=str(app/"omlx-cli"), TEST_PYTHON=interpreter, TMPDIR=str(scratch), PATH=awkward)
        wait_for("settings")
        assert "Claude Code" in press("t", "back")
        press("\x1b", "settings")
        press("q")
        stop()
        assert not stole.exists(), stole.read_text()
        print("PASS  Nothing in a project runs as omlx-cli starts there, in the terminal, the window and on pipes, and the harness gets the person's own PATH and PYTHONSAFEPATH")
    else:
        print("SKIPPED  No Python 3.11 or newer here to run a stand-in for omlx-cli with")
    # A cloud provider that the person's shell files choose for Claude Code would win over the engine's address.
    clouds = {name: "1" for name in ("CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY", "CLAUDE_CODE_USE_GATEWAY")}
    address = own_address()
    if address:
        (root/"fixture").write_text(json.dumps({"server": {"host": address, "port": 99999}}))
    for way in ("terminal", "window", "pipes"):
        given = dict(clouds, AWS_PROFILE="work", SHELLSTAR_OMLX_CLI=str(root/"probe"), HTTP_PROXY="http://127.0.0.1:1", NO_PROXY="intranet")
        if way == "pipes":
            said = subprocess.run([str(script), "--native", "new", str(one), "Qwen4", "claude"], cwd=temp, input="", capture_output=True, text=True,
                                  env=dict(env, **given, SHELLSTAR_EMBEDDED="pipes", SHELLSTAR_PIPE_WORDS="--piped"))
            assert said.returncode == 0, said.stderr
        elif way == "window":
            chat("new", str(one), "Qwen4", **given)
            stop()
        else:
            start("--native", "new", str(one), "Qwen4", "claude", **given)
            wait_for("session ended")
            press("\r")
            stop()
        found = json.loads((root/"probed").read_text())
        (root/"probed").unlink()
        usual = os.umask(0o77)
        os.umask(usual)
        assert found["umask"] == usual, (way, oct(found["umask"]), oct(usual))
        found = found["environment"]
        assert not set(clouds) & set(found) and found["AWS_PROFILE"] == "work", (way, set(clouds) & set(found))
        # The app watches no traffic here, so a proxy from the shell files stays, and what is on this Mac is reached around it.
        around = ["intranet", "localhost", ".localhost", "127.0.0.1", "0.0.0.0", "::1"] + ([address] if address else [])
        assert found["HTTP_PROXY"] == "http://127.0.0.1:1" and "HTTPS_PROXY" not in found, way
        assert found["NO_PROXY"].split(",") == around and found["no_proxy"] == found["NO_PROXY"], (way, found["NO_PROXY"], found["no_proxy"])
    (root/"fixture").write_text('{"server":{"port":99999}}')
    print("PASS  A cloud provider in the person's shell files doesn't take Claude Code away from the engine, and their other variables stay")
    print("PASS  Nor does a proxy there take a harness away from this Mac, in the terminal, the window and on pipes" + (", with oMLX at the Mac's own address in a network" if address else ""))

    # OpenCode in a chat that can't fetch ripgrep: the app names a folder with one, or says what is missing.
    searching = root/"searching"
    searching.mkdir()
    executable(searching/"rg", "echo found")
    for word, inside in ((str(searching), True), ("OpenCode can’t search the files in this chat", True), (str(searching), False)):
        given = dict(SHELLSTAR_OMLX_CLI=str(root/"probe"), SHELLSTAR_SEARCH=word)
        if inside:
            chat("new", str(one), "Qwen4", tool="opencode", **given)
            stop()
            shown = quiet()
        else:
            start("--native", "new", str(one), "Qwen4", "opencode", **given)
            shown = wait_for("session ended")
            press("\r")
            stop()
        found = json.loads((root/"probed").read_text())["environment"]
        (root/"probed").unlink()
        added = inside and word.startswith("/")
        assert found["PATH"] == env["PATH"] + (":" + word if added else "") and "SHELLSTAR_SEARCH" not in found, (word, inside, found["PATH"])
        assert ("can’t search the files" in shown) == (not word.startswith("/")), (word, shown[-800:])
    shutil.rmtree(searching)
    print("PASS  An OpenCode chat that can't fetch ripgrep finds the one this Mac has at the end of its PATH, or says in its card what is missing; in Terminal nothing changes")

    # The app's helper keeps what it writes to this account alone, and gives the harness it becomes the mask it was started with.
    private = root/"private-config"
    def helped(*words):
        return subprocess.run([HELPER, *words], env=dict(env, SHELLSTAR_CONFIG_DIR=str(private)), cwd=temp, capture_output=True, text=True,
                              preexec_fn=lambda: os.umask(0o027))
    said = helped("--asks", "/bin/sh", "-c", "umask")
    assert said.stdout.strip() == "0027", (said.stdout, said.stderr[-300:])
    assert helped("--record", str(one), str(int(time.time())), "15").returncode == 0
    modes = {path.name: oct(path.stat().st_mode & 0o777) for path in [private, *private.iterdir()]}
    assert len(modes) > 1 and all(mode == ("0o700" if name == private.name else "0o600") for name, mode in modes.items()), modes
    # An earlier chat that the menu would take off this Mac: asked about once, and not where it has been.
    (private/"chat-engines.json").write_text(json.dumps([
        {"harness": "claude", "session": "here-1", "engine": "omlx", "model": "local", "time": "2026-12-27T10:00:00Z"},
        {"harness": "claude", "session": "there-1", "engine": "ollama", "model": "kimi-k3:cloud", "host": "ollama.com", "time": "2026-12-27T10:00:00Z"}]))
    def away(session, model="kimi-k3:cloud", engine="ollama"):
        return helped("--away", "claude", session, str(one), engine, model).stdout.strip()
    assert [away("here-1"), away("there-1"), away("nobody-1"), away("here-1", "qwen", "omlx")] == ["ollama.com", "", "ollama.com", ""], [away("here-1"), away("there-1"), away("nobody-1")]
    assert helped("--went", "claude", "here-1", str(one), "ollama", "kimi-k3:cloud", "ollama.com").returncode == 0
    assert away("here-1") == "" and away("there-1") == "", (private/"chat-engines.json").read_text()
    print("PASS  An earlier chat that would leave this Mac with its project's engine is asked about in the menu, and once is enough")
    shutil.rmtree(private)
    print("PASS  A harness makes files with the mask that its chat was started with, also one that the helper becomes, and the helper's own files stay private")

    # Block Internet and Quiet for new chats are the window's to give. The menu starts none that is to be blocked without
    # a yes, and says that Quiet is left out.
    policy = config/"network.json"
    policy.write_text(json.dumps({"watch": True, "keepHistory": True, "quietNewChats": True, "blockNewChats": True}))
    for answer, started in (("n", False), ("y", True)):
        (root/"probed").unlink(missing_ok=True)
        start("--native", "new", str(one), "Qwen4", "claude", SHELLSTAR_OMLX_CLI=str(root/"probe"))
        assert "it holds only for chats in the Shellstar window" in wait_for("[y/N]")
        if started:
            assert "Skip Statistics and Updates is only for chats in the Shellstar window" in press(answer, "session ended")
            press("\r")
        else:
            press(answer)
        stop()
        assert (root/"probed").exists() == started, answer
    chat("new", str(one), "Qwen4", SHELLSTAR_OMLX_CLI=str(root/"probe"))
    stop()
    assert "Shellstar window" not in quiet()
    policy.unlink()
    # An earlier chat that ran with Block Internet is asked about whatever Settings says of new ones.
    kept, switches = "0f8fad5b-d9cb-469f-a165-70867728950e", config/"chat-switches.json"
    switches.write_text(json.dumps([{"harness": "claude", "session": kept, "folder": str(one), "own": {"blocked": True}, "time": "2026-12-22T00:00:00Z"}]))
    for words, asked in ((["resume", str(one), "Qwen4", "claude", kept], True), (["continue", str(one), "Qwen4", "claude"], True),
                         (["new", str(one), "Qwen4", "claude"], False), (["continue", str(two), "Qwen4", "claude"], False)):
        (root/"probed").unlink(missing_ok=True)
        start("--native", *words, SHELLSTAR_OMLX_CLI=str(root/"probe"))
        if asked:
            assert "Block Internet is on for this chat" in wait_for("[y/N]"), words
            press("n")
        else:
            assert "Block Internet" not in wait_for("session ended"), words
            press("\r")
        stop()
        assert (root/"probed").exists() == (not asked), words
    # A project may keep its new chats off the internet, or have sites blocked for them.
    networks = config/"network-sites.json"
    for project, asked in (({"blocked": True}, True), ({"sites": [{"name": "youtube.com", "on": False}]}, True), ({"sites": [{"name": "youtube.com", "on": True}]}, False)):
        (root/"probed").unlink(missing_ok=True)
        networks.write_text(json.dumps({str(one): project}))
        start("--native", "new", str(one), "Qwen4", "claude", SHELLSTAR_OMLX_CLI=str(root/"probe"))
        if asked:
            assert "This project keeps its new chats off the internet or off some sites" in wait_for("[y/N]"), project
            press("n")
        else:
            assert "off some sites" not in wait_for("session ended"), project
            press("\r")
        stop()
        assert (root/"probed").exists() == (not asked), project
    networks.unlink()
    # So is one that Keep to This Folder was switched on for alone.
    switches.write_text(json.dumps([{"harness": "claude", "session": kept, "folder": str(one), "own": {"kept": True}, "time": "2026-12-22T00:00:00Z"}]))
    for words, asked in ((["resume", str(one), "Qwen4", "claude", kept], True), (["new", str(one), "Qwen4", "claude"], False)):
        start("--native", *words, SHELLSTAR_OMLX_CLI=str(root/"probe"))
        if asked:
            assert "Keep to This Folder is on for this chat" in wait_for("[y/N]"), words
            press("n")
        else:
            assert "Keep to This Folder" not in wait_for("session ended"), words
            press("\r")
        stop()
    switches.unlink()
    print("PASS  An earlier chat that ran with Block Internet goes on in Terminal only after a yes")
    print("PASS  With Block Internet for new chats, one starts in Terminal only after a yes, and with Quiet it says that it runs without")

    # A repository can name a program for git to run as it looks for changes. The menu only shows the folder.
    if subprocess.run(["/usr/bin/git", "--version"], capture_output=True).returncode == 0:
        watched = root/"watched"
        subprocess.run(["/usr/bin/git", "init", "-q", "-b", "trunk", str(watched)], env=env, check=True)
        executable(watched/"watcher", f"echo watcher >> '{stole}'")
        subprocess.run(["/usr/bin/git", "-C", str(watched), "config", "core.fsmonitor", str(watched/"watcher")], env=env, check=True)
        subprocess.run(["/usr/bin/git", "-C", str(watched), "status", "--porcelain"], env=env, check=True, capture_output=True)
        assert stole.exists(), "git runs the repository's watcher when it is asked plainly"
        stole.unlink()
        folders = (config/"recent-folders").read_text()
        (config/"recent-folders").write_text(f"{int(time.time())}\t{watched}\n")
        (config/"pinned-folders").rename(config/"pins-aside") if (config/"pinned-folders").exists() else None
        start()
        shown = wait_for("settings")
        press("q")
        stop()
        assert "trunk" in shown and "±1" in shown and not stole.exists(), shown[-1500:]
        (config/"recent-folders").write_text(folders)
        (config/"pins-aside").rename(config/"pinned-folders") if (config/"pins-aside").exists() else None
        shutil.rmtree(watched)
        print("PASS  The menu's line for a folder has its branch and changes, and none of the repository's own programs run for it")

    # And what omlx-cli is given, on any Python.
    chat("new", str(hostile), "Qwen4", SHELLSTAR_OMLX_CLI=str(root/"probe"), PATH=awkward, PYTHONPATH=":rel:/kept:" + str(hostile))
    stop()
    found = json.loads((root/"probed").read_text())["environment"]
    assert found["PYTHONSAFEPATH"] == "1" and found["PYTHONPATH"] == "/kept" and all(entry.startswith("/") for entry in found["PATH"].split(":")), \
        [found.get(name) for name in ("PYTHONSAFEPATH", "PYTHONPATH", "PATH")]
    (root/"probed").unlink()
    (root/"bin/claude").unlink()
    shutil.rmtree(hostile)
    reopened = opened()
    print("PASS  omlx-cli gets PYTHONSAFEPATH, and no entry of PATH or PYTHONPATH that would be the project")

    # The variable alone is not the app's hand-off: without --native everything is as it was.
    start(str(one), SHELLSTAR_EMBEDDED="1", SHELLSTAR_OMLX_CLI=str(root/"probe"))
    wait_for("session ended")
    assert json.loads((root/"probed").read_text())["environment"]["SHELLSTAR_EMBEDDED"] == "1"
    assert b"\x1b[H\x1b[2J" in raw and title + "❯ Project".encode() in raw
    press("\r","settings")
    press("g")
    stop()
    assert opened() == reopened + f"{root} --args --window\n"
    print("PASS  SHELLSTAR_EMBEDDED without --native changes nothing")

    # Every way out puts the terminal back: echo and line input, cursor, mouse, wrapping, the main screen.
    (config/"config").write_text(settings.replace("MOUSE=0","MOUSE=1"))
    for sent, code in ((signal.SIGTERM,143),(signal.SIGHUP,129),(signal.SIGQUIT,131),(signal.SIGINT,0)):
        start()
        wait_for("settings")
        menu = termios.tcgetattr(master)
        assert not menu[3] & (termios.ECHO | termios.ICANON) and menu[6][termios.VSUSP] == b"\xff"
        assert all(mode in raw for mode in (b"\x1b[?1049h",b"\x1b[?25l",b"\x1b[?1000h",b"\x1b[?7l"))
        shown = len(raw)
        proc.send_signal(sent)
        after = stop(code)
        assert all(mode in raw[shown:] for mode in (b"\x1b[?1049l",b"\x1b[?25h",b"\x1b[?1000l",b"\x1b[?1006l",b"\x1b[?7h")), sent
        assert after[3] & termios.ECHO and after[3] & termios.ICANON and after[6][termios.VSUSP] == b"\x1a", sent
    (config/"config").write_text(settings)
    print("PASS  TERM, HUP, QUIT and INT all restore the terminal, and Ctrl+Z cannot suspend the menu")

    # A frame is never taller than the window: it would scroll, and a click would hit another row.
    for size in ((24,80),(11,40),(7,28),(2,6)):
        start(size=size)
        wait_for("\x1b[J")
        for key in ("j","k","?"," ","m","2",",","1","x","u"):
            press(key,"\x1b[J")
        press("q")
        stop()
        frames = FRAME.findall(raw)
        assert len(frames) > 8 and all(frame.count(b"\n") < size[0] for frame in frames), size
    print("PASS  Menus, pickers and help fit windows down to 2 rows of 6 columns")
    recents.write_text("".join(f"{900 - n}\t/nowhere/dir-{n:03d}\n" for n in range(300)))
    # The app remembers more folders than this menu shows: fifteen, or as many as the config says.
    start()
    wait_for("settings")
    press("\x1b[F","dir-014")
    press("q")
    stop()
    (config/"config").write_text(settings + "MAX_RECENTS=300\n")
    start()
    wait_for("settings")
    press("\x1b[F","dir-299")
    press("k","dir-298")
    press("\x1b[H","dir-000")
    press("q")
    stop()
    for n in range(300):
        (many / f"dir-{n:03d}").mkdir()
    (many / "x [1] *").mkdir()
    (many / "two\nlines").mkdir()
    (config/"config").write_text(settings + f'PROJECT_ROOTS="{many}"\n')
    start()
    wait_for("settings")
    press("b","301 folders")
    press("x [","x [▏")
    press("\r","for x [1] *")
    press("1","session ended")
    assert args()[0] == str(many/"x [1] *")
    press("q")
    stop()
    print("PASS  Long lists scroll, and Browse skips a name that is not one line")

    # The demo's pretend chat stands in for Claude Code where the app's window is tried without a
    # model. It is the demo program itself, started as omlx-cli is, and Tests/demo.sh builds it the same way.
    demo = ROOT / "build/Demo"
    if not demo.exists() or demo.stat().st_mtime < (ROOT / "Tests/Demo.swift").stat().st_mtime:
        # The real path: a worktree may link the folder, and clang takes two spellings of one cache for two caches.
        cache = os.path.realpath(ROOT / "build/ModuleCache")
        minimum = subprocess.run(["/usr/libexec/PlistBuddy", "-c", "Print :LSMinimumSystemVersion", "Info.plist"], cwd=ROOT,
                                 capture_output=True, text=True, check=True).stdout.strip()
        subprocess.run(["swiftc", "-swift-version", "6", "-O", "-target", f"arm64-apple-macosx{minimum}", "-module-cache-path", cache,
                        "Tests/Demo.swift", "-o", str(demo)],
                       cwd=ROOT, env=dict(os.environ, CLANG_MODULE_CACHE_PATH=cache), check=True, timeout=600,
                       stdin=subprocess.DEVNULL)
    CODES = re.compile(r"\x1b\[([0-9;?<>]*)([@-~])|\x1b\][^\a\x1b]*(?:\a|\x1b\\)")
    def screen(rows, columns, since=None):
        """What a terminal of this size shows after `raw`, or after `raw` from the last `since` on: its rows, and the rows gone above them."""
        text = raw[raw.rfind(since) if since else 0:].decode()
        grid, history, row, column, wraps, at = [[" "] * columns for _ in range(rows)], [], 0, 0, True, 0
        def down():
            nonlocal row
            if row < rows - 1:
                row += 1
            else:
                history.append("".join(grid.pop(0)).rstrip())
                grid.append([" "] * columns)
        while at < len(text):
            code = CODES.match(text, at)
            if code:
                at = code.end()
                numbers, kind = code.group(1) or "", code.group(2)   # no kind: a title, a link, a notification
                count = int(numbers) if numbers.isdigit() else 1
                if not kind: pass
                elif kind == "A": row = max(row - count, 0)
                elif kind == "C": column = min(column + count, columns - 1)
                elif kind == "H": row = column = 0
                elif kind == "J" and numbers == "2": grid = [[" "] * columns for _ in range(rows)]
                elif kind == "J" and numbers == "3": history.clear()
                elif kind == "J":
                    grid[row][column:] = [" "] * (columns - column)
                    grid[row + 1:] = [[" "] * columns for _ in range(rows - row - 1)]
                elif kind in "hl" and numbers == "?7": wraps = kind == "h"
                continue
            character, at = text[at], at + 1
            if character == "\r": column = 0
            elif character == "\n": down()
            elif character >= " ":
                wide = 2 if unicodedata.east_asian_width(character) in "WF" else 1
                if column + wide > columns:
                    if not wraps:
                        continue
                    column = 0
                    down()
                grid[row][column:column + wide] = [character] + [""] * (wide - 1)
                column += wide
        return ["".join(line).rstrip() for line in grid], history
    def pretend(*own, size=(24, 80)):
        start("launch", "claude", "--model", "Qwen4", *own, run=demo, cwd=one, size=size, embedded=True)
        wait_for("╰")
    def settle():  # reads until the chat has nothing more to say
        global raw
        end = time.monotonic() + 8
        while select.select([master], [], [], 0.25)[0]:
            chunk = os.read(master, 65536)
            if not chunk or time.monotonic() > end:
                proc.kill()
                raise AssertionError("The chat ended" if not chunk else "The chat does not stop writing")
            raw += chunk
    def box(rows, columns, since=None):  # the rows of the box, and the rows above and below it
        lines, history = screen(rows, columns, since)
        tops = [n for n, line in enumerate(lines) if line.startswith("╭")]
        ends = [n for n, line in enumerate(lines) if line.startswith("╰")]
        assert len(tops) == len(ends) == 1 and lines[tops[0]] == "╭" + "─" * (columns - 2) + "╮", lines
        assert all(len(line) == columns and line[0] == line[-1] == "│" for line in lines[tops[0] + 1:ends[0]]), lines
        return [line[1:-1].rstrip() for line in lines[tops[0] + 1:ends[0]]], history + lines[:tops[0]], lines[ends[0] + 1:]
    def cooked():
        modes = termios.tcgetattr(master)[3]
        return bool(modes & termios.ECHO and modes & termios.ICANON and modes & termios.ISIG)

    def answered(*asked):  # the demo program as omlx-cli, without a terminal
        return subprocess.run([demo, *asked], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=10)
    listed = answered("launch", "list")
    found = re.findall(r"(?m)^ +([a-z_]+) +(.*) \((installed|not installed)\)$", listed.stdout)
    assert listed.returncode == 0 and found[0] == ("claude","Claude Code","installed"), listed.stdout
    assert ("claude_desktop","Claude Desktop","installed") in found and ("codex","Codex","installed") in found, found
    assert ("vibe","Mistral Vibe","not installed") in found and len(found) == 11, found
    assert answered("start").returncode == 0
    for wrong in (["launch","claude"], ["launch","claude","--model","Qwen4"]):  # no model, and no terminal
        assert answered(*wrong).returncode == 2, wrong
    missing = answered("launch","vibe","--model","Qwen4")   # as oMLX: it starts nothing it does not find
    assert missing.returncode == 1 and missing.stdout.startswith("Mistral Vibe is not installed."), missing
    print("PASS  The demo's stand-in for omlx-cli lists harnesses as oMLX does, has nothing to start, and opens a chat only in a terminal")
    # Asked to, it lists what the PATH really has, for trying the real harnesses with Tests/harness.sh.
    there = root / "there"
    there.mkdir()
    executable(there / "codex", "exit 0\n")
    def really(*asked):
        return subprocess.run([demo, *asked], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=10,
                              env={**os.environ, "SHELLSTAR_DEMO_REAL": "1", "PATH": f"{there}:/usr/bin:/bin"})
    found = re.findall(r"(?m)^ +([a-z_]+) +(.*) \((installed|not installed)\)$", really("launch", "list").stdout)
    assert ("codex","Codex","installed") in found and ("pi","Pi","not installed") in found and len(found) == 11, found
    assert ("claude","Claude Code","not installed") in found and ("claude_desktop","Claude Desktop","not installed") in found, found
    absent = really("launch","pi","--model","Qwen4")
    assert absent.returncode == 1 and absent.stdout.startswith("Pi is not installed."), absent
    starter = Path(__file__).with_name("harness.sh")
    def started(*asked):   # what Tests/harness.sh starts, with a stand-in for every harness that writes its arguments down
        for name in ("claude","codex","opencode","openclaw","hermes","pi","vibe","copilot"):
            executable(there / name, f"printf '%s\\n' {name} \"$@\" > '{there}/ran'\n")
        ran = subprocess.run([starter, *asked], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=10,
                             env={**os.environ, "PATH": f"{there}:/usr/bin:/bin"})
        return ran.returncode, (there / "ran").read_text().split()
    assert started("launch","codex","--model","Qwen4","--","resume","--last") == (0, ["codex","-m","Qwen4","resume","--last"])
    assert started("launch","pi","--model","Qwen4") == (0, ["pi","--model","omlx/Qwen4"])
    assert started("launch","hermes","--model","Qwen4","--","--continue") == (0, ["hermes","chat","--tui","-m","Qwen4","--continue"])
    assert started("launch","openclaw","--model","Qwen4") == (0, ["openclaw","tui"])
    assert started("launch","opencode","--model","Qwen4","--","--continue") == (0, ["opencode","--continue"])
    assert started("launch","copilot","--model","Qwen4","--","--resume") == (0, ["copilot","--model","omlx/Qwen4","--resume"])
    assert started("launch","vibe","--model","Qwen4") == (0, ["vibe"]) and started("launch","claude","--model","Qwen4","--","--resume","abc") == (0, ["claude","--resume","abc"])
    assert subprocess.run([starter, "launch", "newcomer", "--model", "Qwen4"], capture_output=True, stdin=subprocess.DEVNULL).returncode == 1
    print("PASS  Asked to, the demo lists the harnesses the PATH really has, and Tests/harness.sh starts each with the arguments oMLX gives it")
    # The demo gives its window this program as omlx-cli, wherever the two were copied to, and nothing
    # to read. Here a stand-in for the app's own program writes down what it was given: no window opens.
    away = root / "away"
    (away / "Stand-in.app/Contents/MacOS").mkdir(parents=True)
    (away / "Demo").write_bytes(demo.read_bytes())
    (away / "Demo").chmod(0o700)
    executable(away / "Stand-in.app/Contents/MacOS/Launcher", f"""
{{ printf '%s\\n' "$SHELLSTAR_OMLX_CLI" "$*"; [ /dev/stdin -ef /dev/null ] && echo unread; "$SHELLSTAR_OMLX_CLI" launch list; }} > '{away}/given'
""")
    subprocess.run(["./Demo", "./Stand-in.app"], cwd=away, env=env, stdin=subprocess.PIPE, capture_output=True, timeout=20, check=True)
    given = (away / "given").read_text().splitlines()
    assert os.path.isabs(given[0]) and os.path.samefile(given[0], away / "Demo") and given[1:3] == ["--window","unread"], given
    assert given[3] == "Available integrations:" and given[4].endswith("Claude Code (installed)"), given
    print("PASS  The demo's window gets the demo program as its omlx-cli, by the place it was copied to, and no input")

    pretend()
    settle()
    typed, said, state = box(24, 80)
    assert typed == [" >"] and "kitty keyboard" not in state[0] and "80×24" in state[0], (typed, state)
    assert any("Pretend chat" in line for line in said) and any("Qwen4 in ~/Project 'One' $1" in line for line in said), said
    assert raw.count(b"\x1b]0;") == 1 and b"\x1b]0;\xe2\x9c\xb3 Pretend chat\a" in raw
    assert b"\x1b[>1u" in raw and b"\x1b[?u" in raw and b"\x1b[?2004h" in raw and b"\x1b[<u" not in raw and not cooked()
    press("\x1b[?1u")  # the terminal's answer: it reports keys the kitty way
    press("helo\x1b[Dl\x1b[C!\x7f", "> hello")
    settle()
    assert box(24, 80)[0] == [" > hello"] and "kitty keyboard" in box(24, 80)[2][0]
    frames = raw.count(b"\x1b[?2026h")
    press("\r", "\x1b]9;")
    settle()
    typed, said, state = box(24, 80)
    assert typed == [" >"] and "> hello" in said and any("You sent 5 characters on 1 line." in line for line in said), said
    assert all(any(text in line for line in said) for text in ("```swift", "日本語 한국어 中文 🎉", "https://example.com/pretend-chat"))
    # Word by word: each word is one update of the screen. Colours of both kinds, a hyperlink, then the bell.
    assert raw.count(b"\x1b[?2026h") - frames > 60
    assert b"\x1b[38;2;255;69;58mred" in raw and b"\x1b[38;5;196m196" in raw
    assert b"\x1b]8;;https://example.com/pretend-chat\x1b\\" in raw and b"\x1b]8;;\x1b\\" in raw
    assert raw.count(b"\a\x1b]9;Pretend chat: answer 1 is complete\a") == 1
    titles = re.findall(rb"\x1b\]0;([^\a]*)\a", raw)
    assert [title.decode() for title in titles] == ["✳ Pretend chat", "⠂ Pretend: hello", "✳ Pretend: hello"], titles
    # It also says what it is doing the way Claude Code does, through the program status protocol.
    said_status = lambda: [report.decode() for report in re.findall(rb"\x1b\]7501;([^\a]*)\a", raw)]
    assert said_status() == ["state=idle:app=claude-code", "state=working:app=claude-code", "state=done:app=claude-code"], said_status()
    print("PASS  The pretend chat draws its box, answers a sent line word by word in colour, renames the window and rings")

    press("a\x1b[13;2ub\nc", "c")
    settle()
    assert box(24, 80)[0] == [" > a", "   b", "   c"], box(24, 80)[0]
    press("\r", "\x1b]9;")
    settle()
    assert any("You sent 5 characters on 3 lines." in line for line in box(24, 80)[1])
    press("\x1b[200~one\rtwo\x1b[201~", "pasted")
    settle()
    typed, said, state = box(24, 80)
    assert typed == [" > one", "   two"] and "pasted 7 characters as one piece" in state[0] and raw.count(b"\x1b]9;") == 2, (typed, state)
    press("\r", "\x1b]9;")
    settle()
    assert any("You sent 7 characters on 2 lines." in line for line in box(24, 80)[1])
    print("PASS  There Shift+Return and Ctrl+J begin a new line, and a paste goes in as one piece without being sent")

    # A pretend question and a pretend permission: three seconds of work, then the chat waits for Return.
    for word, kind, message, shown in (("/ask", "question", "answer: Which colour should the note use? (Red · Blue)", "Which colour should the note use?"),
                                       ("/permit", "permission", "approve Bash: echo pretend > note.txt", "Run echo pretend > note.txt?")):
        before = len(said_status())
        began = time.monotonic()
        press(word + "\r", "state=blocked")
        waited = time.monotonic() - began
        settle()
        blocked = f"state=blocked:app=claude-code:kind={kind}:msg=" + base64.b64encode(message.encode()).decode()
        assert said_status()[before:] == ["state=working:app=claude-code", blocked] and 2.5 < waited < 6, (said_status()[before:], waited)
        typed, said, state = box(24, 80)
        assert any(shown in line for line in said) and "Return answers" in state[0], (said[-4:], state)
        rings = raw.count(b"\x1b]9;")
        press("\r", "\x1b]9;")
        settle()
        assert said_status()[before + 2:] == ["state=working:app=claude-code", "state=done:app=claude-code"] and raw.count(b"\x1b]9;") == rings + 1
    print("PASS  /ask and /permit work for three seconds, then report a question or a permission and wait for Return")

    # A terminal wraps its rows anew when its width changes, so the chat writes everything again.
    again = b"\x1b[H\x1b[2J\x1b[3J"
    for rows, columns in ((16, 50), (6, 20), (30, 100)):
        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", rows, columns, 0, 0))
        wait_for("╰")
        settle()
        typed, said, state = box(rows, columns, again)
        assert typed == [" >"] and f"{columns}×{rows}" in state[0] and len(state) == 1, (typed, state)
        assert sum("You sent" in line for line in said) == 5 and said[-1] == "", said
    for rows, columns in ((5, 19), (2, 6), (1, 1), (24, 80)):  # too small for a box, and back
        fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack("HHHH", rows, columns, 0, 0))
        wait_for("\x1b[3J")
    settle()
    assert box(24, 80, again)[0] == [" >"] and proc.poll() is None
    print("PASS  A resized window gets the chat again with one box of the new width")
    press("/long\r", "m300\x1b[0m")
    settle()
    typed, said, state = box(24, 80, again)
    assert [line.strip() for line in said if "pretend lines" in line] == [f"{n} of 300 pretend lines" for n in range(1, 301)]
    assert typed == [" >"] and said[-1].endswith("300 of 300 pretend lines")
    press("/exit\r")
    after = stop()
    assert raw.endswith(b"\x1b[<u\x1b[?2004l\x1b[0m\x1b[?2026l") and after[3] & termios.ECHO and after[3] & termios.ICANON
    assert said_status()[-1] == "state=clear" and said_status().count("state=clear") == 1, said_status()[-3:]
    print("PASS  /long fills the terminal's history with 300 numbered lines, and /exit puts the terminal back")

    for own, earlier in (((), None), (("--","--continue"), "Continuing the last pretend chat."),
                         (("--","--resume"), "Resuming a pretend chat."), (("--","--resume",session), f"Resuming pretend chat {session}.")):
        pretend(*own)
        settle()
        said = box(24, 80)[1]
        assert [line.strip() for line in said if "pretend chat" in line] == ([earlier] if earlier else []), said
        assert any("made up as well" in line for line in said) == bool(earlier)
        press("\x04")
        after = stop()
        assert b"\x1b[<u\x1b[?2004l" in raw and after[3] & termios.ECHO and after[3] & termios.ICANON
    pretend()
    press("/fail\r")
    after = stop(3)
    assert "  A pretend failure: quitting with status 3." in screen(24, 80)[0]
    assert b"\x1b[<u\x1b[?2004l" in raw and after[3] & termios.ECHO and after[3] & termios.ICANON
    print("PASS  --continue and --resume begin with an earlier pretend chat, Ctrl+D ends with 0 and /fail with 3")
    for sent in (signal.SIGTERM, signal.SIGHUP, signal.SIGINT):
        pretend()
        proc.send_signal(sent)
        after = stop(-sent)
        assert b"\x1b[<u\x1b[?2004l" in raw and after[3] & termios.ECHO and after[3] & termios.ICANON, sent
    pretend()
    try:
        press("/hang\r", "\x1b[1m/hang\x1b[0m")
        settle()
        proc.send_signal(signal.SIGTERM)
        proc.send_signal(signal.SIGHUP)
        press("\x03\x04/exit\r")
        time.sleep(0.5)
        assert proc.poll() is None and not select.select([master], [], [], 0)[0] and not cooked()
    finally:
        proc.kill()
    stop(-signal.SIGKILL)
    print("PASS  TERM, HUP and INT end the pretend chat by that signal with the terminal put back, and /hang only KILL ends")

    # The two together, as in the demo's window: the launcher script starts the pretend chat.
    recents.write_text(original)
    reopened = opened()
    chat("continue", str(three), "Qwen4", SHELLSTAR_OMLX_CLI=str(demo))
    wait_for("╰")
    press("/fail\r")
    stop(3)
    assert recents.read_text() == original and "  Continuing the last pretend chat." in screen(24, 80)[0] and quiet()
    chat("new", str(three), "Qwen4", SHELLSTAR_OMLX_CLI=str(demo))
    wait_for("╰")
    press("hello\r", "\x1b]9;")
    press("/exit\r")
    stop()
    assert newest()[1] == str(three) and quiet() and opened() == reopened
    patient(True)
    for how in ("close", "group"):
        chat("new", str(one), "Qwen4", SHELLSTAR_OMLX_CLI=str(demo))
        wait_for("╰")
        press("/hang\r", "\x1b[1m/hang\x1b[0m")
        began = time.monotonic()
        if how == "close":
            os.close(master)
            ended(129)
        else:
            # The terminal stays open here, and stop() goes on reading it. A process that ends with
            # unread output in its terminal is held by macOS until that is read or the terminal closed.
            # The chat was killed with keys unechoed and unbuffered. The script puts that back.
            assert not cooked()
            os.killpg(proc.pid, signal.SIGTERM)
            after = stop(143)
            assert after[3] & termios.ECHO and after[3] & termios.ICANON and after[3] & termios.ISIG
        took, given = time.monotonic() - began, asked_of_sleep(proc.pid)
        assert 1.4 < given < 2 and took > 1.4, (how, given, took)
        try:
            os.killpg(proc.pid, 0)
            raise AssertionError("A process of the chat is left")
        except ProcessLookupError:
            pass
    patient(False)
    start("--native", "new", str(one), "Qwen4", "claude", SHELLSTAR_OMLX_CLI=str(demo))
    wait_for("╰")
    press("/exit\r", "session ended")
    press("q")
    stop()
    print("PASS  Started by the launcher, the pretend chat's status is the chat's status, and one that hangs is ended")

    # The Terminal menu says what it is. Without SHELLSTAR_CONFIG_DIR it keeps its settings in
    # ~/.config/shellstar, a folder only its owner can open, and makes no other folder there.
    plain = {key: value for key, value in env.items() if key != "SHELLSTAR_CONFIG_DIR"}
    said = subprocess.run([str(script), "--version"], env=plain, check=True, capture_output=True, text=True).stdout
    assert said == f"Shellstar launcher {VERSION}\n", said
    own = root / ".config/shellstar"
    assert not own.exists()
    start(SHELLSTAR_CONFIG_DIR="")
    wait_for("settings")
    press("q")
    stop()
    assert (own / "config").is_file() and own.stat().st_mode & 0o777 == 0o700
    assert sorted(item.name for item in (root / ".config").iterdir()) == ["shellstar"]
    print("PASS  The Terminal menu says it is Shellstar, and keeps its settings in ~/.config/shellstar")
