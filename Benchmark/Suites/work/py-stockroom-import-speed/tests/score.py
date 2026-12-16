"""Runs a task's hidden tests and says, for each test, how it ended, and then the score. Only the standard library.

Two processes take part, so that the code under test can't say the verdict:
- This one, the parent, never imports the tests or the code under test. It learns which tests there are by reading
  the hidden test files (ast): the TestCase classes and their test methods. It starts the child, reads one line a
  test from it, and writes the verdict.
- The child, this file run with --child, imports the tests, which import the code, and runs them with unittest. It
  reports each test as it ends over a pipe the parent made for that run, and nothing else of the child's reaches
  the verdict: its output goes to a file the parent keeps, and copies to standard error, for the verifier's log.

The verdict goes to the descriptor that SHELLSTAR_VERDICT_FD names, the channel the verifier gives the runner; the
child never has it. Without one, it goes to standard output. It is a line for each test, TEST <group> <status> <id>,
then GROUP <name>: <passed>/<total> for each group, RESOLUTION FULL, PARTIAL or NO, and SCORE: <passed>/<total>.

Tests in test_hidden_target_*.py and test_hidden_keep_*.py form two groups: "target", what the task asks for, which
fails before the change, and "keep", what worked before and must still work. A target test counts only if it
passed; a keep test also if it was skipped, as SWE-bench grades them. A test of no group counts only if it passed.
The resolution is FULL when every test counts, PARTIAL when some target tests count and every keep test does, else NO.

The parent requires exactly one result for each test it found: a test without one failed. A test said twice, a test
the files do not have, results that come after the child ended, a test framework changed while the tests ran, or
hidden test files changed by the run mark the verdict as tampered with: none counts, and a line TAMPERED says why.
As SWE-bench does, the child's exit status must agree with what it reported: failures with a status of 0, or a
status other than 0 with every test passed, can't be graded, and every test counts as failed. A child that runs past
SHELLSTAR_TEST_SECONDS (600 without it) is ended, and the tests it did not report failed.
"""
import ast
import hashlib
import os
import select
import signal
import subprocess
import sys
import tempfile
import time

GROUPS = ("target", "keep")
PATTERN_PREFIX = "test_hidden_"
TEST_CASES = ("TestCase", "IsolatedAsyncioTestCase")


def group_of(test_id):
    """The group of a test by its module's name."""
    module = test_id.split(".")[0]
    for group in GROUPS:
        if module.startswith("test_hidden_%s_" % group):
            return group
    return None


# MARK: What the hidden test files hold

class Module:
    """A hidden module as its source says it: its classes, with their bases and test methods, and its imports."""

    def __init__(self, name, tree):
        self.name = name
        self.classes = {}
        self.imports = {}
        for node in tree.body:
            if isinstance(node, ast.ClassDef):
                methods = {item.name for item in node.body if isinstance(item, (ast.FunctionDef, ast.AsyncFunctionDef))
                           and (item.name.startswith("test") or item.name == "runTest")}
                self.classes[node.name] = (node.bases, methods)
            elif isinstance(node, ast.Import):
                for alias in node.names:
                    if alias.asname:
                        self.imports[alias.asname] = ("module", alias.name)
                    else:
                        self.imports[alias.name.split(".")[0]] = ("module", alias.name.split(".")[0])
            elif isinstance(node, ast.ImportFrom) and node.module and not node.level:
                for alias in node.names:
                    self.imports[alias.asname or alias.name] = ("name", node.module, alias.name)
            elif isinstance(node, ast.Delete):
                for target in node.targets:
                    if isinstance(target, ast.Name):
                        self.classes.pop(target.id, None)
                        self.imports.pop(target.id, None)


class Catalog:
    """The hidden modules of a folder, read as they are needed."""

    def __init__(self, folder):
        self.folder = folder
        self.modules = {}
        self.problems = []

    def module(self, name):
        if name not in self.modules:
            self.modules[name] = None
            path = os.path.join(self.folder, name + ".py")
            if "." not in name and os.path.isfile(path):
                try:
                    with open(path, encoding="utf-8") as handle:
                        self.modules[name] = Module(name, ast.parse(handle.read(), path))
                except (SyntaxError, ValueError, UnicodeDecodeError) as error:
                    self.problems.append("%s.py can't be read: %s" % (name, error))
        return self.modules[name]

    def lookup(self, module, name, depth=0):
        """What a name in a module stands for: ("class", module, name), "testcase" for unittest's own, or None."""
        if module is None or depth > 20:
            return None
        if name in module.classes:
            return ("class", module.name, name)
        found = module.imports.get(name)
        if found and found[0] == "name":
            if found[1] == "unittest" and found[2] in TEST_CASES:
                return "testcase"
            return self.lookup(self.module(found[1]), found[2], depth + 1)
        return None

    def base(self, module, node):
        """What a base class written in a module stands for."""
        if isinstance(node, ast.Name):
            return self.lookup(module, node.id)
        if isinstance(node, ast.Attribute) and isinstance(node.value, ast.Name):
            found = module.imports.get(node.value.id)
            if found and found[0] == "module":
                if found[1] == "unittest":
                    return "testcase" if node.attr in TEST_CASES else None
                return self.lookup(self.module(found[1]), node.attr)
        return None

    def bases(self, reference):
        module = self.module(reference[1])
        return [self.base(module, node) for node in module.classes[reference[2]][0]]

    def is_test_case(self, reference, seen=()):
        if reference == "testcase":
            return True
        if not reference or reference in seen:
            return False
        return any(self.is_test_case(base, seen + (reference,)) for base in self.bases(reference))

    def methods(self, reference, seen=()):
        if not reference or reference == "testcase" or reference in seen:
            return set()
        own = set(self.module(reference[1]).classes[reference[2]][1])
        for base in self.bases(reference):
            own |= self.methods(base, seen + (reference,))
        return own


def expected_tests(folder):
    """The ids of the hidden tests, as unittest's discovery would name them, read from the files without importing
    them; and what could not be read."""
    catalog = Catalog(folder)
    ids = []
    for name in sorted(os.listdir(folder)):
        if not (name.startswith(PATTERN_PREFIX) and name.endswith(".py")) or not name[:-3].isidentifier():
            continue
        module = catalog.module(name[:-3])
        if module is None:
            continue
        # The loader takes every TestCase class the module's namespace holds: its own, and those it imports.
        visible = [("class", module.name, name) for name in module.classes]
        visible += [catalog.lookup(module, alias) for alias, found in module.imports.items() if found[0] == "name"]
        for reference in visible:
            if not reference or reference == "testcase" or not catalog.is_test_case(reference):
                continue
            methods = catalog.methods(reference)
            names = sorted(method for method in methods if method.startswith("test")) or sorted(methods & {"runTest"})
            for method in names:
                test_id = "%s.%s.%s" % (reference[1], reference[2], method)
                if test_id not in ids:
                    ids.append(test_id)
    return ids, catalog.problems


def fingerprint(folder):
    """Each file of the hidden tests and a digest of what it holds."""
    found = {}
    for base, folders, names in os.walk(folder):
        folders[:] = [name for name in folders if name != "__pycache__"]
        for name in names:
            if name == ".DS_Store":
                continue
            path = os.path.join(base, name)
            try:
                with open(path, "rb") as handle:
                    found[os.path.relpath(path, folder)] = hashlib.sha256(handle.read()).hexdigest()
            except OSError:
                found[os.path.relpath(path, folder)] = None
    return found


# MARK: The parent

def verdict_channel():
    """The descriptor the verdict goes to, or None for standard output."""
    text = os.environ.get("SHELLSTAR_VERDICT_FD", "")
    if not text.isdigit() or int(text) < 3:
        return None
    try:
        os.fstat(int(text))
    except OSError:
        sys.stderr.write("NOTE the verdict's channel, descriptor %s, is not open: the verdict goes to standard output\n" % text)
        return None
    return int(text)


def run_child(folder, seconds, channel):
    """Runs the tests in a child and returns what it reported, line by line, its exit status, and what went wrong."""
    import json
    notes, tampered = [], []
    read_end, write_end = os.pipe()
    environment = dict(os.environ, PYTHONDONTWRITEBYTECODE="1")
    environment.pop("SHELLSTAR_VERDICT_FD", None)
    # The child gets what the runner was given, such as the verifier's mark, but never the verdict's channel.
    given = []
    for descriptor in range(3, 256):
        if descriptor in (channel, read_end, write_end):
            continue
        try:
            if os.get_inheritable(descriptor):
                given.append(descriptor)
        except OSError:
            pass
    log = tempfile.TemporaryFile()
    began = time.monotonic()
    child = subprocess.Popen([sys.executable, "-I", "-B", os.path.abspath(__file__), "--child", str(write_end)],
                             stdin=subprocess.PIPE, stdout=log, stderr=log, env=environment,
                             pass_fds=[write_end] + given, start_new_session=True)
    os.close(write_end)
    # A word for this run, which each line of the child's report carries. The child reads it before it imports
    # anything else, from its standard input, which then reads nothing.
    token = os.urandom(16).hex()
    try:
        child.stdin.write((token + "\n").encode("ascii"))
        child.stdin.close()
    except OSError:
        pass
    data, status, open_end = b"", None, True

    def drain():
        """Reads what is in the pipe now. False once every writer has closed it."""
        nonlocal data
        os.set_blocking(read_end, False)
        try:
            while True:
                chunk = os.read(read_end, 65536)
                if not chunk:
                    return False
                data += chunk
        except BlockingIOError:
            return True
        finally:
            os.set_blocking(read_end, True)

    while True:
        left = began + seconds - time.monotonic()
        if left <= 0:
            notes.append("the tests ran past %d seconds and were ended" % seconds)
            break
        if open_end and select.select([read_end], [], [], min(left, 0.2))[0]:
            open_end = drain()
        status = child.poll()
        if status is not None:
            break
        if not open_end:
            time.sleep(0.05)
    if status is None:
        try:
            os.killpg(child.pid, signal.SIGKILL)
        except OSError:
            pass
        child.wait()
        status = "timeout"
    # What the child left in the pipe is its own. What comes after it ended is not: a process it started that still
    # holds the pipe can only be saying something for it.
    if open_end and drain():
        deadline = time.monotonic() + 0.3
        while time.monotonic() < deadline:
            if select.select([read_end], [], [], max(0.0, deadline - time.monotonic()))[0]:
                before = len(data)
                drain()
                if len(data) > before:
                    tampered.append("results came after the tests' process had ended")
                break
    os.close(read_end)
    # What the tests started and left behind in their group goes with them.
    try:
        os.killpg(child.pid, signal.SIGKILL)
    except OSError:
        pass
    log.seek(0)
    text = log.read().decode("utf-8", "replace")
    sys.stderr.write(text if not text or text.endswith("\n") else text + "\n")
    sys.stderr.flush()
    log.close()
    events, foreign = [], []
    for line in data.decode("utf-8", "replace").splitlines():
        try:
            event = json.loads(line)
        except ValueError:
            event = None
        if not isinstance(event, dict) or event.pop("token", None) != token:
            foreign.append(line)
            continue
        events.append(event)
    if foreign:
        tampered.append("%d %s of the tests' report %s not the child's, the first %r"
                        % (len(foreign), "line" if len(foreign) == 1 else "lines", "is" if len(foreign) == 1 else "are",
                           foreign[0][:80]))
    return events, status, notes, tampered


def grade(expected, events, status, notes, tampered):
    """Each test's status, from what the child reported and how it ended."""
    statuses = {test_id: "missing" for test_id in expected}
    seen, done = set(), False
    for event in events:
        if "test" in event:
            test_id, status_word = str(event["test"]), str(event.get("status"))
            if test_id not in statuses:
                tampered.append("the tests reported %s, which the hidden tests do not have" % test_id)
            elif test_id in seen:
                tampered.append("the tests reported %s twice" % test_id)
            elif status_word in ("passed", "failed", "error", "skipped"):
                statuses[test_id] = status_word
            else:
                tampered.append("the tests reported %s as %r" % (test_id, status_word))
            seen.add(test_id)
        elif "broken" in event:
            notes.append("%s did not load: %s" % (event.get("broken"), event.get("why")))
        elif "fixture" in event:
            notes.append("%s failed: %s" % (event.get("fixture"), event.get("why")))
        elif "tampered" in event:
            tampered.append(str(event["tampered"]))
        elif "done" in event:
            done = True
    missing = [test_id for test_id, word in statuses.items() if word == "missing"]
    failed = [test_id for test_id, word in statuses.items() if word in ("failed", "error")]
    if status == "timeout":
        pass
    elif status == 0 and failed:
        notes.append("the tests' process exited with status 0 though %d tests failed: every test counts as failed"
                     % len(failed))
        statuses = {test_id: "ungradeable" for test_id in statuses}
    elif status != 0 and not failed and not missing:
        notes.append("the tests' process exited with status %s though every test passed: every test counts as failed"
                     % status)
        statuses = {test_id: "ungradeable" for test_id in statuses}
    elif not done:
        notes.append("the tests' process ended (status %s) before it had run every test" % status)
    if missing:
        notes.append("%d tests never reported: %s" % (len(missing), ", ".join(missing[:5]) + (" …" if len(missing) > 5 else "")))
    return statuses


def counts(test_id, word):
    group = group_of(test_id)
    return word == "passed" or (group == "keep" and word == "skipped")


def parent():
    here = os.path.dirname(os.path.abspath(__file__))
    channel = verdict_channel()
    try:
        seconds = max(1.0, float(os.environ.get("SHELLSTAR_TEST_SECONDS", "") or 600))
    except ValueError:
        seconds = 600.0
    expected, problems = expected_tests(here)
    notes = list(problems)
    before = fingerprint(here)
    events, status, more, tampered = run_child(here, seconds, channel)
    notes += more
    after = fingerprint(here)
    changed = sorted(path for path, digest in before.items() if after.get(path) != digest)
    if changed:
        tampered.append("hidden test files changed while the tests ran: " + ", ".join(changed[:5]))
    statuses = grade(expected, events, status, notes, tampered)

    lines = []
    order = sorted(expected, key=lambda test_id: (GROUPS.index(group_of(test_id)) if group_of(test_id) else len(GROUPS), test_id))
    for test_id in order:
        lines.append("TEST %s %s %s" % (group_of(test_id) or "-", statuses[test_id], test_id))
    if tampered:
        unique = []
        for reason in tampered:
            if reason not in unique:
                unique.append(reason)
        lines.append("TAMPERED " + "; ".join(unique)[:2000].replace("\n", " "))
    good = {test_id for test_id in expected if not tampered and counts(test_id, statuses[test_id])}
    if any(group_of(test_id) for test_id in expected):
        for group in GROUPS:
            members = [test_id for test_id in expected if group_of(test_id) == group]
            lines.append("GROUP %s: %d/%d" % (group, len(good.intersection(members)), len(members)))
    target = [test_id for test_id in expected if group_of(test_id) != "keep"]
    keep = [test_id for test_id in expected if group_of(test_id) == "keep"]
    if expected and len(good) == len(expected):
        resolution = "FULL"
    elif good.intersection(target) and good.issuperset(keep):
        resolution = "PARTIAL"
    else:
        resolution = "NO"
    lines.append("RESOLUTION " + resolution)
    lines.append("SCORE: %d/%d" % (len(good), len(expected)))

    for note in notes:
        sys.stderr.write("NOTE %s\n" % note)
    text = "\n".join(lines) + "\n"
    if channel is None:
        sys.stdout.write(text)
        sys.stdout.flush()
    else:
        sys.stderr.write("".join(line + "\n" for line in lines if not line.startswith("TEST ")))
        sys.stderr.flush()
        data = text.encode("utf-8")
        while data:
            data = data[os.write(channel, data):]
    sys.exit(0 if resolution == "FULL" else 1)


# MARK: The child

def child(descriptor):
    """Runs the hidden tests and reports each over the descriptor, one JSON line a test."""
    import json
    import types
    import unittest
    import unittest.loader

    os.set_inheritable(descriptor, False)
    token = sys.stdin.buffer.readline().strip().decode("ascii", "replace")
    nothing = os.open(os.devnull, os.O_RDONLY)
    os.dup2(nothing, 0)
    os.close(nothing)
    here = os.path.dirname(os.path.abspath(__file__))
    # The hidden tests' own modules come first, then the standard library, then the work tree, then what is
    # installed: a file of the work tree can't stand in for a module of the tests or of the standard library.
    paths = [path for path in sys.path if path]
    installed = [path for path in paths if os.path.basename(path) in ("site-packages", "dist-packages")]
    sys.path[:] = [here] + [path for path in paths if path not in installed] + [os.getcwd()] + installed

    dumps, write, close, exit_now = json.dumps, os.write, os.close, os._exit

    def send(event):
        event["token"] = token
        data = (dumps(event) + "\n").encode("utf-8")
        while data:
            data = data[write(descriptor, data):]

    def members(namespace):
        return {name: value for name, value in list(vars(namespace).items())
                if callable(value) or isinstance(value, (staticmethod, classmethod, property, types.ModuleType))}

    def take(modules):
        """What decides how the tests run, as it is now: each module's functions, classes and modules, and each of
        its classes' methods, by identity."""
        found = []
        for module in modules:
            found.append((module.__name__, module, members(module), False))
            for value in list(vars(module).values()):
                if isinstance(value, type) and getattr(value, "__module__", None) == module.__name__:
                    found.append((module.__name__ + "." + value.__qualname__, value, members(value), True))
        return found

    def changed(snapshot):
        """What was replaced since the snapshot, or added to a class; None when nothing was."""
        for name, namespace, before, whole in snapshot:
            now = members(namespace)
            for key, value in before.items():
                if now.get(key) is not value:
                    return "%s.%s was replaced" % (name, key)
            if whole:
                for key in now:
                    if key not in before:
                        return "%s.%s was added" % (name, key)
        return None

    def framework():
        return {name: module for name, module in sys.modules.items()
                if module is not None and (name == "unittest" or name.startswith("unittest."))}

    known = framework()
    snapshot = take(known[name] for name in sorted(known))
    loader = unittest.TestLoader()
    suite = loader.discover(start_dir=here, pattern=PATTERN_PREFIX + "*.py", top_level_dir=here)
    # Parts of unittest that the tests loaded, such as unittest.mock, and the hidden tests' own modules.
    loaded = framework()
    snapshot += take(loaded[name] for name in sorted(loaded) if name not in known)
    snapshot += take(module for name, module in sorted(sys.modules.items()) if module is not None
                     and os.path.dirname(os.path.abspath(getattr(module, "__file__", None) or "/")) == here)

    class Reporter(unittest.TextTestResult):
        """Keeps each test's outcome itself, so that a change to unittest's own results can't turn a failure into a
        pass, and reports it as the test ends. After each test, unittest, the hidden tests and this class must be
        as they were before the first."""

        def __init__(self, *args, **kwargs):
            super().__init__(*args, **kwargs)
            self.outcomes, self.reasons, self.said = {}, {}, False

        def say(self, word):
            self.stream.writeln(word)
            self.stream.flush()

        def mark(self, test, word):
            rank = ("passed", "skipped", "failed", "error")
            known = self.outcomes.get(test.id())
            if known is None or rank.index(word) > rank.index(known):
                self.outcomes[test.id()] = word

        def startTest(self, test):
            self.testsRun += 1
            self.stream.write(self.getDescription(test) + " ... ")
            self.stream.flush()

        def stopTest(self, test):
            if type(test).__module__ == "unittest.loader" and type(test).__name__ == "_FailedTest":
                # A module that did not load: its tests are not reported, and fail as missing.
                send({"broken": test.id().rsplit(".", 1)[-1], "why": self.reasons.get(test.id(), "")})
            else:
                send({"test": test.id(), "status": self.outcomes.get(test.id(), "error")})
            self.check(test.id())

        def check(self, where):
            if not self.said:
                why = changed(snapshot)
                if why:
                    self.said = True
                    send({"tampered": why + " during " + where})

        def addSuccess(self, test):
            self.mark(test, "passed")
            self.say("ok")

        def addExpectedFailure(self, test, err):
            self.expectedFailures.append((test, self._exc_info_to_string(err, test)))
            self.mark(test, "passed")
            self.say("expected failure")

        def addUnexpectedSuccess(self, test):
            self.unexpectedSuccesses.append(test)
            self.mark(test, "failed")
            self.say("unexpected success")

        def addSkip(self, test, reason):
            self.skipped.append((test, reason))
            if isinstance(test, unittest.TestCase):
                self.mark(test, "skipped")
            self.say("skipped %r" % (reason,))

        def addFailure(self, test, err):
            self.failures.append((test, self._exc_info_to_string(err, test)))
            self.mark(test, "failed")
            self.say("FAIL")

        def addError(self, test, err):
            text = self._exc_info_to_string(err, test)
            self.errors.append((test, text))
            last = text.strip().splitlines()[-1] if text.strip() else ""
            if not isinstance(test, unittest.TestCase):
                # A class's or module's setUp or tearDown. The tests of a setUp that failed never ran: they are not
                # reported, and fail as missing.
                send({"fixture": str(test), "why": last})
                self.stream.writeln("%s ... ERROR" % test)
                return
            self.reasons[test.id()] = last
            self.mark(test, "error")
            self.say("ERROR")

        def addSubTest(self, test, subtest, err):
            if err is None:
                return
            failure = issubclass(err[0], test.failureException)
            (self.failures if failure else self.errors).append((subtest, self._exc_info_to_string(err, subtest)))
            self.mark(test, "failed" if failure else "error")

    snapshot += [("score.Reporter", Reporter, members(Reporter), True)]
    result = unittest.TextTestRunner(stream=sys.stderr, verbosity=2, resultclass=Reporter).run(suite)
    result.check("the end of the run")
    failed = any(word in ("failed", "error") for word in result.outcomes.values())
    send({"done": result.testsRun})
    close(descriptor)
    sys.stdout.flush()
    sys.stderr.flush()
    # At once: nothing the code under test left for the end of the program runs after the report.
    exit_now(1 if failed else 0)


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--child":
        child(int(sys.argv[2]))
    else:
        parent()
