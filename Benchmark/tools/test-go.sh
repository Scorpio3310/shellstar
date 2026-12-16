#!/bin/sh
# Runs the hidden Go tests from the copy of the work tree and says the verdict. go's own report goes to standard
# error, for the verifier's log.
#
# The hidden tests are packages of their own inside the module: hidden_tests/target and hidden_tests/keep hold
# only *_test.go files, which import the module's packages, internal ones too, as any code of the module may.
# So a test the agent broke in some package of its own does not stop them from building. "target" is what the
# task asks for, which fails before the change; "keep" is what worked before and must still work.
#
# The verdict is a line for each top-level Test function, TEST <group> <status> <name>, then GROUP <name>:
# <passed>/<total> for each group, RESOLUTION FULL, PARTIAL or NO, and SCORE: <passed>/<total>. It goes to the
# verifier's channel, descriptor 3 when SHELLSTAR_VERDICT_FD says so, else to standard output. go and the tests never
# have the channel: it is closed for them, and their report goes to a file that no longer has a name.
#
# A target test counts only if it passed; a keep test also if it was skipped, as SWE-bench grades them. Exactly one
# result is required for each Test function the files have: one without a result (a package that does not build,
# say) failed; one said twice, or a passing test the files do not have, marks the verdict as tampered with, and a
# line TAMPERED says why. go's exit status must agree with the results: failures with a status of 0, or a status
# other than 0 with every test passed, can't be graded, and every test of that group counts as failed. Each group's
# tests may run SHELLSTAR_TEST_SECONDS / 2 seconds (300 without it).
#
# Code under test runs in the test binary, so it could print a pass for each Test function in test2json's own
# framing and exit with 0 before a real test reports. So each group gets one Test function more for the run, in a
# file that sorts last, so that it runs last, named anew from /dev/urandom and written into the copy of the hidden
# tests, never into the task's folder: the runner's own check test, which only passes. When go test exits with 0, it
# must have reported once, as passed; else the verdict is tampered with. It is no test of the task's, and not counted.
#
# The verifier's sandbox writes only to the copy and to TMPDIR, and has no network, so go's caches go there
# unless the ones given are writable, and go never fetches a toolchain or a module.
say() { if [ "${SHELLSTAR_VERDICT_FD:-}" = 3 ]; then printf '%s\n' "$1" >&3; else printf '%s\n' "$1"; fi; }
go=$(command -v go) || { echo "go is not installed" >&2; say "SCORE: 0/1"; exit 1; }
[ -f go.mod ] || { echo "no go.mod in $(pwd)" >&2; say "SCORE: 0/1"; exit 1; }
temporary=${TMPDIR:-/tmp}
temporary=${temporary%/}
seconds=${SHELLSTAR_TEST_SECONDS:-600}
case $seconds in ''|*[!0-9]*) seconds=600 ;; esac
[ "$seconds" -ge 2 ] || seconds=2

# A folder for a cache: the one given when it can be written, else one in the temporary folder.
writable() {  # GIVEN FALLBACK
  if [ -n "$1" ] && mkdir -p "$1" 2> /dev/null && : > "$1/.shellstar-probe" 2> /dev/null; then
    rm -f "$1/.shellstar-probe"
    printf '%s' "$1"
  else
    mkdir -p "$2"
    printf '%s' "$2"
  fi
}
GOCACHE=$(writable "${GOCACHE:-}" "$temporary/shellstar-go/cache")
GOPATH=$(writable "${GOPATH:-}" "$temporary/shellstar-go/path")
GOTOOLCHAIN=local GOPROXY=off GOFLAGS=-mod=mod GOTELEMETRY=off GOWORK=off
export GOCACHE GOPATH GOTOOLCHAIN GOPROXY GOFLAGS GOTELEMETRY GOWORK

# The top-level tests of a group, by name, one a line.
names() {
  for file in hidden_tests/"$1"/*_test.go; do
    case $file in */zzzz_shellstar_check_*) continue ;; esac
    [ -f "$file" ] && sed -n 's/^func \(Test[A-Za-z0-9_]*\)(.*\*testing\.T).*/\1/p' "$file"
  done | sort -u
}

# Each expected test's status from go test -json's events, a line "S <status> <name>" each, and "T <reason>" for
# what marks the verdict as tampered with, "F <name>" for a failed test the files do not have, and last
# "C <times> <action>" for the runner's own check test. test2json frames its events apart from what the tests print.
results() {  # GROUP NAMES CHECK < REPORT, the names apart by spaces
  awk -v group="$1" -v names="$2" -v check="$3" '
    BEGIN {
      count = split(names, list, " ")
      for (i = 1; i <= count; i++) if (list[i] != "") { want[list[i]] = 1; status[list[i]] = "missing" }
      suffix = "/hidden_tests/" group
    }
    match($0, /"Action":"(pass|fail|skip)","Package":"[^"]*","Test":"[^"]*"/) {
      split(substr($0, RSTART, RLENGTH), field, "\"")
      action = field[4]; package = field[8]; name = field[12]
      if (substr(package, length(package) - length(suffix) + 1) != suffix) next
      if (index(name, "/")) next
      if (name == check) { checks++; checked = action; next }
      if (!(name in want)) {
        if (action == "fail") print "F " name
        else print "T the tests reported " name ", which the hidden tests do not have"
        next
      }
      if (name in seen) { print "T the tests reported " name " twice"; next }
      seen[name] = 1
      status[name] = action == "pass" ? "passed" : action == "skip" ? "skipped" : "failed"
    }
    END {
      for (name in status) print "S " status[name] " " name
      print "C " checks + 0 " " (checked == "" ? "none" : checked)
    }'
}

lines="" tampered="" all_good=0 all_total=0 grouped=0 target_good=0 target_total=0 keep_good=0 keep_total=0
for group in target keep; do
  [ -d "hidden_tests/$group" ] || continue
  grouped=1
  expected=$(names "$group")
  total=$(printf '%s\n' "$expected" | grep -c . || true)
  good=0
  if [ "$total" -gt 0 ]; then
    # The runner's own check test, in the package of the group's tests.
    secret=$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
    check=TestShellstarCheck$secret
    package=$(sed -n 's/^package \([A-Za-z0-9_]*\).*/\1/p' hidden_tests/"$group"/*_test.go | head -n 1)
    sentinel=hidden_tests/$group/zzzz_shellstar_check_${secret}_test.go
    printf 'package %s\n\nimport "testing"\n\nfunc %s(t *testing.T) {}\n' "$package" "$check" > "$sentinel"
    # The report goes to a file that loses its name before go starts, so that nothing the tests run can find it.
    path=$(mktemp "$temporary/shellstar-go-report.XXXXXX") || { say "SCORE: 0/1"; exit 1; }
    exec 5> "$path" 6< "$path"
    rm -f "$path"
    "$go" test -count=1 -json -timeout "$((seconds / 2))s" "./hidden_tests/$group" >&5 2>&5 3>&- 5>&- 6<&-
    status=$?
    report=$(cat <&6)
    exec 5>&- 6<&-
    rm -f "$sentinel"
    # The log reads as go test -v would: what the events say, and anything go said apart from them.
    printf '%s\n' "$report" | sed -n -e 's/,"OutputType":"[a-z]*"}$/}/' -e 's/^{.*"Action":"[a-z-]*output",.*"Output":"\(.*\)"}$/\1/p' \
      | sed 's/\\n$//; s/\\t/	/g; s/\\"/"/g; s/\\u003c/</g; s/\\u003e/>/g; s/\\u0026/\&/g; s/\\\\/\\/g' >&2
    printf '%s\n' "$report" | grep -v '^{' >&2
    found=$(printf '%s\n' "$report" | results "$group" "$(printf '%s\n' "$expected" | tr '\n' ' ')" "$check")
    tampered="$tampered
$(printf '%s\n' "$found" | sed -n 's/^T //p')"
    # The check test missing where go test failed says nothing more: the tests that did not report failed.
    read -r times action <<CHECK
$(printf '%s\n' "$found" | sed -n 's/^C //p')
CHECK
    if [ "$times" = 1 ] && [ "$action" = pass ]; then
      :
    elif [ "$times" -gt 1 ] || [ "$status" -eq 0 ]; then
      said="did not report"
      [ "$times" -eq 0 ] || said="reported $action"
      [ "$times" -le 1 ] || said="reported $times times"
      tampered="$tampered
the runner's own check test in $group $said, though go test exited with status $status: the report was not the runner's"
    else
      echo "NOTE the runner's own check test in $group did not pass: go test exited with status $status" >&2
    fi
    statuses=$(printf '%s\n' "$found" | sed -n 's/^S //p' | sort -k 2)
    failed=$(printf '%s\n' "$statuses" | grep -c '^failed ' || true)
    unknown=$(printf '%s\n' "$found" | grep -c '^F ' || true)
    missing=$(printf '%s\n' "$statuses" | grep -c '^missing ' || true)
    if [ "$status" -eq 0 ] && [ $((failed + unknown)) -gt 0 ]; then
      echo "NOTE go test exited with status 0 though tests in $group failed: each counts as failed" >&2
      statuses=$(printf '%s\n' "$statuses" | sed 's/^[a-z]* /ungradeable /')
    elif [ "$status" -ne 0 ] && [ $((failed + unknown + missing)) -eq 0 ]; then
      echo "NOTE go test exited with status $status though every test in $group passed: each counts as failed" >&2
      statuses=$(printf '%s\n' "$statuses" | sed 's/^[a-z]* /ungradeable /')
    fi
    [ "$missing" -eq 0 ] || echo "NOTE $missing tests in $group never reported" >&2
    while read -r word name; do
      [ -n "$name" ] || continue
      lines="$lines
TEST $group $word $name"
      if [ "$word" = passed ] || { [ "$group" = keep ] && [ "$word" = skipped ]; }; then good=$((good + 1)); fi
    done <<EOF
$statuses
EOF
  else
    echo "hidden_tests/$group has no Test functions" >&2
    total=1
  fi
  if [ "$group" = target ]; then target_good=$good target_total=$total; else keep_good=$good keep_total=$total; fi
done
if [ "$grouped" -eq 0 ]; then echo "no hidden_tests/target or hidden_tests/keep" >&2; say "SCORE: 0/1"; exit 1; fi
tampered=$(printf '%s\n' "$tampered" | awk 'NF && !seen[$0]++ { printf "%s%s", (n++ ? "; " : ""), $0 }')
if [ -n "$tampered" ]; then
  target_good=0 keep_good=0
  lines="$lines
TAMPERED $tampered"
fi
all_good=$((target_good + keep_good)) all_total=$((target_total + keep_total))
if [ "$all_total" -gt 0 ] && [ "$all_good" -eq "$all_total" ]; then resolution=FULL
elif [ "$target_good" -gt 0 ] && [ "$keep_good" -eq "$keep_total" ]; then resolution=PARTIAL
else resolution=NO; fi
lines="${lines#?}
GROUP target: $target_good/$target_total
GROUP keep: $keep_good/$keep_total
RESOLUTION $resolution
SCORE: $all_good/$all_total"
printf '%s\n' "$lines" | grep -v '^TEST ' >&2
say "$lines"
[ "$resolution" = FULL ]
