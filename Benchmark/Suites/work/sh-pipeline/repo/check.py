"""Compares out/summary.txt, which report.sh writes, with expected/summary.txt, and says where they differ."""

import sys

try:
    with open("out/summary.txt", encoding="utf-8") as handle:
        got = handle.read().splitlines()
except OSError:
    sys.exit("out/summary.txt is missing: run `sh report.sh` first")
with open("expected/summary.txt", encoding="utf-8") as handle:
    expected = handle.read().splitlines()

if got == expected:
    print("OK: out/summary.txt is as expected")
    sys.exit(0)
print("out/summary.txt differs from expected/summary.txt:")
for number in range(max(len(got), len(expected))):
    mine = got[number] if number < len(got) else "(no line)"
    wanted = expected[number] if number < len(expected) else "(no line)"
    mark = "  " if mine == wanted else "! "
    print("%sline %d: %r   expected %r" % (mark, number + 1, mine, wanted))
sys.exit(1)
