#!/bin/bash
# Builds the app and the checks and runs every check.
#
#   ./Tests/run.sh [--render]           side by side, each group of checks in a process of its own: Tests/parallel.py
#   ./Tests/run.sh --serial [--render]  one step after another, every group in one process, as the run was before
#
# --render also draws the views off screen into build/Preview-*.png. The serial run is kept to tell a check that
# fails only side by side from one that fails anyway.
set -euo pipefail
cd "$(dirname "$0")/.."
render="" serial=""
for word in "$@"; do
    case $word in
        --render) render=--render ;;
        --serial) serial=1 ;;
        *) echo "usage: Tests/run.sh [--serial] [--render]" >&2; exit 2 ;;
    esac
done
if [[ -z "$serial" ]]; then
    exec /usr/bin/python3 -u Tests/parallel.py $render
fi
mkdir -p build
/usr/bin/python3 -B Tests/library.py list > build/library-before.txt
./build-app.sh
./Tests/build-checks.sh
# The browser's and the hooks' checks run their helpers on their own, outside the app: the copies that the app build
# has just compiled and signed, so that each is compiled once.
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
for helper in shellstar-browser shellstar-hook; do
    cp -p "build/Shellstar-$version.app/Contents/Helpers/$helper" "build/$helper"
done
./build/SwiftTests
./Tests/release-steps.sh
/usr/bin/python3 -u Tests/terminal.py
# The benchmark's tasks, without the app: the untouched ones fail and the reference solutions pass. One at a time.
SHELLSTAR_SUITE_JOBS=${SHELLSTAR_SUITE_JOBS:-1} ./Tests/suite.sh
if [[ -n "$render" ]]; then
    ./Tests/render.sh
fi
# Nothing of the checks stays in ~/Library that the next run would add to.
/usr/bin/python3 -B Tests/library.py check build/library-before.txt
