"""Tests/run.sh without --serial: the whole run, side by side.

The checks are built while the benchmark's tasks are checked. As soon as the checks are built, each group of them
runs in a process of its own, as many processes at a time as the Mac has cores, and the app is built beside them;
the Terminal menu's checks and the renders join them as soon as what they need is there. Each process writes a log
of its own into build/test-logs. At the end every log is printed, in the order the serial run prints them, then a
line for each step with its time, and the end of the log of each step that failed. Any failure makes the run fail.

    /usr/bin/python3 Tests/parallel.py [--render]
    SHELLSTAR_TEST_JOBS=8 ...    at most 8 processes at a time
"""
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
os.chdir(ROOT)
LOGS = ROOT / "build/test-logs"
# How long each step took the last time, so that the longest start first when there are more than can run at once.
TIMES = ROOT / "build/test-times.json"
# How many checks each step passed the last time. A group that ends early passes fewer and fails none.
COUNTS = ROOT / "build/test-counts.json"
# The commit whose checks all passed, and how: release.sh makes a release of no other.
PASSED = LOGS / "passed-commit"
CHECKS = ROOT / "build/SwiftTests"
# Every step there is, for a stop from outside.
STEPS = []

# The functions that the whole run of Tests/SwiftTests.swift calls after its main checks, and the group that runs each
# of them alone (SHELLSTAR_TEST_ONLY=<group>). A group can run more than one: chats and bench do.
GROUPS = {
    "models": "models", "server": "server", "repositories": "repositories", "usage": "usage", "late": "late",
    "harnesses": "chats", "updates": "updates", "additions": "additions", "histories": "chats",
    "otherHistories": "chats", "application": "application", "stops": "stops", "claudeSettings": "claudesettings",
    "watching": "watching", "updater": "updater", "engines": "engines", "keychain": "keychain", "sheetRooms": "sheetroom", "terminal": "terminal", "terminalUse": "terminaluse",
    "sidebarList": "sidebar", "statusBarChecks": "statusbar", "writingPace": "writing", "composerChecks": "composer", "chatTurns": "turns",
    "header": "header", "settingsWindow": "settings",
    "benchmark": "bench", "benchMatrix": "bench", "benchTrust": "benchtrust", "benchSee": "benchsee", "benchFit": "benchfit", "browser": "browser", "hooks": "hooks",
    "chatClaude": "chatclaude", "network": "network",
    "checkSetup": "checksetup", "contextReports": "context", "chatModel": "chatmodel", "chatDiffs": "diffs", "chatNotes": "notes", "chatCodex": "chatcodex",
    "chatCommands": "chatcommands", "acp": "acp", "chatPi": "pi", "chatAttachments": "attach", "chatSyntax": "syntax",
    "chatOnce": "chatonce", "harnessUpdates": "harnessupdates", "harnessLosses": "harnessupdates",
    "instructions": "instructions", "security": "security", "harnessTables": "tables", "fence": "fence", "away": "away",
    "projectCheck": "projectcheck", "gitWork": "gitwork", "gitSheets": "gitsheets", "looseChats": "loosechats", "screenGuard": "screen",
    "turnUndo": "undo", "benchOwn": "benchown", "chatIndex": "search", "runLater": "runlater", "gitCrashes": "gitcrashes", "projectPage": "page",
    "escapeCloses": "escape", "windowKeyboard": "keyboard", "fileMask": "filemask", "claudeKeeping": "keeping", "keptPrompts": "prompts", "processKin": "kin",
    "firstModel": "firstmodel", "chatLabels": "labels", "goTo": "goto", "outsideChanges": "outside", "aster": "aster",
    "startPage": "startpage", "firstSteps": "firststeps",
}
# The groups that run the helpers that the app's build compiles, or the app itself: they wait for it too.
NEEDS_APP = {"browser", "hooks", "updater"}


def groups():
    """The whole run's groups in its order, main first. A function that the whole run calls and no group runs would
    be left out of this run without a word, so this reads the calls from the source and stops at one it does not know."""
    text = (ROOT / "Tests/SwiftTests.swift").read_text(encoding="utf-8")
    marker = 'environment["SHELLSTAR_TEST_ONLY"] == "main" { return }'
    if text.count(marker) != 1:
        sys.exit("Tests/SwiftTests.swift does not end its main checks with: " + marker)
    start = text.index(marker) + len(marker)
    body = text[start:text.index("\n    }\n", start)]
    found = []
    for line in body.splitlines():
        line = line.strip()
        if not line or line.startswith("//"):
            continue
        call = re.fullmatch(r"(?:try\s+)?(?:await\s+)?(\w+)\([^()]*\)", line)
        if not call or call.group(1) not in GROUPS:
            sys.exit("Tests/SwiftTests.swift's whole run has a line that no group of Tests/parallel.py runs: " + line
                     + "\nGive it a name in Tests/SwiftTests.swift and add it to GROUPS.")
        found.append(call.group(1))
    if set(found) != set(GROUPS):
        sys.exit("Tests/parallel.py names functions the whole run no longer calls: "
                 + ", ".join(sorted(set(GROUPS) - set(found))))
    order = ["main"]
    for function in found:
        if GROUPS[function] not in order:
            order.append(GROUPS[function])
    return order


class Step:
    def __init__(self, name, log, command, after=(), env=None, done=None):
        self.name, self.log, self.command, self.after = name, LOGS / (log + ".log"), command, list(after)
        self.env, self.done = env, done
        self.process = self.began = self.seconds = self.code = None
        self.state = "waiting"  # running, ok, failed, skipped

    def start(self):
        environment = dict(os.environ, **(self.env or {}))
        self.output = open(self.log, "wb")
        # As in the serial run, nothing reads standard input: a program that did would wait for ever.
        self.process = subprocess.Popen(self.command, stdin=subprocess.DEVNULL, stdout=self.output,
                                        stderr=subprocess.STDOUT, env=environment)
        self.began = time.monotonic()
        self.state = "running"

    def poll(self):
        code = self.process.poll()
        if code is None:
            return False
        self.output.close()
        self.seconds = time.monotonic() - self.began
        self.code = code
        self.state = "ok" if code == 0 else "failed"
        if self.state == "ok" and self.done:
            try:
                self.done()
            except OSError as error:
                with open(self.log, "a") as log:
                    log.write("FAILED: %s\n" % error)
                self.state = "failed"
        return True

    def passed(self):
        try:
            return sum(1 for line in open(self.log, "rb") if line.startswith(b"PASS"))
        except OSError:
            return 0

    def left_out(self):
        """What the step says it could not check here, as a task whose program this Mac does not have."""
        try:
            return [line[6:].strip() for line in self.log.read_text(errors="replace").splitlines() if line.startswith("SKIP  ")]
        except OSError:
            return []

    def verdict(self):
        if self.state == "skipped":
            return "skipped, as %s failed" % ", ".join(self.blocked)
        if self.state == "failed":
            if self.code is not None and self.code < 0:
                return "FAILED: ended by signal %d" % -self.code
            return "FAILED: exit %s" % self.code
        return "ok"


def clock(seconds):
    seconds = int(round(seconds))
    return "%dm %02ds" % (seconds // 60, seconds % 60) if seconds >= 60 else "%ds" % seconds


def commit():
    """The commit checked out, or None where something is not committed: the checks are then of no commit."""
    def git(*words):
        return subprocess.run(["git", *words], capture_output=True, text=True)
    head, changes = git("rev-parse", "HEAD"), git("status", "--porcelain")
    if head.returncode or changes.returncode or changes.stdout.strip():
        return None
    return head.stdout.strip()


def summary(failed, passed, took, steps, together, left_out, fewer):
    """The last line of the run: what failed, what was left out, by name, and which step passed fewer checks than
    the last time, since both would otherwise look like a run that checked everything."""
    text = "%s: %d passed" % ("FAILED" if failed else "All passed", passed)
    if left_out:
        text += ", %d SKIPPED" % len(left_out)
    text += " in %s, %d steps side by side that took %s one after another" % (took, steps, together)
    if failed:
        text += "; failed: " + ", ".join(failed)
    if left_out:
        text += "; skipped: " + "; ".join(left_out)
    if fewer:
        text += "; fewer checks than the last time: " + ", ".join("%s %d, not %d" % step for step in fewer)
    return text


def main():
    render = "--render" in sys.argv[1:]
    unknown = [word for word in sys.argv[1:] if word != "--render"]
    if unknown:
        sys.exit("usage: Tests/parallel.py [--render]")
    order = groups()
    jobs = int(os.environ.get("SHELLSTAR_TEST_JOBS") or os.cpu_count() or 8)
    shutil.rmtree(LOGS, ignore_errors=True)
    LOGS.mkdir(parents=True)
    checked = commit()
    began = time.monotonic()
    # What of ours is in ~/Library before the first step, for the last one (see Tests/library.py).
    library, before = ["/usr/bin/python3", "-B", "Tests/library.py"], LOGS / "library-before.txt"
    before.write_bytes(subprocess.run(library + ["list"], check=True, capture_output=True).stdout)

    # The terminal library first and alone: the app and the checks both link it, and two builds of it at once would
    # write over each other. Built already, this only looks.
    kit = Step("terminal library", "build-terminal-kit", ["/bin/bash", "-c", "source TerminalKit/build.sh && terminal_kit"])
    kit.start()
    while not kit.poll():
        time.sleep(0.1)
    if kit.state != "ok":
        sys.stdout.write(kit.log.read_text(errors="replace"))
        sys.exit("The terminal library did not build: " + kit.verdict())

    version = subprocess.run(["/usr/libexec/PlistBuddy", "-c", "Print :CFBundleShortVersionString", "Info.plist"],
                             check=True, capture_output=True, text=True).stdout.strip()
    helpers = ROOT / ("build/Shellstar-%s.app/Contents/Helpers" % version)

    def copy_helpers():
        # The checks run the helpers that the app build has just compiled and signed, so they are compiled once.
        for name in ("shellstar-browser", "shellstar-hook"):
            shutil.copy2(helpers / name, ROOT / "build" / name)

    def link_checks():
        # Each group runs as a name of its own for the one program: its settings (UserDefaults) are its own, as
        # macOS keeps them by the name of a program outside an app, and no group sees another one's window frames,
        # Settings pane or appearance while it runs. Hard links, so the program is on the disk once.
        for old in ROOT.glob("build/SwiftTests-*"):
            old.unlink()
        for group in list(order) + ["settings-usual", "settings-tall", "sheetroom-usual", "sheetroom-tall"]:
            os.link(CHECKS, ROOT / ("build/SwiftTests-" + group))

    # Every group waits for the checks, and only two of them and the Terminal menu for the app, so the app is built
    # after the checks: the two builds side by side want twice the cores there are, and each would take longer than
    # the two one after the other.
    app = Step("app", "build-app", ["./build-app.sh"], after=["checks and demo"], done=copy_helpers)
    checks = Step("checks and demo", "build-checks", ["./Tests/build-checks.sh"], done=link_checks)
    steps = [kit, app, checks]
    for group in order:
        after = ["app", "checks and demo"] if group in NEEDS_APP else ["checks and demo"]
        steps.append(Step("checks: " + group, "checks-" + group, ["./build/SwiftTests-" + group], after=after,
                          env={"SHELLSTAR_TEST_ONLY": group}))
    # What has just the room for its lines of text, once as on a Mac in English alone and once with a language for which macOS
    # makes every line taller, whatever this Mac's own list of languages has.
    for group in ("settings", "sheetroom"):
        for lines, languages in (("usual lines", "(en)"), ("tall lines", "(en, th)")):
            name = group + "-" + lines.split()[0]
            steps.append(Step("checks: %s, %s" % (group, lines), "checks-" + name, ["./build/SwiftTests-" + name, "-AppleLanguages", languages],
                              after=["checks and demo"], env={"SHELLSTAR_TEST_ONLY": group}))
    # What release.sh asks before it builds and the line it ends with, in repositories made for it. No release is made.
    steps.append(Step("release steps", "release", ["./Tests/release-steps.sh"]))
    steps.append(Step("Terminal menu", "terminal-menu", ["/usr/bin/python3", "-u", "Tests/terminal.py"],
                      after=["app", "checks and demo"]))
    # The benchmark's tasks, without the app: the untouched ones fail and the reference solutions pass. They need no
    # build and have time to spare, so they give way for the cores, and run a third as many tasks at once as there
    # are cores: the checks have timings that are tighter, and a run of a task's tests can compile.
    steps.append(Step("benchmark tasks", "suite", ["/usr/bin/nice", "-n", "10", "./Tests/suite.sh"],
                      env={"SHELLSTAR_SUITE_JOBS": os.environ.get("SHELLSTAR_SUITE_JOBS") or str(max(2, jobs // 3))}))
    if render:
        steps.append(Step("renders", "render", ["./Tests/render.sh"], after=["checks and demo"]))
    named = {step.name: step for step in steps}
    STEPS.extend(steps)

    try:
        last = json.loads(TIMES.read_text())
    except (OSError, ValueError):
        last = {}
    # What waits for nothing first, the checks' build among it, then the longest; a step not timed yet counts as long.
    queue = sorted(steps[1:], key=lambda step: (bool(step.after), -last.get(step.name, 1e9)))

    while True:
        running = [step for step in steps if step.state == "running"]
        for step in running:
            if step.poll():
                passed = step.passed()
                sys.stdout.write("[%s] %s: %s, %d passed, in %s\n"
                                 % (clock(time.monotonic() - began), step.name, step.verdict(), passed, clock(step.seconds)))
                sys.stdout.flush()
        for step in queue:
            if step.state != "waiting":
                continue
            blocked = [name for name in step.after if named[name].state in ("failed", "skipped")]
            if blocked:
                step.state, step.blocked = "skipped", blocked
                continue
            if all(named[name].state == "ok" for name in step.after) \
                    and sum(1 for other in steps if other.state == "running") < jobs:
                step.start()
        if all(step.state in ("ok", "failed", "skipped") for step in steps):
            break
        time.sleep(0.1)
    # After everything else, whatever became of it.
    left = Step("nothing left behind", "library", library + ["check", str(before)])
    steps.append(left)
    STEPS.append(left)
    left.start()
    while not left.poll():
        time.sleep(0.1)
    wall = time.monotonic() - began

    # Every log, as the serial run would have printed it: the builds, the checks in the whole run's order, the rest.
    for step in steps:
        if step.state == "skipped":
            continue
        sys.stdout.write("\n==== %s (%s)\n" % (step.name, step.log.relative_to(ROOT)))
        sys.stdout.flush()
        with open(step.log, "rb") as log:
            shutil.copyfileobj(log, sys.stdout.buffer)
        sys.stdout.flush()

    sys.stdout.write("\n==== Each step\n")
    for step in steps:
        took = clock(step.seconds) if step.seconds is not None else "-"
        sys.stdout.write("  %-26s %7s  %5d passed  %s\n" % (step.name, took, step.passed(), step.verdict()))
    failed = [step for step in steps if step.state != "ok"]
    for step in failed:
        if step.state == "failed":
            lines = step.log.read_text(errors="replace").splitlines()[-40:]
            sys.stdout.write("\n==== %s FAILED, the end of %s:\n%s\n"
                             % (step.name, step.log.relative_to(ROOT), "\n".join(lines)))
    total = sum(step.passed() for step in steps)
    together = sum(step.seconds or 0 for step in steps)
    try:
        counts = json.loads(COUNTS.read_text())
    except (OSError, ValueError):
        counts = {}
    fewer = [(step.name, step.passed(), counts[step.name]) for step in steps
             if step.state == "ok" and step.passed() < counts.get(step.name, 0)]
    line = summary([step.name for step in failed], total, clock(wall), len(steps), clock(together),
                   [text for step in steps if step.state != "skipped" for text in step.left_out()], fewer)
    sys.stdout.write("\n" + line + "\n")
    sys.stdout.flush()
    if not failed:
        COUNTS.write_text(json.dumps({step.name: step.passed() for step in steps}, indent=1) + "\n")
        # Only of the commit that was there from the first step to the last.
        if checked and commit() == checked:
            PASSED.write_text(checked + "\n" + line + "\n")
        TIMES.write_text(json.dumps({step.name: round(step.seconds, 1) for step in steps}, indent=1) + "\n")
    sys.exit(1 if failed else 0)


def stopped(number, frame):
    # Stopped on its own, as by timeout(1), the run stops what it started, as the steps would otherwise go on alone.
    for step in STEPS:
        if step.process and step.process.poll() is None:
            step.process.terminate()
    sys.exit(128 + number)


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, stopped)
    try:
        main()
    except KeyboardInterrupt:
        # The terminal stopped every process of the run at once, as it is one process group.
        sys.exit(130)
