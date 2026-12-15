#!/bin/sh
# Runs the hidden Rust tests from the copy of the work tree and prints one SCORE line. cargo's own report goes
# to standard error, for the verifier's log.
#
# The hidden tests are integration tests: hidden_tests/target/*.rs and hidden_tests/keep/*.rs are copied into
# the crate's tests/ folder as hidden_<group>_<name>.rs and run as their own test targets, so they see the
# library's public API only, and a unit test the agent broke does not stop them from building. "target" is what
# the task asks for, which fails before the change; "keep" is what worked before and must still work. A line
# GROUP <name>: <passed>/<total> for each comes before the SCORE line, which is their sum. A group's total is the
# number of its #[test] functions, so tests that do not build still count, as failed.
#
# The verifier's sandbox writes only to the copy and to TMPDIR, and has no network: cargo runs offline, builds
# into a folder of its own in TMPDIR (never what the agent left in target/), and keeps its home there unless
# the one given is writable.
cargo=$(command -v cargo) || { echo "cargo is not installed" >&2; echo "SCORE: 0/1"; exit 1; }
[ -f Cargo.toml ] || { echo "no Cargo.toml in $(pwd)" >&2; echo "SCORE: 0/1"; exit 1; }
temporary=${TMPDIR:-/tmp}
temporary=${temporary%/}
if [ -n "${CARGO_HOME:-}" ] && mkdir -p "$CARGO_HOME" 2> /dev/null && : > "$CARGO_HOME/.shellstar-probe" 2> /dev/null; then
  rm -f "$CARGO_HOME/.shellstar-probe"
else
  CARGO_HOME=$temporary/shellstar-cargo/home
fi
CARGO_TARGET_DIR=$(mktemp -d "$temporary/shellstar-cargo-target.XXXXXX") || { echo "SCORE: 0/1"; exit 1; }
CARGO_NET_OFFLINE=true CARGO_TERM_COLOR=never CARGO_INCREMENTAL=0
export CARGO_HOME CARGO_TARGET_DIR CARGO_NET_OFFLINE CARGO_TERM_COLOR CARGO_INCREMENTAL
unset RUSTFLAGS RUSTC_WRAPPER CARGO_BUILD_RUSTFLAGS

all_passed=0 all_total=0 grouped=0
for group in target keep; do
  [ -d "hidden_tests/$group" ] || continue
  grouped=1
  total=0 passed=0 files=0
  for file in hidden_tests/"$group"/*.rs; do
    [ -f "$file" ] || continue
    name=hidden_${group}_$(basename "$file" .rs)
    files=$((files + 1))
    count=$(grep -c '^[[:space:]]*#\[test\]' "$file")
    total=$((total + count))
    mkdir -p tests
    cp "$file" "tests/$name.rs"
    # libtest says "test <name> ... ok" for each test as it ends, and "test result: ... N passed" last. What a
    # test prints is captured and shown after both, under "failures:", so it can't pass for a result: a test
    # counts by its first word, and the passes by no more than the result line says.
    report=$("$cargo" test --offline --test "$name" 2>&1)
    printf '%s\n' "$report" >&2
    ok=$(printf '%s\n' "$report" | sed -n 's/^test \([^ ]*\) \.\.\. \([A-Za-z]*\)$/\1 \2/p' | awk '!seen[$1]++ && $2 == "ok"' | grep -c . || true)
    said=$(printf '%s\n' "$report" | sed -n 's/^test result: [A-Za-z]*\. \([0-9][0-9]*\) passed;.*/\1/p' | tail -n 1)
    [ -n "$said" ] || said=0
    [ "$ok" -le "$said" ] || ok=$said
    [ "$ok" -le "$count" ] || ok=$count
    passed=$((passed + ok))
  done
  if [ "$files" -eq 0 ] || [ "$total" -eq 0 ]; then
    echo "hidden_tests/$group has no #[test] functions" >&2
    total=1 passed=0
  fi
  echo "GROUP $group: $passed/$total"
  all_passed=$((all_passed + passed)) all_total=$((all_total + total))
done
rm -rf "$CARGO_TARGET_DIR"
if [ "$grouped" -eq 0 ]; then echo "no hidden_tests/target or hidden_tests/keep" >&2; echo "SCORE: 0/1"; exit 1; fi
echo "SCORE: $all_passed/$all_total"
[ "$all_total" -gt 0 ] && [ "$all_passed" -eq "$all_total" ]
