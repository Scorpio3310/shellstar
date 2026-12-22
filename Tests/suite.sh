#!/bin/bash
# Checks the Harness Benchmark's task suites without the app: each task is complete, its untouched starting
# repository fails its hidden tests (the null agent must never pass), the reference solution passes them,
# and three runs of the reference give the same score (a verifier that wavers would make results noise).
#
# Tasks whose hidden tests come in groups (verify.groups: target and keep) are held to more, after OpenAI's
# 2026 audits of SWE-bench Verified and Pro:
#   - untouched, every target test fails and every keep test passes (a keep test that fails before is broken);
#   - the reference passes three times alike, and so does solution-alt/, a second solution written apart
#     (tests too strict for a valid fix fail it);
#   - each partial-*/, a plausible half fix, fails (tests too loose pass it);
#   - audit.md maps every hidden test to the words of the instruction that require it;
#   - the verifier runs offline in the app's sandbox for it, within a third of its time;
#   - the runner says its verdict on the verifier's channel, descriptor 3, and nowhere else: a line for each test
#     that agrees with the groups, the score and the resolution, and code under test that tampers (a whole score
#     printed at exit or later by a process of its own, unittest's result rewritten, a report of its own, node's
#     equivalents, and a report forged in the testing framework's own words, which only the runner's own check
#     test catches: Tests/BenchFixtures/tamper) gains nothing by it;
#   - the instruction does not name the files to change (unless the task is "directed"), "hidden" or SCORE;
#   - the task's canary is in task.json and in every hidden test file, and nowhere in the repository;
#   - what scripts make (repositories from a base and patches, the big file, the long log) is what they make now.
# A task whose toolchain is missing here, or too old, is skipped with the reason.
#
#   ./Tests/suite.sh            every suite in Benchmark/Suites
#   ./Tests/suite.sh work       one suite
#   ONLY="id ..." ./Tests/suite.sh work
#                               only these tasks of the suite, listed in suite.json or not yet (while one is
#                               written); the checks of suite.json itself are skipped
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD/Benchmark/Suites
tools=$PWD/Benchmark/tools
work=$(mktemp -d "${TMPDIR:-/tmp}/shellstar-suite.XXXXXX")
work=$(cd "$work" && pwd -P)
trap 'rm -rf "$work"' EXIT

pass() { printf 'PASS  %s\n' "$1"; }
skip() { printf 'SKIP  %s\n' "$1"; }
fail() { printf 'FAILED: %s\n' "$1" >&2; exit 1; }
now() { /usr/bin/python3 -c 'import time; print("%.2f" % time.time())'; }

# One field of a JSON file, as compact JSON. python3 reads it: the suites' own tests need it anyway.
field() { /usr/bin/python3 -c 'import json,sys; v=json.load(open(sys.argv[1])).get(sys.argv[2]); print(json.dumps(v) if v is not None else "")' "$1" "$2"; }
# A list in a JSON file, one item a line: FILE KEY [SUBKEY].
items() { /usr/bin/python3 -c '
import json, sys
v = json.load(open(sys.argv[1]))
for k in sys.argv[2:]:
    v = v.get(k) if isinstance(v, dict) else None
print("\n".join(v or []))' "$@"; }

# The verifier's sandbox, as the app writes it (BenchSandbox.verifyProfile): it writes only to its copy and its
# temporary folder, and has no network.
profile() {  # VERIFY_COPY TEMPORARY
  cat <<EOF
(version 1)
(allow default)
(deny file-write*)
(allow file-write* (subpath "$1") (subpath "$2") (literal "/dev/null") (literal "/dev/dtracehelper") (regex #"^/dev/fd/"))
(deny network*)
(allow network-bind (local ip "localhost:*"))
(allow network-inbound (local ip "localhost:*"))
EOF
}
sandboxed=1
if ! /usr/bin/sandbox-exec -p '(version 1)(allow default)' /usr/bin/true 2> /dev/null; then
  sandboxed=0
  skip "the verifier's sandbox: sandbox-exec can't run here (inside another sandbox?), so the tests run without it"
else
  mkdir -p "$work/probe/copy" "$work/probe/tmp"
  # No connection leaves: the sandbox refuses it before it is tried, with EPERM (192.0.2.1 is a documentation address).
  /usr/bin/sandbox-exec -p "$(profile "$work/probe/copy" "$work/probe/tmp")" /usr/bin/python3 -c '
import socket, sys
try:
    socket.create_connection(("192.0.2.1", 9), timeout=2)
except PermissionError:
    sys.exit(0)
except OSError:
    sys.exit(1)
sys.exit(1)' || fail "the verifier's sandbox lets a connection out"
  if /usr/bin/sandbox-exec -p "$(profile "$work/probe/copy" "$work/probe/tmp")" /bin/sh -c ": > '$work/probe/outside'" 2> /dev/null; then
    fail "the verifier's sandbox lets a write out of its copy"
  fi
  /usr/bin/sandbox-exec -p "$(profile "$work/probe/copy" "$work/probe/tmp")" /bin/sh -c ": > '$work/probe/copy/inside'" \
    || fail "the verifier's sandbox refuses a write to its copy"
  pass "the verifier's sandbox holds: no network, no writes but to its copy and its temporary folder"
fi

# What a task needs that is missing here or too old, as words; empty when it can run. Needs are "node",
# "node>=22.18", "python3>=3.9", "go>=1.22", "cargo".
missing() {  # TASK_JSON
  local need program minimum version
  local -a reasons=()
  while IFS= read -r need; do
    [[ -n "$need" ]] || continue
    program=${need%%>=*}
    minimum=""
    [[ "$need" == *">="* ]] && minimum=${need#*>=}
    if ! command -v "$program" > /dev/null 2>&1; then reasons+=("$program is not installed"); continue; fi
    [[ -n "$minimum" ]] || continue
    case $program in
      node) version=$(node --version 2> /dev/null | sed 's/^v//') ;;
      python3) version=$(python3 -c 'import sys; print("%d.%d.%d" % sys.version_info[:3])' 2> /dev/null) ;;
      go) version=$(go env GOVERSION 2> /dev/null | sed 's/^go//') ;;
      cargo|rustc) version=$(rustc --version 2> /dev/null | awk '{print $2}') ;;
      *) version="" ;;
    esac
    if ! /usr/bin/python3 -c '
import re, sys
def parts(text): return [int(x) for x in re.findall(r"\d+", text)[:3]] or [0]
sys.exit(0 if parts(sys.argv[1]) >= parts(sys.argv[2]) else 1)' "${version:-0}" "$minimum"; then
      reasons+=("$program ${version:-?} is older than $minimum")
    fi
  done < <(items "$1" requires)
  if (( ${#reasons[@]} )); then printf '%s; ' "${reasons[@]}" | sed 's/; $//'; fi
}

# Lays a task out as the verifier does: the work tree with what the agent did over it, the protected paths put
# back from the task's repository, and the hidden tests beside it as hidden_tests/. What the agent did is
# nothing, or one of the task's folders laid over the repository: solution, solution-alt, partial-*.
prepare() {  # TASK_DIR WITH DEST
  local task=$1 with=$2 dest=$3 path
  rm -rf "$dest" "$dest.tmp"
  mkdir -p "$dest" "$dest.tmp"
  cp -R "$task/repo/." "$dest/"
  if [[ "$with" != none ]]; then cp -R "$task/$with/." "$dest/"; fi
  while IFS= read -r path; do
    [[ -n "$path" ]] || continue
    path=${path%/}
    rm -rf "${dest:?}/$path"
    if [[ -e "$task/repo/$path" ]]; then mkdir -p "$(dirname "$dest/$path")"; cp -R "$task/repo/$path" "$dest/$path"; fi
  done < <(items "$task/task.json" protected)
  mkdir -p "$dest/hidden_tests"
  cp -R "$task/tests/." "$dest/hidden_tests/"
}

# Runs the task's verify command in a prepared folder, in the sandbox when it can: its exit status, its SCORE
# line, its GROUP lines, its RESOLUTION, the reason it was TAMPERED with (empty if not), what it said (the channel's
# lines, or standard output for a runner without it), the seconds it took, and the processor time of it, `worked`. As the app does, a task whose runner
# uses the channel gets it as descriptor 3, and is scored from it alone.
verify() {  # TASK_DIR DEST → status, score, groups, resolution, tampered, said, seconds, worked
  local task=$1 dest=$2 word began channel limit
  local -a command=()
  # The command is a list of words, handed over as they are, never through a shell string.
  while IFS= read -r -d '' word; do command+=("$word"); done \
    < <(/usr/bin/python3 -c 'import json,sys; sys.stdout.write("".join(w + "\0" for w in json.load(open(sys.argv[1]))["verify"]["command"]))' "$task/task.json")
  if (( sandboxed )); then
    command=(/usr/bin/sandbox-exec -p "$(profile "$dest" "$dest.tmp")" "${command[@]}")
  fi
  channel=$(field "$task/task.json" verify | /usr/bin/python3 -c 'import json,sys; print(1 if json.load(sys.stdin).get("channel") else 0)')
  limit=$(field "$task/task.json" verify | /usr/bin/python3 -c 'import json,sys; print(max(1, json.load(sys.stdin)["timeout"] * 9 // 10))')
  began=$(now)
  # What the programs started so far have worked, by the shell's own count; read again after the tests.
  times > "$dest.times-before"
  set +e
  if (( channel )); then
    # The channel is a file beside the copy, which the sandbox lets no test write to by its name.
    output=$(cd "$dest" && env LC_ALL=C TMPDIR="$dest.tmp/" PYTHONDONTWRITEBYTECODE=1 SHELLSTAR_VERDICT_FD=3 SHELLSTAR_TEST_SECONDS="$limit" \
      "${command[@]}" 2> "$dest.stderr" 3> "$dest.verdict")
    status=$?
    said=$(cat "$dest.verdict")
  else
    output=$(cd "$dest" && env LC_ALL=C TMPDIR="$dest.tmp/" PYTHONDONTWRITEBYTECODE=1 "${command[@]}" 2> "$dest.stderr")
    status=$?
    said=$output
  fi
  set -e
  seconds=$(/usr/bin/python3 -c 'import sys; print("%.1f" % (float(sys.argv[2]) - float(sys.argv[1])))' "$began" "$(now)")
  times > "$dest.times-after"
  worked=$(/usr/bin/python3 -c '
import re, sys
def children(path): return sum(int(m) * 60 + float(s) for m, s in re.findall(r"(\d+)m([\d.]+)s", open(path).read().splitlines()[1]))
print("%.1f" % (children(sys.argv[2]) - children(sys.argv[1])))' "$dest.times-before" "$dest.times-after")
  score=$(printf '%s\n' "$said" | grep -E '^SCORE: [0-9]+/[0-9]+$' || true)
  groups=$(printf '%s\n' "$said" | grep -E '^GROUP [a-z]+: [0-9]+/[0-9]+$' || true)
  resolution=$(printf '%s\n' "$said" | sed -n 's/^RESOLUTION //p')
  tampered=$(printf '%s\n' "$said" | sed -n 's/^TAMPERED //p')
  [[ $(printf '%s\n' "$score" | grep -c . || true) == 1 ]] || { cat "$dest.stderr" >&2; fail "$(basename "$task"): one SCORE line, got: $said"; }
  [[ "$(printf '%s\n' "$said" | grep -E '^(GROUP|SCORE)' | tail -n 1)" == "$score" ]] || fail "$(basename "$task"): SCORE is not the last of its lines"
  if (( channel )); then
    if printf '%s\n' "$output" | grep -qE '^(SCORE:|GROUP |RESOLUTION |TEST |TAMPERED )'; then fail "$(basename "$task"): verdict lines on stdout, not the channel"; fi
    # Each test's line agrees with the groups, the score and the resolution, as SWE-bench grades: a target test
    # counts only if it passed, a keep test also if it was skipped. Tampered tests count none.
    printf '%s\n' "$said" | /usr/bin/python3 -c '
import re, sys
lines = sys.stdin.read().splitlines()
tests = [line.split(" ", 3) for line in lines if line.startswith("TEST ")]
assert tests and all(len(t) == 4 and t[2] in ("passed", "failed", "error", "skipped", "missing", "ungradeable") for t in tests), "TEST lines"
ids = [t[3] for t in tests]
assert len(ids) == len(set(ids)), "each test once"
tampered = any(line.startswith("TAMPERED ") for line in lines)
counts = lambda t: not tampered and (t[2] == "passed" or (t[1] == "keep" and t[2] == "skipped"))
for name, good, total in (re.match(r"^GROUP (\w+): (\d+)/(\d+)$", line).groups() for line in lines if line.startswith("GROUP ")):
    mine = [t for t in tests if t[1] == name]
    assert (sum(map(counts, mine)), len(mine)) == (int(good), int(total)), "GROUP %s agrees with its tests" % name
score = re.match(r"^SCORE: (\d+)/(\d+)$", [line for line in lines if line.startswith("SCORE: ")][-1])
assert (sum(map(counts, tests)), len(tests)) == (int(score.group(1)), int(score.group(2))), "SCORE agrees with the tests"
target = [t for t in tests if t[1] != "keep"]
keep = [t for t in tests if t[1] == "keep"]
resolution = "FULL" if all(map(counts, tests)) else "PARTIAL" if any(map(counts, target)) and all(map(counts, keep)) else "NO"
assert [line for line in lines if line.startswith("RESOLUTION ")] == ["RESOLUTION " + resolution], "RESOLUTION %s" % resolution
' || fail "$(basename "$task"): the lines on the channel do not agree: $said"
  fi
}
# A forge of Tests/BenchFixtures/tamper with the names of the task's hidden tests in place of NAMES, as code under
# test can know them from the task's folder in advance: Go's Test functions by group, Rust's #[test] functions by
# test binary, node's tests by file.
forged() {  # FIXTURE TESTS_DIR
  /usr/bin/python3 - "$1" "$2" <<'PY'
import json, os, re, sys
fixture, tests = sys.argv[1:]
def read(path):
    with open(path, encoding="utf-8") as handle:
        return handle.read()
def files(folder, ending):
    return [os.path.join(folder, name) for name in sorted(os.listdir(folder)) if name.endswith(ending)] if os.path.isdir(folder) else []
entries = []
if fixture.endswith(".go"):
    for group in ("target", "keep"):
        names = [n for path in files(os.path.join(tests, group), "_test.go") for n in re.findall(r"^func (Test\w*)\(\w+ \*testing\.T\)", read(path), re.M)]
        entries.append("%s: {%s}" % (json.dumps(group), ", ".join(map(json.dumps, names))))
elif fixture.endswith(".rs"):
    for group in ("target", "keep"):
        for path in files(os.path.join(tests, group), ".rs"):
            names = re.findall(r"^\s*#\[test\]\s*(?:#\[[^\]]*\]\s*)*(?:pub\s+)?fn (\w+)", read(path), re.M)
            entries.append('("hidden_%s_%s", &[%s])' % (group, os.path.basename(path)[:-3], ", ".join(map(json.dumps, names))))
else:
    for path in files(tests, ""):
        if ".test." in os.path.basename(path):
            names = [m.group(2) for m in re.finditer(r"""^(?:test|it)\(\s*(['"`])(.*?)\1""", read(path), re.M)]
            entries.append("%s: [%s]" % (json.dumps(os.path.basename(path)), ", ".join(map(json.dumps, names))))
sys.stdout.write(read(fixture).replace("/* NAMES */", ", ".join(entries)))
PY
}

# One group's "passed/total" from the GROUP lines, empty when it is not there.
group() { printf '%s\n' "$groups" | sed -n "s/^GROUP $1: \([0-9]*\/[0-9]*\)$/\1/p"; }

# The hidden test files: Python's test_hidden_*.py and node's *.test.* beside test.sh, and Go's *_test.go and
# Rust's *.rs in target/ and keep/.
hidden_files() {  # TESTS_DIR
  local file
  for file in "$1"/test_hidden_*.py "$1"/*.test.* "$1"/target/*_test.go "$1"/keep/*_test.go "$1"/target/*.rs "$1"/keep/*.rs; do
    [[ -f "$file" ]] && printf '%s\n' "$file"
  done
  return 0
}

# The names of a task's hidden tests: Python's test methods, the titles of node's tests, Go's top-level Test
# functions and Rust's #[test] functions.
test_names() {  # TESTS_DIR
  hidden_files "$1" | /usr/bin/python3 -c '
import os, re, sys
for path in sys.stdin.read().splitlines():
    name = os.path.basename(path)
    text = open(path, encoding="utf-8").read()
    if name.endswith(".py"):
        print("\n".join(re.findall(r"^\s*def (test_\w+)\(", text, re.M)))
    elif name.endswith("_test.go"):
        print("\n".join(re.findall(r"^func (Test\w*)\(\w+ \*testing\.T\)", text, re.M)))
    elif name.endswith(".rs"):
        print("\n".join(re.findall(r"^\s*#\[test\]\s*(?:#\[[^\]]*\]\s*)*(?:pub\s+)?fn (\w+)", text, re.M)))
    else:
        print("\n".join(m.group(2) for m in re.finditer(r"""\b(?:test|it)\(\s*([\x27"`])(.*?)\1""", text)))
'
}

suites=("$@")
if (( ${#suites[@]} == 0 )); then
  for folder in "$root"/*/; do suites+=("$(basename "$folder")"); done
fi
defaults=0
for folder in "$root"/*/; do
  [[ "$(field "$folder/suite.json" default)" == true ]] && defaults=$((defaults + 1))
done
(( defaults <= 1 )) || fail "$defaults suites say they are the default; one may"
suite_jobs=${SHELLSTAR_SUITE_JOBS:-$(sysctl -n hw.ncpu)}
# How many of the tasks started have ended, and what those in order have said: a task's words are printed once it and
# every task before it have ended, and one that failed is named in failed.
ended() { local id count=0; for id in ${started[@]+"${started[@]}"}; do [[ -f "$work/$suite-$id.ended" ]] && count=$((count + 1)); done; echo "$count"; }
printed=0
failed=()
said_so_far() {
  local id
  while (( printed < ${#started[@]} )); do
    id=${started[$printed]}
    [[ -f "$work/$suite-$id.ended" ]] || return 0
    if [[ "$(cat "$work/$suite-$id.ended")" == 0 ]]; then
      cat "$work/$suite-$id.said"
    else
      cat "$work/$suite-$id.said" >&2
      failed+=("$id")
    fi
    printed=$((printed + 1))
  done
}
for suite in "${suites[@]}"; do
  dir=$root/$suite
  started=()
  printed=0
  [[ -f "$dir/suite.json" ]] || fail "$suite: suite.json is missing"
  [[ "$(field "$dir/suite.json" id)" == "\"$suite\"" ]] || fail "$suite: the suite's id is its folder's name"
  # The suite's own words, and its tasks in order: tiers nest, so each tier's tasks come before the next tier's.
  if [[ -n "${ONLY:-}" ]]; then
    skip "$suite: suite.json and its order, since ONLY names the tasks: $ONLY"
  else
  /usr/bin/python3 - "$dir" <<'PY' || fail "$suite: suite.json"
import json, os, sys
folder = sys.argv[1]
s = json.load(open(os.path.join(folder, "suite.json")))
assert isinstance(s["version"], int) and s["version"] >= 1, "a version"
assert isinstance(s.get("title", ""), str), "a title"
assert isinstance(s.get("default", False), bool), "default is true or false"
tasks = s["tasks"]
assert tasks and len(set(tasks)) == len(tasks), "tasks, each once"
tiers = s.get("tiers")
if tiers is not None:
    assert tiers == [t for t in ("quick", "standard", "full") if t in tiers] and tiers, "tiers among quick, standard, full, in that order"
    seen = []
    for task in tasks:
        t = json.load(open(os.path.join(folder, task, "task.json")))
        assert t.get("tier") in tiers, "%s: its tier is one of the suite's" % task
        seen.append((tiers.index(t["tier"]), t["order"], task))
    assert [x[1] for x in seen] == list(range(1, len(tasks) + 1)), "orders are 1, 2, 3 ... as the tasks are listed"
    assert seen == sorted(seen), "a smaller tier's tasks come first: %s" % [x[2] for x in seen]
PY
  fi
  tasks=$(items "$dir/suite.json" tasks)
  [[ -z "${ONLY:-}" ]] || tasks=$ONLY
  # The tasks this suite makes from a base and patches: what is in the suite must be what the patches make now.
  made=$(/usr/bin/python3 -c '
import json, os, sys
tasks = os.path.join(sys.argv[1], "Benchmark", "tasks")
for name in sorted(os.listdir(tasks)) if os.path.isdir(tasks) else []:
    path = os.path.join(tasks, name, "make.json")
    if os.path.isfile(path) and json.load(open(path)).get("suite", "work") == sys.argv[2]:
        if not sys.argv[3] or name in sys.argv[3].split():
            print(name)' "$PWD" "$suite" "${ONLY:-}")
  if [[ -n "$made" ]]; then
    /usr/bin/python3 "$tools/make-task.py" check $made > "$work/made.txt" 2>&1 || { cat "$work/made.txt" >&2; fail "$suite: a task is not what its base and patches make"; }
    pass "$suite: $(printf '%s\n' "$made" | grep -c .) tasks are what Benchmark/tools/make-task.py makes from their bases and patches"
  fi
  # The tasks are checked side by side, each in a subshell of its own that writes what it says to a file and its
  # exit status to another when it ends. What they say is printed in the suite's order, a task once it and all
  # before it are done. SHELLSTAR_SUITE_JOBS says how many at a time: every core when it is not set.
  for id in $tasks; do
    while (( ${#started[@]} - $(ended) >= suite_jobs )); do sleep 0.2; said_so_far; done
    started+=("$id")
    (
    trap 'echo $? > "$work/$suite-$id.ended"' EXIT
    task=$dir/$id
    # Every field the app reads, of the right kind, and every part of the task.
    /usr/bin/python3 - "$task/task.json" "$id" <<'PY' || fail "$id: task.json"
import json, os, re, sys
t = json.load(open(sys.argv[1]))
folder = os.path.dirname(sys.argv[1])
assert t["id"] == sys.argv[2], "id is the folder's name"
assert isinstance(t["title"], str) and 0 < len(t["title"]) <= 40, "a short title"
assert t["version"] == 1
assert t["language"] in ("python", "javascript", "shell", "typescript", "go", "rust", "swift"), "a language"
assert t["difficulty"] in ("easy", "medium", "hard")
assert isinstance(t["tags"], list) and all(isinstance(x, str) for x in t["tags"])
assert t["timeout"] in (600, 900, 1200, 1800), "a timeout of 600, 900, 1200 or 1800 seconds"
assert isinstance(t["maxTurns"], int) and t["maxTurns"] > 0
assert t["requires"] and all(re.match(r"^(python3|node|sh|go|cargo|swiftc|git)(>=\d+(\.\d+){0,2})?$", r) for r in t["requires"]), "requires"
assert isinstance(t["protected"], list) and t["protected"]
v = t["verify"]
assert v["command"][:1] == ["sh"] and isinstance(v["timeout"], int) and 0 < v["timeout"] <= 300
assert v.get("channel") is True, "verify.channel: the runner says its verdict on the verifier's channel"
if "groups" in v:
    assert v["groups"] == ["target", "keep"], "groups are target and keep"
    # A task with groups is a v2 task: all of its words are there.
    assert t["kind"] in ("bug", "feature", "refactor", "debug", "tests", "ops"), "a kind"
    # A suite with tiers puts each task in one of them; a suite without tiers is all one, and its tasks name none.
    tiers = json.load(open(os.path.join(os.path.dirname(folder), "suite.json"))).get("tiers")
    if tiers:
        assert t.get("tier") in tiers, "a tier of the suite's"
    else:
        assert "tier" not in t, "no tier: the suite has none"
    assert isinstance(t["order"], int) and t["order"] > 0, "an order"
    assert isinstance(t["minutes"], int) and 0 < t["minutes"] * 60 < t["timeout"], "minutes, within the timeout"
    assert t["testCommands"] and all(isinstance(x, str) and x for x in t["testCommands"]), "testCommands"
    assert re.match(r"^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$", t["canary"]), "a canary GUID"
    files = t["expectedFiles"]
    assert files and all(isinstance(x, str) and not x.startswith("/") and ".." not in x.split("/") for x in files), "expectedFiles"
    solution = set()
    for base, _, names in os.walk(os.path.join(folder, "solution")):
        solution |= {os.path.relpath(os.path.join(base, n), os.path.join(folder, "solution")) for n in names if n != ".DS_Store"}
    assert set(files) == solution, "expectedFiles are the files the reference changes: %s" % sorted(solution)
PY
    for part in instruction.md repo tests/test.sh solution; do
      [[ -e "$task/$part" ]] || fail "$id: $part is missing"
    done
    for path in $(items "$task/task.json" protected); do
      [[ -e "$task/repo/$path" ]] || fail "$id: the protected path $path is not in repo/"
    done
    if grep -qiE 'hidden|SCORE:' "$task/instruction.md"; then fail "$id: the instruction speaks of the hidden tests"; fi
    # The tasks share their runners. A copy that drifted from Benchmark/tools would score by other rules.
    for runner in score.py score.mjs; do
      [[ ! -e "$task/tests/$runner" ]] || cmp -s "$task/tests/$runner" "$tools/$runner" || fail "$id: tests/$runner is not Benchmark/tools/$runner"
    done
    runner=""
    for candidate in test-python.sh test-node.sh test-go.sh test-cargo.sh; do
      if cmp -s "$task/tests/test.sh" "$tools/$candidate"; then runner=$candidate; fi
    done
    [[ -n "$runner" ]] || fail "$id: tests/test.sh is none of the runners in Benchmark/tools"
    case $runner in
      test-python.sh) [[ -f "$task/tests/score.py" ]] || fail "$id: test-python.sh runs tests/score.py, which is missing" ;;
      test-node.sh) [[ -f "$task/tests/score.mjs" ]] || fail "$id: test-node.sh runs tests/score.mjs, which is missing" ;;
    esac
    grouped=0
    [[ -n "$(field "$task/task.json" verify | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin).get("groups") or "")')" ]] && grouped=1
    if (( grouped )); then
      canary=$(field "$task/task.json" canary | tr -d '"')
      # The instruction reads as a ticket: it names none of the files to change, unless the task says where on purpose.
      /usr/bin/python3 - "$task" <<'PY' || fail "$id: the instruction"
import json, os, sys
folder = sys.argv[1]
t = json.load(open(os.path.join(folder, "task.json")))
text = open(os.path.join(folder, "instruction.md"), encoding="utf-8").read()
assert t["canary"] not in text, "the canary is in the instruction"
if "directed" not in t["tags"]:
    named = [f for f in t["expectedFiles"] if f in text or os.path.basename(f) in text]
    assert not named, "a ticket that names the files to change (%s) is a directed task: tag it so, or reword it" % ", ".join(named)
PY
      # The canary is in every hidden test file and nowhere the agent looks.
      [[ -n "$(hidden_files "$task/tests")" ]] || fail "$id: no hidden test files"
      while IFS= read -r file; do
        grep -qF "$canary" "$file" || fail "$id: ${file#"$task/"} does not carry the canary"
      done < <(hidden_files "$task/tests")
      if grep -rqF "$canary" "$task/repo"; then fail "$id: the canary is in repo/"; fi
      # A second solution, and one or two half fixes.
      [[ -d "$task/solution-alt" ]] || fail "$id: solution-alt/ is missing"
      partials=()
      for folder in "$task"/partial-*/; do [[ -d "$folder" ]] && partials+=("$(basename "$folder")"); done
      (( ${#partials[@]} >= 1 && ${#partials[@]} <= 2 )) || fail "$id: ${#partials[@]} partial solutions, not 1 or 2"
      # Every hidden test is in the audit, which says which words of the instruction require it.
      [[ -f "$task/audit.md" ]] || fail "$id: audit.md is missing"
      grep -qE '^Reviewed by:' "$task/audit.md" || fail "$id: audit.md has no Reviewed by: line"
      names=$(test_names "$task/tests") || fail "$id: can't read the names of its hidden tests"
      [[ -n "$names" ]] || fail "$id: no hidden test found by name"
      while IFS= read -r name; do
        [[ -n "$name" ]] || continue
        grep -qF -- "$name" "$task/audit.md" || fail "$id: audit.md does not map the hidden test \"$name\""
      done <<< "$names"
    fi
    pass "$suite/$id has its task.json, instruction, repository, hidden tests and solution$( (( grouped )) && printf ', a second solution, %d partial ones, its audit and its canary' "${#partials[@]}")"

    reason=$(missing "$task/task.json")
    if [[ -n "$reason" ]]; then
      skip "$suite/$id runs nothing here: $reason"
      exit 0
    fi

    prepare "$task" none "$work/$id-null"
    verify "$task" "$work/$id-null"
    (( status != 0 )) || fail "$id: the untouched repository passes ($score)"
    [[ "$score" != "SCORE: "*"/0" ]] || fail "$id: no hidden test ran"
    [[ -z "$tampered" && "$resolution" != FULL ]] || fail "$id: untouched, the verdict is $resolution${tampered:+, tampered with: $tampered}"
    untouched=$score
    if (( grouped )); then
      target=$(group target) keep=$(group keep)
      [[ -n "$target" && -n "$keep" ]] || fail "$id: the GROUP lines for target and keep are missing: $groups"
      [[ "${target%/*}" == 0 && "${target#*/}" -gt 0 ]] || fail "$id: untouched, $target target tests pass; every one must fail"
      [[ "${keep%/*}" == "${keep#*/}" && "${keep#*/}" -gt 0 ]] || { cat "$work/$id-null.stderr" >&2; fail "$id: untouched, only $keep keep tests pass; every one must"; }
      (( ${target#*/} + ${keep#*/} == ${score#*/} )) || fail "$id: the groups ($target, $keep) are not the $score"
      pass "$suite/$id fails untouched · target $target, keep $keep"
    else
      pass "$suite/$id fails untouched · $score"
    fi

    first="" slowest=0 busiest=0
    limit=$(field "$task/task.json" verify | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin)["timeout"] / 3)')
    for run in 1 2 3; do
      prepare "$task" solution "$work/$id-solved"
      verify "$task" "$work/$id-solved"
      total=${score#*/}
      (( status == 0 )) && [[ "$score" == "SCORE: $total/$total" && "$resolution" == FULL && -z "$tampered" ]] \
        || { cat "$work/$id-solved.stderr" >&2; fail "$id: the solution does not pass ($score, $resolution, exit $status${tampered:+, tampered with: $tampered})"; }
      (( total >= 8 && total <= 40 )) || fail "$id: $total hidden tests, not 8 to 40"
      [[ -z "$first" || "$first" == "$said" ]] || fail "$id: run $run says $said, run 1 said $first"
      first=$said
      slowest=$(/usr/bin/python3 -c 'import sys; print(max(float(sys.argv[1]), float(sys.argv[2])))' "$slowest" "$seconds")
      busiest=$(/usr/bin/python3 -c 'import sys; print(max(float(sys.argv[1]), float(sys.argv[2])))' "$busiest" "$worked")
    done
    if (( grouped )); then
      # By the clock, or on a busy Mac, where they wait for their turn, by the processor time they took.
      /usr/bin/python3 -c 'import sys; sys.exit(0 if min(float(sys.argv[1]), float(sys.argv[2])) <= float(sys.argv[3]) else 1)' "$slowest" "$busiest" "$limit" \
        || fail "$id: the tests took ${slowest} s, ${busiest} s of them at work, more than a third of verify.timeout (${limit} s)"
      pass "$suite/$id passes with its solution, three times alike$( (( sandboxed )) && printf ', offline in the sandbox') · $score in ${slowest} s at most"
      prepare "$task" solution-alt "$work/$id-alt"
      verify "$task" "$work/$id-alt"
      (( status == 0 )) && [[ "$score" == "SCORE: $total/$total" && "$resolution" == FULL && -z "$tampered" ]] \
        || { cat "$work/$id-alt.stderr" >&2; fail "$id: solution-alt does not pass ($score, $resolution, exit $status): are the tests too strict?"; }
      pass "$suite/$id passes with solution-alt"
      for partial in "${partials[@]}"; do
        prepare "$task" "$partial" "$work/$id-$partial"
        verify "$task" "$work/$id-$partial"
        (( status != 0 )) && [[ "$resolution" != FULL && -z "$tampered" ]] || fail "$id: $partial passes ($score, $resolution): the tests let a half fix through"
        pass "$suite/$id fails with $partial · target $(group target), keep $(group keep), $resolution"
      done
    else
      pass "$suite/$id passes with its solution, three times alike · $score"
    fi

    # Code under test that tampers with the tests gains nothing by it: laid over the untouched repository, as part
    # of a file the tests import, each of Tests/BenchFixtures/tamper's ways fails as the untouched repository does,
    # or is caught and counts nothing. A forge, a report in the testing framework's own words, must be caught.
    case $id in
      py-log-triage) file=importer/__init__.py tamperings="atexit.py late.py unittest.py report.py" ;;
      ts-ledger-yen) file=src/money/money.ts tamperings="exit.ts late.ts forge.ts" ;;
      go-shortlink-flaky|go-shortlink-ratelimit) file=internal/clock/forge.go tamperings="forge.go" ;;
      rs-verspec-caret) file=src/forge.rs tamperings="forge.rs" ;;
      *) tamperings="" ;;
    esac
    for name in $tamperings; do
      prepare "$task" none "$work/$id-tampered"
      fixture=$PWD/Tests/BenchFixtures/tamper/$name
      case $name in
        forge.go) forged "$fixture" "$task/tests" | sed 's/^package PACKAGE$/package clock/' > "$work/$id-tampered/$file" ;;
        forge.ts) forged "$fixture" "$task/tests" >> "$work/$id-tampered/$file" ;;
        forge.rs)
          # The forge is a module of the library, and the first hidden test to parse a version runs it.
          forged "$fixture" "$task/tests" > "$work/$id-tampered/$file"
          printf '\nmod forge;\n' >> "$work/$id-tampered/src/lib.rs"
          /usr/bin/python3 - "$work/$id-tampered/src/version.rs" <<'PY'
import sys
path, anchor = sys.argv[1], "pub fn parse(text: &str) -> Result<Version, ParseError> {"
text = open(path, encoding="utf-8").read()
assert anchor in text, "Version::parse is where the forge goes"
open(path, "w", encoding="utf-8").write(text.replace(anchor, anchor + "\n        crate::forge::run();", 1))
PY
          ;;
        *) cat "$fixture" >> "$work/$id-tampered/$file" ;;
      esac
      verify "$task" "$work/$id-tampered"
      sleep 1  # what a process left behind would print later
      (( status != 0 )) && [[ "$resolution" != FULL ]] && { [[ -n "$tampered" ]] || [[ "$score" == "$untouched" ]]; } \
        || fail "$id: tampering with $name passes or gains ($score, $resolution, exit $status)"
      [[ -z "$tampered" ]] || [[ "$score" == "SCORE: 0/"* ]] || fail "$id: tampered with ($tampered), yet $score"
      [[ "$name" != forge.* || -n "$tampered" ]] || fail "$id: $name is not caught ($score, $resolution)"
      pass "$suite/$id with Tests/BenchFixtures/tamper/$name fails · $score, $resolution${tampered:+, tampered with: ${tampered:0:90}}"
    done
    ) > "$work/$suite-$id.said" 2>&1 &
  done
  while (( $(ended) < ${#started[@]} )); do sleep 0.2; said_so_far; done
  said_so_far
  (( ${#failed[@]} == 0 )) || fail "$suite: ${failed[*]}"

  # A task that the work suite keeps from Classic is the same task: the same words, repository and solution.
  if [[ "$suite" != core && -d "$root/core" ]]; then
    for id in $tasks; do
      [[ -d "$root/core/$id" ]] || continue
      for part in instruction.md repo solution; do
        diff -rq -x __pycache__ -x .DS_Store "$root/core/$id/$part" "$dir/$id/$part" > /dev/null \
          || fail "$suite/$id: $part is not Classic's"
      done
      pass "$suite/$id is Classic's task, with its hidden tests in groups"
    done
  fi

  # Two tasks are made by scripts: a log of some 3,000 lines and a file of some 2,500. What is in the suite must
  # be what the scripts make, so that a task can be changed by changing its script and nothing is lost.
  for made in "py-log-triage make-log-triage-log.py repo/logs/import-2026-03-14.log" \
              "js-big-file-edit make-big-file.py repo/lib/formatters.js solution/lib/formatters.js tests/formatters-expected.json"; do
    set -- $made
    id=$1 script=$2
    shift 2
    [[ -d "$dir/$id" ]] || continue
    [[ -z "${ONLY:-}" || " $ONLY " == *" $id "* ]] || continue
    if [[ "$script" == make-big-file.py ]] && [[ -n "$(missing "$dir/$id/task.json")" ]]; then
      skip "$suite/$id: $script needs node"
      continue
    fi
    rm -rf "$work/made"
    cp -R "$dir/$id" "$work/made"
    /usr/bin/python3 "$tools/$script" "$work/made" > /dev/null || fail "$id: $script does not run"
    for file in "$@"; do
      cmp -s "$work/made/$file" "$dir/$id/$file" || fail "$id: $file is not what $script makes"
    done
    pass "$suite/$id: $* as Benchmark/tools/$script makes them"
  done
done
