#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./build-app.sh
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"
target="arm64-apple-macosx$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Info.plist)"
swiftc -D TESTING -swift-version 6 -parse-as-library -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    Sources/*.swift Tests/SwiftTests.swift -o build/SwiftTests
./build/SwiftTests
/usr/bin/python3 -u Tests/terminal.py
if [[ "${1:-}" = --render ]]; then
    ./Tests/render.sh
fi
