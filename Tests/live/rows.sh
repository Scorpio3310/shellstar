#!/bin/bash
# Clicks on a chat's row in the sidebar, for real: in a virtual machine, where the checks may show their window.
# rows.sh [program]: the checks' program, build/SwiftTests where none is named. It runs as a job of the signed-in account,
# since a program that a tool starts has no window server. The exit status is 0 when no check failed.
set -uo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd) checks=${1:-$(cd "$(dirname "$0")/../.." && pwd)/build/SwiftTests} label=si.shellstar.check.rows log=$(mktemp -t rows)
[ "$(sysctl -n kern.hv_vmm_present 2>/dev/null)" = 1 ] || { echo "Only in a virtual machine: it shows a window and clicks in it" >&2; exit 2; }
launchctl submit -l "$label" -o "$log" -e "$log" -- /bin/sh -c "cd '$root' && SHELLSTAR_TEST_ON=1 SHELLSTAR_TEST_ONLY=sidebar '$checks' < /dev/null; echo \"rows ended \$?\"; sleep 600"
for _ in $(seq 120); do grep -q '^rows ended' "$log" && break; sleep 1; done
launchctl remove "$label"
grep -a "^FAIL\|chat that is not chosen\|chosen chat leads\|has the keys\|^rows ended" "$log"
grep -a -q '^rows ended 0' "$log" && ! grep -a -q '^FAIL' "$log"
