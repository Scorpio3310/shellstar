#!/bin/bash
# Checks the Harness Benchmark's task suites without the app: each task is complete, its untouched starting
# repository fails its hidden tests (the null agent must never pass), the reference solution passes them,
# and three runs of the reference give the same score (a verifier that wavers would make results noise).
#
#   ./Tests/suite.sh            every suite in Benchmark/Suites
#   ./Tests/suite.sh core       one suite
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD/Benchmark/Suites
tools=$PWD/Benchmark/tools
work=$(mktemp -d "${TMPDIR:-/tmp}/shellstar-suite.XXXXXX")
trap 'rm -rf "$work"' EXIT

pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAILED: %s\n' "$1" >&2; exit 1; }

# One field of a JSON file, as compact JSON. python3 reads it: the suites' own tests need it anyway.
field() { /usr/bin/python3 -c 'import json,sys; v=json.load(open(sys.argv[1])).get(sys.argv[2]); print(json.dumps(v) if v is not None else "")' "$1" "$2"; }

# Lays a task out as the verifier does: the work tree, the hidden tests beside it as hidden_tests/, and the
# protected files put back from the task. The second argument is what the agent did: nothing, or the solution.
prepare() {  # TASK_DIR WITH_SOLUTION DEST
  local task=$1 with=$2 dest=$3
  rm -rf "$dest"
  mkdir -p "$dest"
  cp -R "$task/repo/." "$dest/"
  if [[ "$with" == solution ]]; then cp -R "$task/solution/." "$dest/"; fi
  mkdir -p "$dest/hidden_tests"
  cp -R "$task/tests/." "$dest/hidden_tests/"
}

# Runs the task's verify command in a prepared folder: its exit status, and the SCORE line it printed.
verify() {  # TASK_DIR DEST → sets status and score
  local task=$1 dest=$2 word
  local -a command=()
  # The command is a list of words, handed over as they are, never through a shell string.
  while IFS= read -r -d '' word; do command+=("$word"); done \
    < <(/usr/bin/python3 -c 'import json,sys; sys.stdout.write("".join(w + "\0" for w in json.load(open(sys.argv[1]))["verify"]["command"]))' "$task/task.json")
  set +e
  output=$(cd "$dest" && env LC_ALL=C "${command[@]}" 2> "$dest.stderr")
  status=$?
  set -e
  score=$(printf '%s\n' "$output" | grep -E '^SCORE: [0-9]+/[0-9]+$' || true)
  [[ $(printf '%s\n' "$score" | grep -c . || true) == 1 ]] || { cat "$dest.stderr" >&2; fail "$(basename "$task"): one SCORE line on stdout, got: $output"; }
}

suites=("$@")
if (( ${#suites[@]} == 0 )); then
  for folder in "$root"/*/; do suites+=("$(basename "$folder")"); done
fi
for suite in "${suites[@]}"; do
  dir=$root/$suite
  [[ -f "$dir/suite.json" ]] || fail "$suite: suite.json is missing"
  [[ "$(field "$dir/suite.json" id)" == "\"$suite\"" ]] || fail "$suite: the suite's id is its folder's name"
  tasks=$(/usr/bin/python3 -c 'import json,sys; print("\n".join(json.load(open(sys.argv[1]))["tasks"]))' "$dir/suite.json")
  for id in $tasks; do
    task=$dir/$id
    # Every field the app reads, of the right kind, and every part of the task.
    /usr/bin/python3 - "$task/task.json" "$id" <<'PY' || fail "$id: task.json"
import json, sys
t = json.load(open(sys.argv[1]))
assert t["id"] == sys.argv[2], "id is the folder's name"
assert isinstance(t["title"], str) and 0 < len(t["title"]) <= 40, "a short title"
assert t["version"] == 1
assert t["language"] in ("python", "javascript", "shell")
assert t["difficulty"] in ("easy", "medium", "hard")
assert isinstance(t["tags"], list) and all(isinstance(x, str) for x in t["tags"])
assert t["timeout"] in (600, 1200)
assert isinstance(t["maxTurns"], int) and t["maxTurns"] > 0
assert t["requires"] and set(t["requires"]) <= {"python3", "node", "sh"}
assert isinstance(t["protected"], list) and t["protected"]
v = t["verify"]
assert v["command"][:1] == ["sh"] and isinstance(v["timeout"], int) and 0 < v["timeout"] <= 300
PY
    for part in instruction.md repo tests/test.sh solution; do
      [[ -e "$task/$part" ]] || fail "$id: $part is missing"
    done
    for path in $(/usr/bin/python3 -c 'import json,sys; print("\n".join(json.load(open(sys.argv[1]))["protected"]))' "$task/task.json"); do
      [[ -e "$task/repo/$path" ]] || fail "$id: the protected path $path is not in repo/"
    done
    if grep -qiE 'hidden|SCORE:' "$task/instruction.md"; then fail "$id: the instruction speaks of the hidden tests"; fi
    # The tasks share their runners. A copy that drifted from Benchmark/tools would score by other rules.
    for runner in score.py; do
      [[ ! -e "$task/tests/$runner" ]] || cmp -s "$task/tests/$runner" "$tools/$runner" || fail "$id: tests/$runner is not Benchmark/tools/$runner"
    done
    cmp -s "$task/tests/test.sh" "$tools/test-python.sh" || cmp -s "$task/tests/test.sh" "$tools/test-node.sh" \
      || fail "$id: tests/test.sh is neither of the runners in Benchmark/tools"
    pass "$suite/$id has its task.json, instruction, repository, hidden tests and solution"

    prepare "$task" none "$work/$id-null"
    verify "$task" "$work/$id-null"
    (( status != 0 )) || fail "$id: the untouched repository passes ($score)"
    [[ "$score" != "SCORE: "*"/0" ]] || fail "$id: no hidden test ran"
    pass "$suite/$id fails untouched · $score"

    first=""
    for run in 1 2 3; do
      prepare "$task" solution "$work/$id-solved"
      verify "$task" "$work/$id-solved"
      total=${score#*/}
      (( status == 0 )) && [[ "$score" == "SCORE: $total/$total" ]] || { cat "$work/$id-solved.stderr" >&2; fail "$id: the solution does not pass ($score, exit $status)"; }
      (( total >= 8 && total <= 16 )) || fail "$id: $total hidden tests, not 8 to 16"
      [[ -z "$first" || "$first" == "$score" ]] || fail "$id: run $run says $score, run 1 said $first"
      first=$score
    done
    pass "$suite/$id passes with its solution, three times alike · $score"
  done
done

# Two of the core tasks are made by scripts: a log of some 3,000 lines and a file of some 2,500. What is in the suite
# must be what the scripts make, so that a task can be changed by changing its script and nothing is lost.
if [[ -d "$root/core" ]] && [[ " ${suites[*]} " == *" core "* ]]; then
  for made in "py-log-triage make-log-triage-log.py repo/logs/import-2026-03-14.log" \
              "js-big-file-edit make-big-file.py repo/lib/formatters.js solution/lib/formatters.js tests/formatters-expected.json"; do
    set -- $made
    id=$1 script=$2
    shift 2
    rm -rf "$work/made"
    cp -R "$root/core/$id" "$work/made"
    /usr/bin/python3 "$tools/$script" "$work/made" > /dev/null || fail "$id: $script does not run"
    for file in "$@"; do
      cmp -s "$work/made/$file" "$root/core/$id/$file" || fail "$id: $file is not what $script makes"
    done
    pass "core/$id: $* as Benchmark/tools/$script makes them"
  done
fi
