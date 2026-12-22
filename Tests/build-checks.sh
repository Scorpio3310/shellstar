#!/bin/bash
# Builds what Tests/run.sh runs besides the app: the checks, build/SwiftTests, and the program that stands in for
# omlx-cli with a pretend chat, build/Demo. The two are built side by side.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"
# A gesture on a row of the sidebar's list takes the click from the list on macOS 26, and the row can't be chosen any more. No
# check in a window that is never shown can tell: the row's views are the same. `SidebarKeys.again` hears of such a click.
if grep -n 'Gesture' Sources/SidebarView.swift; then
    echo "Sources/SidebarView.swift: a row of the sidebar has a gesture, which takes the click from the list (SidebarKeys.again)" >&2
    exit 1
fi
target="arm64-apple-macosx$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Info.plist)"
# Tests/run.sh has built the terminal library before. This only finds it and says how to link it.
source TerminalKit/build.sh
terminal_kit
# Both sets of checks start the demo, and Tests/demo.sh builds it with this same line.
swiftc -swift-version 6 -O -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" Tests/Demo.swift -o build/Demo &
demo=$!
# A job for each file, on every core, as build-app.sh does it. swiftc starts the jobs in the order of the files, so the
# largest go first: the longest jobs, started last, would keep the link waiting.
files=()
while IFS= read -r file; do files+=("$file"); done < <(ls -S Sources/*.swift Tests/*Tests.swift)
status=0
swiftc -D TESTING -swift-version 6 -parse-as-library -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" -j "$(sysctl -n hw.ncpu)" \
    "${TERMINAL_KIT[@]}" "${files[@]}" -o build/SwiftTests || status=$?
wait "$demo" || status=$?
exit "$status"
