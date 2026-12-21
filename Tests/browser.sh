#!/bin/bash
# Builds the checks and runs only the built-in browser's, without the app's other checks or a build of the app.
set -euo pipefail
cd "$(dirname "$0")/.."
# The real path: a worktree may link the folder, and clang takes two spellings of one cache for two caches.
export CLANG_MODULE_CACHE_PATH="$(cd build/ModuleCache 2>/dev/null && pwd -P || echo "$PWD/build/ModuleCache")"
target="arm64-apple-macosx$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Info.plist)"
source TerminalKit/build.sh
terminal_kit
mkdir -p build
if [[ -d Helper ]]; then
    swiftc -swift-version 6 -O -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
        Helper/*.swift Sources/BrowserProtocol.swift -o build/shellstar-browser
fi
swiftc -D TESTING -swift-version 6 -parse-as-library -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    "${TERMINAL_KIT[@]}" Sources/*.swift Tests/SwiftTests.swift Tests/SettingsTests.swift Tests/HeaderTests.swift Tests/Network*.swift Tests/UpdaterTests.swift Tests/Engine*.swift Tests/Bench*.swift Tests/Browser*.swift Tests/Hook*.swift Tests/CheckSetup*.swift Tests/Chat*.swift Tests/ContextTests.swift Tests/HarnessTableTests.swift -o build/BrowserTests
SHELLSTAR_TEST_ONLY=browser ./build/BrowserTests
