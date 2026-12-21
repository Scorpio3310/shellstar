#!/bin/bash
# Type-checks the app's sources with all the checks, quicker than a build. Nothing is built or run.
set -euo pipefail
cd "$(dirname "$0")/.."
# The real path: a worktree may link the folder, and clang takes two spellings of one cache for two caches.
export CLANG_MODULE_CACHE_PATH="$(cd build/ModuleCache 2>/dev/null && pwd -P || echo "$PWD/build/ModuleCache")"
target="arm64-apple-macosx$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Info.plist)"
source TerminalKit/build.sh
terminal_kit
swiftc -typecheck -D TESTING -swift-version 6 -parse-as-library -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    "${TERMINAL_KIT[@]}" Sources/*.swift Tests/SwiftTests.swift Tests/SettingsTests.swift Tests/HeaderTests.swift Tests/Network*.swift Tests/UpdaterTests.swift Tests/Engine*.swift Tests/Bench*.swift Tests/Browser*.swift Tests/Hook*.swift Tests/CheckSetup*.swift Tests/Chat*.swift Tests/ContextTests.swift Tests/HarnessTableTests.swift
swiftc -typecheck -swift-version 6 -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" Hook/*.swift Sources/HookProtocol.swift
if [[ -d Helper ]]; then
    swiftc -typecheck -swift-version 6 -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" Helper/*.swift Sources/BrowserProtocol.swift
fi
echo "Types check."
