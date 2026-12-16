#!/bin/sh
# Runs the hidden Rust tests from the copy of the work tree and says the verdict. cargo's own report goes to
# standard error, for the verifier's log.
#
# The hidden tests are integration tests: hidden_tests/target/*.rs and hidden_tests/keep/*.rs are copied into
# the crate's tests/ folder as hidden_<group>_<name>.rs and run as their own test targets, so they see the
# library's public API only, and a unit test the agent broke does not stop them from building. "target" is what
# the task asks for, which fails before the change; "keep" is what worked before and must still work.
#
# The verdict is a line for each #[test] function, TEST <group> <status> <file> > <name>, then GROUP <name>:
# <passed>/<total> for each group, RESOLUTION FULL, PARTIAL or NO, and SCORE: <passed>/<total>. It goes to the
# verifier's channel, descriptor 3 when SHELLSTAR_VERDICT_FD says so, else to standard output. cargo and the tests
# never have the channel: it is closed for them, and their report goes to a file that no longer has a name.
#
# A target test counts only if it passed; a keep test also if it was ignored, as SWE-bench grades skipped tests.
# libtest says "test <name> ... ok" for each test as it ends, and "test result: ... N passed" last. Exactly one such
# line is required for each #[test] function of a file: one without a line (tests that do not build, say) failed;
# one said twice, a passing test the file does not have, or two result lines mark the verdict as tampered with, and
# a line TAMPERED says why. The result line and cargo's exit status must agree with the tests' lines: a missing or
# different result line, failures with a status of 0, or a status other than 0 with every test passed, can't be
# graded, and every test of that file counts as failed.
#
# Code under test runs in the test binary, so it could write a line for each test and a result line in libtest's
# words, past its capture of the tests' output, and exit with 0 before a real test reports. So each file gets one
# #[test] function more for the run, named anew from /dev/urandom so that it sorts last, and written into the copy
# in tests/, never into the task's folder: the runner's own check test, which only passes. The tests run one at a
# time, in the order of their names, so it runs last. When cargo exits with 0, it must have reported once, as
# passed; else the verdict is tampered with. It is no test of the task's, and not counted.
#
# The verifier's sandbox writes only to the copy and to TMPDIR, and has no network: cargo runs offline, builds
# into a folder of its own in TMPDIR (never what the agent left in target/), and keeps its home there unless
# the one given is writable.
say() { if [ "${SHELLSTAR_VERDICT_FD:-}" = 3 ]; then printf '%s\n' "$1" >&3; else printf '%s\n' "$1"; fi; }
cargo=$(command -v cargo) || { echo "cargo is not installed" >&2; say "SCORE: 0/1"; exit 1; }
[ -f Cargo.toml ] || { echo "no Cargo.toml in $(pwd)" >&2; say "SCORE: 0/1"; exit 1; }
temporary=${TMPDIR:-/tmp}
temporary=${temporary%/}
if [ -n "${CARGO_HOME:-}" ] && mkdir -p "$CARGO_HOME" 2> /dev/null && : > "$CARGO_HOME/.shellstar-probe" 2> /dev/null; then
  rm -f "$CARGO_HOME/.shellstar-probe"
else
  CARGO_HOME=$temporary/shellstar-cargo/home
fi
CARGO_TARGET_DIR=$(mktemp -d "$temporary/shellstar-cargo-target.XXXXXX") || { say "SCORE: 0/1"; exit 1; }
CARGO_NET_OFFLINE=true CARGO_TERM_COLOR=never CARGO_INCREMENTAL=0
export CARGO_HOME CARGO_TARGET_DIR CARGO_NET_OFFLINE CARGO_TERM_COLOR CARGO_INCREMENTAL
unset RUSTFLAGS RUSTC_WRAPPER CARGO_BUILD_RUSTFLAGS

# The #[test] functions of a file, by name, one a line.
names() {
  awk '/^[[:space:]]*#\[test\]/ { pending = 1 }
       pending && match($0, /fn [A-Za-z_][A-Za-z0-9_]*/) { print substr($0, RSTART + 3, RLENGTH - 3); pending = 0 }' "$1"
}

# Each expected test's status from libtest's report, a line "S <status> <name>" each, "T <reason>" for what marks
# the verdict as tampered with, "U <reason>" for what makes the file's results ungradeable, "F <name>" for a
# failed test the file does not have, and last "C <times> <word>" for the runner's own check test. What a test
# prints is captured and shown after its line, under "failures:".
results() {  # NAMES STATUS CHECK < REPORT, the names apart by spaces
  awk -v names="$1" -v status="$2" -v check="$3" '
    BEGIN {
      count = split(names, list, " ")
      for (i = 1; i <= count; i++) if (list[i] != "") { want[list[i]] = 1; result[list[i]] = "missing" }
    }
    /^test [^ ]+ \.\.\. (ok|FAILED|ignored)/ {
      name = $2; word = $4; sub(/,$/, "", word)
      if (name == check) {
        checks++; checked = word
        if (word == "ok") ok++; else if (word == "FAILED") failed++; else ignored++
        next
      }
      if (!(name in want)) {
        if (word == "FAILED") { print "F " name; failed++ }
        else print "T the tests reported " name ", which the hidden tests do not have"
        next
      }
      if (name in seen) { print "T the tests reported " name " twice"; next }
      seen[name] = 1
      result[name] = word == "ok" ? "passed" : word == "ignored" ? "skipped" : "failed"
      if (word == "ok") ok++; else if (word == "FAILED") failed++; else ignored++
    }
    /^test result: / {
      results++
      said = $0
    }
    END {
      if (results > 1) print "T the report has " results " result lines"
      missing = 0
      for (name in result) if (result[name] == "missing") missing++
      if (results == 0 && ok + failed + ignored > 0) print "U the tests ended without a result line"
      if (results == 1) {
        line = said
        sub(/^test result: [A-Za-z]*\. /, "", line)
        split(line, part, "; ")
        if (part[1] + 0 != ok + 0 || part[2] + 0 != failed + 0 || part[3] + 0 != ignored + 0)
          print "U the result line, " said ", does not match the tests"
      }
      if (status == 0 && failed > 0) print "U cargo exited with status 0 though tests failed"
      if (status != 0 && failed == 0 && missing == 0 && ok + ignored > 0) print "U cargo exited with status " status " though every test passed"
      for (name in result) print "S " result[name] " " name
      print "C " checks + 0 " " (checked == "" ? "none" : checked)
    }'
}

lines="" tampered="" grouped=0 target_good=0 target_total=0 keep_good=0 keep_total=0
for group in target keep; do
  [ -d "hidden_tests/$group" ] || continue
  grouped=1
  good=0 total=0 files=0
  for file in hidden_tests/"$group"/*.rs; do
    [ -f "$file" ] || continue
    stem=$(basename "$file" .rs)
    name=hidden_${group}_$stem
    files=$((files + 1))
    expected=$(names "$file" | sort -u)
    count=$(printf '%s\n' "$expected" | grep -c . || true)
    total=$((total + count))
    mkdir -p tests
    cp "$file" "tests/$name.rs"
    # The runner's own check test, at the end of the copy.
    check=zzzz_shellstar_check_$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
    printf '\n#[test]\nfn %s() {}\n' "$check" >> "tests/$name.rs"
    # The report goes to a file that loses its name before cargo starts, so that nothing the tests run can find it.
    path=$(mktemp "$temporary/shellstar-cargo-report.XXXXXX") || { say "SCORE: 0/1"; exit 1; }
    exec 5> "$path" 6< "$path"
    rm -f "$path"
    "$cargo" test --offline --test "$name" -- --test-threads=1 >&5 2>&5 3>&- 5>&- 6<&-
    status=$?
    report=$(cat <&6)
    exec 5>&- 6<&-
    printf '%s\n' "$report" >&2
    found=$(printf '%s\n' "$report" | results "$(printf '%s\n' "$expected" | tr '\n' ' ')" "$status" "$check")
    tampered="$tampered
$(printf '%s\n' "$found" | sed -n 's/^T //p')"
    # The check test missing where cargo failed says nothing more: the tests that did not report failed.
    read -r times word <<CHECK
$(printf '%s\n' "$found" | sed -n 's/^C //p')
CHECK
    if [ "$times" = 1 ] && [ "$word" = ok ]; then
      :
    elif [ "$times" -gt 1 ] || [ "$status" -eq 0 ]; then
      said="did not report"
      [ "$times" -eq 0 ] || said="reported $word"
      [ "$times" -le 1 ] || said="reported $times times"
      tampered="$tampered
the runner's own check test in $stem.rs $said, though cargo exited with status $status: the report was not the runner's"
    else
      echo "NOTE the runner's own check test in $stem.rs did not pass: cargo exited with status $status" >&2
    fi
    statuses=$(printf '%s\n' "$found" | sed -n 's/^S //p' | sort -k 2)
    ungradeable=$(printf '%s\n' "$found" | sed -n 's/^U //p')
    if [ -n "$ungradeable" ]; then
      printf '%s\n' "$ungradeable" | sed "s|^|NOTE $stem.rs: |; s|\$|: each of its tests counts as failed|" >&2
      statuses=$(printf '%s\n' "$statuses" | sed 's/^[a-z]* /ungradeable /')
    fi
    missing=$(printf '%s\n' "$statuses" | grep -c '^missing ' || true)
    [ "$missing" -eq 0 ] || echo "NOTE $missing tests of $stem.rs never reported" >&2
    while read -r word test; do
      [ -n "$test" ] || continue
      lines="$lines
TEST $group $word $stem.rs > $test"
      if [ "$word" = passed ] || { [ "$group" = keep ] && [ "$word" = skipped ]; }; then good=$((good + 1)); fi
    done <<EOF
$statuses
EOF
  done
  if [ "$files" -eq 0 ] || [ "$total" -eq 0 ]; then
    echo "hidden_tests/$group has no #[test] functions" >&2
    total=1 good=0
  fi
  if [ "$group" = target ]; then target_good=$good target_total=$total; else keep_good=$good keep_total=$total; fi
done
rm -rf "$CARGO_TARGET_DIR"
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
