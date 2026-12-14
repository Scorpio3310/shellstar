#!/bin/sh
# Runs the hidden tests from the copy of the work tree and prints one SCORE line. The runner's own report
# goes to standard error, for the verifier's log.
node=$(command -v node) || { echo "node is not installed" >&2; echo "SCORE: 0/1"; exit 1; }
report=$("$node" --test --test-reporter=tap hidden_tests/*.hidden.test.js 2>&1)
printf '%s\n' "$report" >&2
total=$(printf '%s\n' "$report" | sed -n 's/^# tests \([0-9][0-9]*\)$/\1/p' | tail -n 1)
passed=$(printf '%s\n' "$report" | sed -n 's/^# pass \([0-9][0-9]*\)$/\1/p' | tail -n 1)
if [ -z "$total" ] || [ -z "$passed" ]; then echo "SCORE: 0/1"; exit 1; fi
echo "SCORE: $passed/$total"
[ "$total" -gt 0 ] && [ "$passed" -eq "$total" ]
