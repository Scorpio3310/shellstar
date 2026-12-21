#!/bin/bash
# Builds what Tests/run.sh runs besides the app: the checks, build/SwiftTests, and the program that stands in for
# omlx-cli with a pretend chat, build/Demo. The two are built side by side.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"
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
while IFS= read -r file; do files+=("$file"); done < <(ls -S Sources/*.swift Tests/SwiftTests.swift Tests/SettingsTests.swift \
    Tests/HeaderTests.swift Tests/Network*.swift Tests/UpdaterTests.swift Tests/Engine*.swift Tests/Bench*.swift Tests/Browser*.swift \
    Tests/Hook*.swift Tests/CheckSetup*.swift Tests/Chat*.swift Tests/ContextTests.swift Tests/HarnessTableTests.swift)
status=0
swiftc -D TESTING -swift-version 6 -parse-as-library -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" -j "$(sysctl -n hw.ncpu)" \
    "${TERMINAL_KIT[@]}" "${files[@]}" -o build/SwiftTests || status=$?
wait "$demo" || status=$?
exit "$status"
