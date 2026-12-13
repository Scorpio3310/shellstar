"""Run the real Terminal menu in a disposable PTY without launching oMLX or Claude."""
from pathlib import Path
import fcntl
import json
import os
import pty
import re
import select
import struct
import subprocess
import tempfile
import termios
import time

import plistlib

ROOT = Path(__file__).resolve().parents[1]
VERSION = plistlib.loads((ROOT / "Info.plist").read_bytes())["CFBundleShortVersionString"]
APP = ROOT / f"build/Claude-oMLX-{VERSION}.app/Contents"
HELPER = APP / "MacOS/Launcher"
assert HELPER.is_file(), "Build the app first"
ANSI = re.compile(rb"\x1b(?:\[[0-9;?]*[a-zA-Z]|\][^\a]*\a)")
def executable(path, text):
    path.write_text("#!/bin/bash\n" + text)
    path.chmod(0o700)

with tempfile.TemporaryDirectory() as temp:
    root = Path(temp)
    one = root / "Project 'One' $1"
    two = root / "Projekt Čaj"
    config = root / "config"
    for directory in (one, two, config, root / "Contents/Resources", root / "Contents/MacOS", root / "bin"):
        directory.mkdir(parents=True)
    env = dict(os.environ, HOME=temp, TERM="xterm-256color", OCL_CONFIG_DIR=str(config),
               OCL_OMLX_CLI=str(root / "fake-omlx"), OCL_TEST_HELPER=str(HELPER),
               CLAUDE_CONFIG_DIR=str(root / "claude"), PATH=str(root / "bin") + ":/usr/bin:/bin:/usr/sbin:/sbin",
               LC_ALL="en_US.UTF-8", NO_COLOR="1")
    env.pop("TERM_PROGRAM", None)
    script = root / "Contents/Resources/Claude-oMLX.command"
    source = (APP / "Resources/Claude-oMLX.command").read_bytes()
    assert source == (ROOT / "Claude-oMLX.command").read_bytes(), "Stale build"
    script.write_bytes(source)
    script.chmod(0o700)
    executable(root / "Contents/MacOS/Launcher", r'''
if [ "$1" != --snapshot ]; then exec "$OCL_TEST_HELPER" "$@"; fi
if [ -e "$HOME/loading" ]; then printf 'status\tloading\tLoading models\n'; exit; fi
printf 'status\tready\tOnline\nmodel\tQwen4\t1M · Loaded\t1\nmodel\tQwen3.8\t256K · On disk · estimated\t1\n'
"$OCL_TEST_HELPER" --snapshot "$2" | grep '^saved' || true
''')
    env["OCL_OMLX_SETTINGS"] = str(root / "fixture")
    (root / "fixture").write_text('{"server":{"port":99999}}')
    executable(root / "fake-omlx", r'''
printf '%s\t%s\n' "$PWD" "$*" >> "$HOME/launches"
if [ -e "$HOME/fail" ]; then exit 13; fi
exit 0
''')
    executable(root / "bin/open", 'printf "%s\\n" "$*" >> "$HOME/opened"')
    (config / "config").write_text('MODEL=""\nWINDOW_SIZE=""\nANIMATE=0\nMOUSE=0\n')
    recents = config / "recent-folders"
    original = f"113\t{one}\n105\t{two}\n"
    recents.write_text(original)
    def start(*args):
        global master, proc
        master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack('HHHH',24,80,0,0))
        proc = subprocess.Popen([str(script), *args], env=env, stdin=slave, stdout=slave, stderr=slave, cwd=temp)
        os.close(slave)
    def wait_for(needle):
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
            if needle.encode() in data:
                assert b"command not found" not in data and b"bad array" not in data
                return ANSI.sub(b"",data).decode(errors="replace")
        proc.kill()
        raise AssertionError((needle, ANSI.sub(b"",data).decode(errors="replace")[-1400:]))
    def press(key, needle=None):
        time.sleep(0.07)
        os.write(master,key.encode())
        if needle:
            return wait_for(needle)
    def stop():
        # macOS can block stty/tcsetattr waiting for the terminal to drain.
        end = time.monotonic() + 6
        while proc.poll() is None and time.monotonic() < end:
            if select.select([master], [], [], 0.1)[0]:
                try:
                    if not os.read(master,65536):
                        break
                except OSError:
                    break
        if proc.poll() is None and time.monotonic() >= end:
            proc.kill()
        assert proc.wait(timeout=2) == 0
        os.close(master)
    def args():
        return (root / "launches").read_text().splitlines()[-1].split("\t")

    start()
    first = wait_for("settings")
    assert "oMLX" in first and "Choose model" in first
    press("m","256K")
    press("1","Saved for")
    press("j","Choose model")
    press("m","256K")
    press("2","Saved for")
    assert json.loads((config/"project-models.json").read_text()) == {str(one):"Qwen4",str(two):"Qwen3.8"}
    print("PASS  M saves a different model in each project")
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
    press("q")
    stop()
    before = recents.read_bytes()
    (root/"fail").touch()
    start(str(one))
    wait_for("exited with code 13")
    assert args() == [str(one),"launch claude --model Qwen4"]
    press("q")
    stop()
    (root/"fail").unlink()
    assert recents.read_bytes() == before
    (root/"loading").touch()
    start(str(one))
    wait_for("Loading models")
    press("x", "settings")
    press("q")
    stop()
    assert recents.read_bytes() == before
    print("PASS  Failed and loading launches do not reorder history")
    (root/"loading").unlink()
    start("--native","continue",str(one),"Qwen4")
    wait_for("session ended")
    assert args() == [str(one),"launch claude --model Qwen4 -- --continue"]
    press("\r")
    stop()
    assert "--window" in (root/"opened").read_text()
    print("PASS  Native launch handoff and return to app")
    session = "0f8fad5b-d9cb-469f-a165-70867728950e"
    start("--native","resume",str(one),"Qwen4",session)
    assert "resuming the selected chat" in wait_for("session ended")
    assert args() == [str(one),"launch claude --model Qwen4 -- --resume " + session]
    press("r","session ended")
    assert args()[1] == "launch claude --model Qwen4 -- --resume"
    press("\r")
    stop()
    for bad in (["--native","resume",str(one),"Qwen4","--dangerously-skip-permissions"],
                ["--native","continue",str(one),"Qwen4",session]):
        count = len((root / "launches").read_text().splitlines())
        start(*bad)
        assert proc.wait(timeout=8) == 2 and len((root / "launches").read_text().splitlines()) == count
        os.close(master)
    print("PASS  Resume passes only a session id to Claude Code")
    start("--last")
    wait_for("session ended")
    assert args() == [str(one),"launch claude --model Qwen4"]
    press("q")
    stop()
    print("PASS  --last reuses the saved model")

