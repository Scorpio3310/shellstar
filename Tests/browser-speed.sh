#!/bin/bash
# Times what an agent's browser calls take, part by part, from the harness's line to the answer. It checks nothing and
# shows nothing on the screen. Under a minute once the checks are built (Tests/build-checks.sh).
#
#     Tests/browser-speed.sh                      start steps command places wait
#     Tests/browser-speed.sh scenes               one or more of those, or of: scenes typing person two
#     SHELLSTAR_SPEED_ROUNDS=20 Tests/browser-speed.sh steps
#     SHELLSTAR_SPEED_FILE=/tmp/before.json ...   the figures as JSON too, to compare two builds
#
# A busy Mac makes every figure larger: compare two builds in turns, several times, not one after the other.
set -euo pipefail
cd "$(dirname "$0")/.."
target="arm64-apple-macosx$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Info.plist)"
export CLANG_MODULE_CACHE_PATH="$(cd build/ModuleCache 2>/dev/null && pwd -P || echo "$PWD/build/ModuleCache")"
[[ -x build/SwiftTests ]] || bash Tests/build-checks.sh
if [[ ! -x build/shellstar-browser || -n "$(find Helper Sources/BrowserProtocol.swift -newer build/shellstar-browser)" ]]; then
    swiftc -swift-version 6 -O -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
        Helper/*.swift Sources/BrowserProtocol.swift -o build/shellstar-browser
fi
parts="$*"
SHELLSTAR_SPEED_PARTS="${parts:+${parts// /,}}" SHELLSTAR_TEST_ONLY=browserspeed ./build/SwiftTests < /dev/null
