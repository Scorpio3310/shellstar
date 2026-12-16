#!/bin/sh
# Runs the hidden tests from the copy of the work tree and says the verdict: score.mjs says how. Node's own report,
# and what the tests print, go to standard error, for the verifier's log.
#
# This script holds the verifier's channel, descriptor 3 when SHELLSTAR_VERDICT_FD says so, and writes score.mjs's
# verdict to it. score.mjs, and the tests it starts, never have it: it is closed for them, and what score.mjs says
# reaches this script through a pipe of its own.
say() { if [ "${SHELLSTAR_VERDICT_FD:-}" = 3 ]; then printf '%s\n' "$1" >&3; else printf '%s\n' "$1"; fi; }
node=$(command -v node) || { echo "node is not installed" >&2; say "SCORE: 0/1"; exit 1; }
if [ "${SHELLSTAR_VERDICT_FD:-}" = 3 ]; then
  verdict=$("$node" hidden_tests/score.mjs 3>&-)
  status=$?
  [ -n "$verdict" ] || verdict="SCORE: 0/1"
  printf '%s\n' "$verdict" >&3
  exit "$status"
fi
exec "$node" hidden_tests/score.mjs
