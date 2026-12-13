#!/bin/bash
# Open the built app with example data, for screenshots. Nothing of yours is read or changed.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"
swiftc -swift-version 6 -O -module-cache-path "$CLANG_MODULE_CACHE_PATH" Tests/Demo.swift -o build/Demo
exec ./build/Demo "build/Claude-oMLX-$version.app"
