#!/bin/bash
# Build the app into build/, signed for local use. An installed copy is never touched.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
# Info.plist holds the version. The Terminal menu repeats it so that it also runs outside the app.
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
grep -q "^VERSION=\"$version\"$" Claude-oMLX.command || { echo "Claude-oMLX.command is not version $version" >&2; exit 1; }
work=$(mktemp -d "$PWD/build/compile.XXXXXX")
trap 'rm -rf "$work"' EXIT
app="$work/Claude-oMLX-$version.app"
resources="$app/Contents/Resources"
mkdir -p "$resources" "$app/Contents/MacOS"
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"
export SWIFT_MODULECACHE_PATH="$CLANG_MODULE_CACHE_PATH"
/bin/bash -n Claude-oMLX.command
# swiftc takes the oldest supported system from -target. Keep it equal to LSMinimumSystemVersion.
target="arm64-apple-macosx$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Info.plist)"
swiftc -swift-version 6 -parse-as-library -O -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    Sources/*.swift -o "$app/Contents/MacOS/Launcher"
cp Info.plist "$app/Contents/"
plutil -lint "$app/Contents/Info.plist"
# The compiled form of AppIcon.icon. Rebuild both files with actool after changing the artwork.
cp Assets/AppIcon.icns Assets/Assets.car "$resources/"
cp Claude-oMLX.command "$resources/"
chmod +x "$resources/Claude-oMLX.command"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
dest="$PWD/build/Claude-oMLX-$version.app"
if [[ -e "$dest" ]]; then mv "$dest" "$work/previous.app"; fi
mv "$app" "$dest" || { mv "$work/previous.app" "$dest"; exit 1; }
echo "Built $dest"
