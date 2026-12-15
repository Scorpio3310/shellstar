#!/bin/sh
# Runs the hidden tests from the copy of the work tree and prints one SCORE line. The runner's own report
# goes to standard error, for the verifier's log.
#
# Tests in *.target.test.* and *.keep.test.* form two groups: "target", what the task asks for, which fails
# before the change, and "keep", what worked before and must still work. When there are groups, each runs on
# its own and a line GROUP <name>: <passed>/<total> for each comes before the SCORE line, which is their sum.
node=$(command -v node) || { echo "node is not installed" >&2; echo "SCORE: 0/1"; exit 1; }

# The hidden test files of a group, as the arguments.
files() {
  found=""
  for file in hidden_tests/*."$1".test.ts hidden_tests/*."$1".test.mts hidden_tests/*."$1".test.js hidden_tests/*."$1".test.mjs; do
    [ -f "$file" ] && found="$found $file"
  done
  printf '%s' "$found"
}

if [ -z "$(files target)$(files keep)" ]; then
  report=$("$node" --test --test-reporter=tap hidden_tests/*.hidden.test.js 2>&1)
  printf '%s\n' "$report" >&2
  total=$(printf '%s\n' "$report" | sed -n 's/^# tests \([0-9][0-9]*\)$/\1/p' | tail -n 1)
  passed=$(printf '%s\n' "$report" | sed -n 's/^# pass \([0-9][0-9]*\)$/\1/p' | tail -n 1)
  if [ -z "$total" ] || [ -z "$passed" ]; then echo "SCORE: 0/1"; exit 1; fi
  echo "SCORE: $passed/$total"
  [ "$total" -gt 0 ] && [ "$passed" -eq "$total" ]
  exit
fi

all_passed=0 all_total=0 broken=0
for group in target keep; do
  passed=0 total=0
  set -- $(files "$group")
  if [ $# -gt 0 ]; then
    report=$("$node" --test --test-reporter=tap "$@" 2>&1)
    printf '%s\n' "$report" >&2
    total=$(printf '%s\n' "$report" | sed -n 's/^# tests \([0-9][0-9]*\)$/\1/p' | tail -n 1)
    passed=$(printf '%s\n' "$report" | sed -n 's/^# pass \([0-9][0-9]*\)$/\1/p' | tail -n 1)
    if [ -z "$total" ] || [ -z "$passed" ]; then passed=0 total=1 broken=1; fi
  fi
  echo "GROUP $group: $passed/$total"
  all_passed=$((all_passed + passed)) all_total=$((all_total + total))
done
echo "SCORE: $all_passed/$all_total"
[ "$broken" -eq 0 ] && [ "$all_total" -gt 0 ] && [ "$all_passed" -eq "$all_total" ]
