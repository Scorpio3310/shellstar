#!/bin/sh
# Runs the hidden tests from the copy of the work tree and prints one SCORE line.
python=$(command -v python3) || { echo "python3 is not installed" >&2; echo "SCORE: 0/1"; exit 1; }
PYTHONDONTWRITEBYTECODE=1 exec "$python" -B hidden_tests/score.py
