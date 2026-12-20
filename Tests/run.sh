#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./build-app.sh
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"
target="arm64-apple-macosx$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Info.plist)"
# build-app.sh has just built the terminal library. This only finds it and says how to link it.
source TerminalKit/build.sh
terminal_kit
swiftc -D TESTING -swift-version 6 -parse-as-library -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    "${TERMINAL_KIT[@]}" Sources/*.swift Tests/SwiftTests.swift Tests/SettingsTests.swift Tests/HeaderTests.swift Tests/Network*.swift Tests/UpdaterTests.swift Tests/Engine*.swift Tests/Bench*.swift Tests/Browser*.swift Tests/Hook*.swift Tests/CheckSetup*.swift Tests/Chat*.swift Tests/ContextTests.swift -o build/SwiftTests
# The demo program stands in for omlx-cli with a pretend chat. Both sets of checks start it, and
# Tests/demo.sh builds it with this same line.
swiftc -swift-version 6 -O -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" Tests/Demo.swift -o build/Demo
# The browser's checks run the helper on its own, outside the app, with this same line as Tests/browser.sh.
swiftc -swift-version 6 -O -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    Helper/*.swift Sources/BrowserProtocol.swift -o build/shellstar-browser
# The hooks' checks run their helper as a harness does, with this same line as Tests/hooks.sh.
swiftc -swift-version 6 -O -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    Hook/*.swift Sources/HookProtocol.swift -o build/shellstar-hook
./build/SwiftTests
/usr/bin/python3 -u Tests/terminal.py
# The benchmark's tasks, without the app: the untouched ones fail and the reference solutions pass.
./Tests/suite.sh
if [[ "${1:-}" = --render ]]; then
    ./Tests/render.sh
fi
