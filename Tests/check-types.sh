#!/bin/bash
# Type-checks the app's sources with all the checks, quicker than a build. Nothing is built or run.
set -euo pipefail
cd "$(dirname "$0")/.."
# The real path: a worktree may link the folder, and clang takes two spellings of one cache for two caches.
export CLANG_MODULE_CACHE_PATH="$(cd build/ModuleCache 2>/dev/null && pwd -P || echo "$PWD/build/ModuleCache")"
target="arm64-apple-macosx$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Info.plist)"
source TerminalKit/build.sh
terminal_kit
# The three programs side by side, and the app's files on several cores: half of them, as others may be building too.
jobs=$(( ($(sysctl -n hw.ncpu) + 1) / 2 ))
swiftc -typecheck -D TESTING -swift-version 6 -parse-as-library -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" -j "$jobs" \
    "${TERMINAL_KIT[@]}" Sources/*.swift Tests/*Tests.swift &
checks=($!)
swiftc -typecheck -swift-version 6 -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" Hook/*.swift Sources/HookProtocol.swift &
checks+=($!)
if [[ -d Helper ]]; then
    swiftc -typecheck -swift-version 6 -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" Helper/*.swift Sources/BrowserProtocol.swift &
    checks+=($!)
fi
status=0
for check in "${checks[@]}"; do wait "$check" || status=1; done
[[ $status == 0 ]] || { echo "Types don't check."; exit 1; }
echo "Types check."
