#!/usr/bin/env python3
"""Builds the tasks that grow out of a shared codebase: each task's repo/ and its solution folders, from a base
in Benchmark/bases and the task's patches in Benchmark/tasks/<id>/. Only the standard library, Python 3.9.

    make-task.py build [ID ...]                 writes Benchmark/Suites/<suite>/<id>/{repo,solution,...}
    make-task.py check [ID ...]                 the same into a scratch folder, and says what differs
    make-task.py checkout ID STAGE DEST         one stage as a whole tree, to edit
    make-task.py diff ID STAGE EDITED           writes Benchmark/tasks/<id>/<stage>.patch from an edited tree

Benchmark/tasks/<id>/make.json names the base, {"base": "ledger"}, and may name the suite ("work" if not). A base
may be layers, {"base": ["ledger", "ledger-full"]}: each folder's files laid over the ones before, as a bigger
variant of a codebase that adds and changes files but keeps its shape.
The stages:
    base            Benchmark/bases/<base> as it is, or its layers laid over each other
    repo            base + repo.patch (no repo.patch: the base itself). The task as the agent gets it.
    solution        repo + solution.patch. The reference.
    solution-alt    repo + solution-alt.patch. A second solution, written apart from the first.
    partial-NAME    repo + partial-NAME.patch. A plausible half fix, which must fail.
In the suite, repo/ is the whole tree and every other stage is an overlay: only the files its patch adds or
changes, whole, as the verifier lays them over the repository. So those patches may not delete files.

The patches are unified diffs with git's headers. They apply exactly, line for line, without fuzz: a patch that
no longer fits its base is an error, never a guess.
"""
import difflib
import json
import os
import re
import shutil
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
BENCHMARK = os.path.dirname(HERE)
BASES = os.path.join(BENCHMARK, "bases")
TASKS = os.path.join(BENCHMARK, "tasks")
SUITES = os.path.join(BENCHMARK, "Suites")
# What is never part of a tree: caches and the Finder's files.
SKIPPED = {".DS_Store", "__pycache__", "node_modules", ".git"}


class Fault(Exception):
    pass


# Trees, as {relative path: (bytes, executable)}.

def read_tree(root):
    tree = {}
    for folder, folders, names in os.walk(root):
        folders[:] = sorted(name for name in folders if name not in SKIPPED)
        for name in sorted(names):
            if name in SKIPPED or name.endswith(".pyc"):
                continue
            path = os.path.join(folder, name)
            with open(path, "rb") as handle:
                tree[os.path.relpath(path, root)] = (handle.read(), os.access(path, os.X_OK))
    return tree


def write_tree(tree, root):
    for path in sorted(tree):
        data, executable = tree[path]
        target = os.path.join(root, path)
        os.makedirs(os.path.dirname(target), exist_ok=True)
        with open(target, "wb") as handle:
            handle.write(data)
        os.chmod(target, 0o755 if executable else 0o644)


# Patches.

HUNK = re.compile(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")


def parse_patch(text, name):
    """The files of a patch: a list of (old path or None, new path or None, hunks). A hunk is
    (old start, old lines, new lines), each line with its ending, or without one where the patch says
    "No newline at end of file"."""
    lines = text.splitlines(keepends=True)
    files, index = [], 0
    while index < len(lines):
        line = lines[index]
        if not line.startswith("--- "):
            if line.startswith(("rename ", "copy ", "similarity ", "Binary ", "GIT binary patch")):
                raise Fault("%s: %s is not supported" % (name, line.strip()))
            index += 1
            continue
        if index + 1 >= len(lines) or not lines[index + 1].startswith("+++ "):
            raise Fault("%s, line %d: --- without +++" % (name, index + 1))
        old, new = path_of(line[4:], "a/"), path_of(lines[index + 1][4:], "b/")
        index += 2
        hunks = []
        while index < len(lines) and lines[index].startswith("@@"):
            match = HUNK.match(lines[index])
            if not match:
                raise Fault("%s, line %d: not a hunk header" % (name, index + 1))
            start = int(match.group(1))
            old_count = int(match.group(2)) if match.group(2) is not None else 1
            new_count = int(match.group(4)) if match.group(4) is not None else 1
            index += 1
            before, after = [], []
            while index < len(lines) and (len(before) < old_count or len(after) < new_count):
                line = lines[index]
                kind, body = line[:1], line[1:]
                if line.startswith("\\"):
                    raise Fault("%s, line %d: misplaced no-newline marker" % (name, index + 1))
                index += 1
                # A line with no newline at the end of its file is followed by git's marker.
                if index < len(lines) and lines[index].startswith("\\ No newline"):
                    body = body.rstrip("\n")
                    index += 1
                if kind == " " or (kind == "\n" and line == "\n"):
                    body = body if kind == " " else "\n"
                    before.append(body)
                    after.append(body)
                elif kind == "-":
                    before.append(body)
                elif kind == "+":
                    after.append(body)
                else:
                    raise Fault("%s, line %d: not a line of a hunk" % (name, index))
            if len(before) != old_count or len(after) != new_count:
                raise Fault("%s: a hunk of %s is cut short" % (name, new or old))
            hunks.append((start, before, after))
        files.append((old, new, hunks))
    return files


def path_of(text, prefix):
    text = text.rstrip("\n").split("\t")[0]
    if text == "/dev/null":
        return None
    if not text.startswith(prefix):
        raise Fault("a path without %s: %s" % (prefix, text))
    return text[len(prefix):]


def apply_patch(tree, text, name):
    """The tree with the patch applied. The tree given is left as it is."""
    tree = dict(tree)
    for old, new, hunks in parse_patch(text, name):
        if old is not None and old not in tree:
            raise Fault("%s changes %s, which is not there" % (name, old))
        if old is None and new in tree:
            raise Fault("%s adds %s, which is there already" % (name, new))
        if old is not None and new is not None and old != new:
            raise Fault("%s renames %s: not supported" % (name, old))
        source = tree[old][0].decode("utf-8").splitlines(keepends=True) if old is not None else []
        executable = tree[old][1] if old is not None else False
        result, cursor = [], 0
        for start, before, after in hunks:
            at = start - 1 if before else start
            if at < cursor or source[at:at + len(before)] != before:
                raise Fault("%s does not fit %s at line %d" % (name, old or new, start))
            result += source[cursor:at] + after
            cursor = at + len(before)
        result += source[cursor:]
        if new is None:
            if result:
                raise Fault("%s deletes %s but leaves lines in it" % (name, old))
            del tree[old]
        else:
            tree[new] = ("".join(result).encode("utf-8"), executable)
    return tree


def make_patch(before, after):
    """A unified diff with git's headers from one tree to another, files in path order."""
    out = []
    for path in sorted(set(before) | set(after)):
        a = before.get(path, (None, False))[0]
        b = after.get(path, (None, False))[0]
        if a == b:
            continue
        for data in (a, b):
            if data is not None and (b"\0" in data or not utf8(data)):
                raise Fault("%s is not text: binary files can't be patched" % path)
        old_lines = a.decode("utf-8").splitlines(keepends=True) if a is not None else []
        new_lines = b.decode("utf-8").splitlines(keepends=True) if b is not None else []
        out.append("diff --git a/%s b/%s\n" % (path, path))
        if a is None:
            out.append("new file mode 100644\n")
        elif b is None:
            out.append("deleted file mode 100644\n")
        out.append("--- %s\n" % ("a/" + path if a is not None else "/dev/null"))
        out.append("+++ %s\n" % ("b/" + path if b is not None else "/dev/null"))
        diff = difflib.unified_diff(old_lines, new_lines, n=3, lineterm="\n")
        for line in list(diff)[2:]:
            if line.startswith("@@"):
                out.append(line if line.endswith("\n") else line + "\n")
                continue
            if line.endswith("\n"):
                out.append(line)
            else:
                out.append(line + "\n\\ No newline at end of file\n")
    return "".join(out)


def utf8(data):
    try:
        data.decode("utf-8")
        return True
    except UnicodeDecodeError:
        return False


# Tasks.

def task_ids():
    return sorted(name for name in os.listdir(TASKS) if os.path.isfile(os.path.join(TASKS, name, "make.json")))


def settings(task_id):
    path = os.path.join(TASKS, task_id, "make.json")
    if not os.path.isfile(path):
        raise Fault("%s: no %s" % (task_id, os.path.relpath(path, BENCHMARK)))
    with open(path, encoding="utf-8") as handle:
        made = json.load(handle)
    layers = made.get("base")
    layers = [layers] if isinstance(layers, str) else layers
    if not layers or not all(isinstance(name, str) and name and os.path.isdir(os.path.join(BASES, name)) for name in layers):
        raise Fault("%s: no base %r" % (task_id, made.get("base")))
    made["layers"] = layers
    made.setdefault("suite", "work")
    return made


def stages(task_id):
    """The stages a task has beyond base and repo, by their patches."""
    names = [name[:-len(".patch")] for name in os.listdir(os.path.join(TASKS, task_id)) if name.endswith(".patch")]
    found = sorted(name for name in names if name != "repo")
    for name in found:
        if name not in ("solution", "solution-alt") and not re.match(r"^partial-[a-z0-9-]+$", name):
            raise Fault("%s: %s.patch is not a stage" % (task_id, name))
    if "solution" not in found:
        raise Fault("%s: no solution.patch" % task_id)
    return found


def patch_text(task_id, stage):
    path = os.path.join(TASKS, task_id, stage + ".patch")
    if not os.path.isfile(path):
        return None
    with open(path, encoding="utf-8") as handle:
        return handle.read()


def tree_at(task_id, stage):
    made = settings(task_id)
    base = {}
    for name in made["layers"]:
        base.update(read_tree(os.path.join(BASES, name)))
    if stage == "base":
        return base
    repo_patch = patch_text(task_id, "repo")
    repo = apply_patch(base, repo_patch, task_id + "/repo.patch") if repo_patch is not None else base
    if stage == "repo":
        return repo
    text = patch_text(task_id, stage)
    if text is None:
        raise Fault("%s: no %s.patch" % (task_id, stage))
    return apply_patch(repo, text, "%s/%s.patch" % (task_id, stage))


def overlay(repo, solved, task_id, stage):
    """What the verifier lays over the repository: the files the stage adds or changes."""
    gone = sorted(set(repo) - set(solved))
    if gone:
        raise Fault("%s/%s.patch deletes %s: an overlay can't" % (task_id, stage, ", ".join(gone)))
    return {path: value for path, value in solved.items() if repo.get(path) != value}


def build(task_id, destination):
    """Writes the task's generated folders into DESTINATION (the task's folder in its suite)."""
    repo = tree_at(task_id, "repo")
    folders = {"repo": repo}
    for stage in stages(task_id):
        folders[stage] = overlay(repo, tree_at(task_id, stage), task_id, stage)
        if not folders[stage]:
            raise Fault("%s/%s.patch changes nothing" % (task_id, stage))
    for name in generated(destination):
        shutil.rmtree(os.path.join(destination, name))
    for name, tree in folders.items():
        os.makedirs(os.path.join(destination, name), exist_ok=True)
        write_tree(tree, os.path.join(destination, name))
    return sorted(folders)


def generated(folder):
    """The folders of a task that make-task.py writes."""
    if not os.path.isdir(folder):
        return []
    return sorted(name for name in os.listdir(folder) if name in ("repo", "solution", "solution-alt") or name.startswith("partial-"))


def differences(a, b):
    tree_a, tree_b = read_tree(a), read_tree(b)
    found = ["only in the suite: " + path for path in sorted(set(tree_a) - set(tree_b))]
    found += ["missing from the suite: " + path for path in sorted(set(tree_b) - set(tree_a))]
    found += ["differs: " + path for path in sorted(set(tree_a) & set(tree_b)) if tree_a[path] != tree_b[path]]
    return found


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__.strip())
        return 0 if argv else 2
    command, rest = argv[0], argv[1:]
    try:
        if command in ("build", "check"):
            ids = rest or task_ids()
            wrong = 0
            for task_id in ids:
                made = settings(task_id)
                folder = os.path.join(SUITES, made["suite"], task_id)
                if command == "build":
                    if not os.path.isdir(folder):
                        raise Fault("%s: no task folder %s" % (task_id, os.path.relpath(folder, BENCHMARK)))
                    names = build(task_id, folder)
                    print("%s/%s: %s" % (made["suite"], task_id, ", ".join(names)))
                    continue
                scratch = tempfile.mkdtemp(prefix="make-task-")
                try:
                    names = build(task_id, scratch)
                    found = sorted(set(generated(folder)) ^ set(names))
                    found = ["a folder made by no patch, or a patch with no folder: " + name for name in found]
                    for name in names:
                        if os.path.isdir(os.path.join(folder, name)):
                            found += ["%s/%s" % (name, line) for line in differences(os.path.join(folder, name), os.path.join(scratch, name))]
                finally:
                    shutil.rmtree(scratch, ignore_errors=True)
                if found:
                    wrong += 1
                    print("%s/%s is not what its base and patches make:" % (made["suite"], task_id))
                    for line in found[:20]:
                        print("  " + line)
                else:
                    print("%s/%s: %s as made" % (made["suite"], task_id, ", ".join(names)))
            return 1 if wrong else 0
        if command == "checkout" and len(rest) == 3:
            task_id, stage, destination = rest
            if os.path.exists(destination) and os.listdir(destination):
                raise Fault("%s is not empty" % destination)
            write_tree(tree_at(task_id, stage), destination)
            return 0
        if command == "diff" and len(rest) == 3:
            task_id, stage, edited = rest
            if stage == "base":
                raise Fault("the base is edited in Benchmark/bases, not by a patch")
            before = tree_at(task_id, "base" if stage == "repo" else "repo")
            text = make_patch(before, read_tree(edited))
            path = os.path.join(TASKS, task_id, stage + ".patch")
            if not text:
                if stage == "repo" and os.path.exists(path):
                    os.remove(path)
                    print("the repository is the base: removed %s" % os.path.relpath(path, BENCHMARK))
                    return 0
                raise Fault("%s is the same as its stage before" % edited)
            if stage != "repo":
                overlay(tree_at(task_id, "repo"), read_tree(edited), task_id, stage)
            with open(path, "w", encoding="utf-8") as handle:
                handle.write(text)
            print("wrote %s" % os.path.relpath(path, BENCHMARK))
            return 0
    except Fault as fault:
        print("make-task: %s" % fault, file=sys.stderr)
        return 1
    print(__doc__.strip(), file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
