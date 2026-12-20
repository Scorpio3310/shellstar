#!/bin/sh
# Runs the hidden tests from the copy of the work tree and says the verdict: score.py says how.
python=$(command -v python3) || {
  echo "python3 is not installed" >&2
  if [ "${SHELLSTAR_VERDICT_FD:-}" = 3 ]; then echo "SCORE: 0/1" >&3; else echo "SCORE: 0/1"; fi
  exit 1
}
# -I: neither the work tree nor the environment decides what the parent imports.
PYTHONDONTWRITEBYTECODE=1 exec "$python" -I -B hidden_tests/score.py
