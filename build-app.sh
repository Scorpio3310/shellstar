#!/bin/bash
# Build the app into build/, signed for local use. An installed copy is never touched.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
# Info.plist holds the version: 1.0.1, or a prerelease such as 1.0.0-beta.1. The Terminal menu repeats it so that
# it also runs outside the app. The line is matched as it is written, as the dots in a version mean nothing else.
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
grep -qxF "VERSION=\"$version\"" Shellstar.command || { echo "Shellstar.command is not version $version" >&2; exit 1; }
# The icon is compiled from AppIcon.icon, the Icon Composer document. Only Xcode has the compiler.
actool=$(xcrun --find actool 2>/dev/null) || {
    echo "actool not found, so the app icon cannot be compiled." >&2
    echo "It is part of Xcode, not of the Command Line Tools. Install Xcode, then run:" >&2
    echo "    sudo xcode-select -s /Applications/Xcode.app" >&2
    exit 1
}
work=$(mktemp -d "$PWD/build/compile.XXXXXX")
trap 'rm -rf "$work"' EXIT
app="$work/Shellstar-$version.app"
resources="$app/Contents/Resources"
mkdir -p "$resources" "$app/Contents/MacOS"
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"
export SWIFT_MODULECACHE_PATH="$CLANG_MODULE_CACHE_PATH"
/bin/bash -n Shellstar.command
# The built-in terminal is SwiftTerm, built once into build/TerminalKit and linked statically.
source TerminalKit/build.sh
terminal_kit
# swiftc takes the oldest supported system from -target. Keep it equal to LSMinimumSystemVersion.
target="arm64-apple-macosx$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Info.plist)"
# swiftc compiles each file in a job of its own, and runs one job at a time unless -j says more: every core here.
# The jobs are the same either way, so the app is too. (-enable-batch-mode is left out: with it, this swiftc links
# before every batch has ended.)
swiftc -swift-version 6 -parse-as-library -O -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    -j "$(sysctl -n hw.ncpu)" "${TERMINAL_KIT[@]}" Sources/*.swift -o "$app/Contents/MacOS/Launcher"
# shellstar-browser is what a chat's harness runs to reach the browser beside the chat: an MCP server or a command.
# It is the app's wire format and Foundation, nothing else, and it reads its version from the app's Info.plist.
helper="$app/Contents/Helpers/shellstar-browser"
mkdir -p "$app/Contents/Helpers"
swiftc -swift-version 6 -O -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    Helper/*.swift Sources/BrowserProtocol.swift -o "$helper"
# shellstar-hook is what a chat's harness runs from the hooks the app gives it: it reports what the chat does.
hook="$app/Contents/Helpers/shellstar-hook"
swiftc -swift-version 6 -O -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    Hook/*.swift Sources/HookProtocol.swift -o "$hook"
cp Info.plist "$app/Contents/"
plutil -lint "$app/Contents/Info.plist"
# Every path is absolute. actool hands the work to a daemon that outlives it, and that daemon reads
# a relative path from the folder it was first started in: another project's AppIcon.icon, if one is there.
minimum=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Info.plist)
"$actool" "$PWD/AppIcon.icon" --compile "$resources" --app-icon AppIcon --platform macosx --target-device mac \
    --minimum-deployment-target "$minimum" --errors --warnings \
    --output-partial-info-plist "$work/icon.plist" > "$work/actool.log" || { cat "$work/actool.log" >&2; exit 1; }
# actool succeeds without writing an icon when the name is not the document's. It also reports the
# Info.plist keys the icon needs. Info.plist has them by hand, so they are compared, not merged.
[[ -s "$resources/Assets.car" && -s "$resources/AppIcon.icns" ]] || { echo "actool wrote no icon" >&2; cat "$work/actool.log" >&2; exit 1; }
for key in CFBundleIconFile CFBundleIconName; do
    [[ "$(/usr/libexec/PlistBuddy -c "Print :$key" "$work/icon.plist")" == "$(/usr/libexec/PlistBuddy -c "Print :$key" Info.plist)" ]] \
        || { echo "Info.plist: $key is not what the compiled icon needs" >&2; exit 1; }
done
cp Shellstar.command "$resources/"
chmod +x "$resources/Shellstar.command"
# The skill teaches harnesses without MCP the helper's commands. Finder's files are not part of it.
if [[ -d BrowserSkill ]]; then
    cp -R BrowserSkill "$resources/BrowserSkill"
    find "$resources/BrowserSkill" -name .DS_Store -delete
fi
# The Harness Benchmark's task suites: each task's starting repository, its hidden tests and its reference solution.
# Without extended attributes or Finder's files, and without what Python left from a run of the tests.
cp -RX Benchmark/Suites "$resources/BenchmarkSuites"
find "$resources/BenchmarkSuites" \( -name .DS_Store -o -name __pycache__ -o -name '*.pyc' \) -prune -exec rm -rf {} +
# BROWSER in a chat: programs run the script to open a page, so it keeps its executable bit. Without extended
# attributes, as a signature allows none of Finder's.
cp -RX BrowserOpen "$resources/BrowserOpen"
find "$resources/BrowserOpen" -name .DS_Store -delete
chmod 755 "$resources/BrowserOpen/shellstar-open.js"
# The MIT licence asks that its notice travels with every copy. The app carries the text of the
# SwiftTerm that was built, and THIRD-PARTY-NOTICES.md has to say the same.
if grep -vxFf THIRD-PARTY-NOTICES.md "$TERMINAL_KIT_LICENSE" | grep -q .; then
    echo "THIRD-PARTY-NOTICES.md does not have the licence of the SwiftTerm that was built" >&2; exit 1
fi
mkdir -p "$resources/Licenses"
cp "$TERMINAL_KIT_LICENSE" "$resources/Licenses/SwiftTerm.txt"
# macOS ties privacy permissions to the signature, and an ad hoc one changes with every build.
# SHELLSTAR_SIGN_IDENTITY names a signing identity to use instead.
# Every build runs under the hardened runtime, so that what is tested is what a release runs with.
# Under it macOS refuses a program in a chat the camera, the microphone and the like unless the app
# that started it holds the entitlement: Launcher.entitlements lists the ones Info.plist explains.
# SHELLSTAR_SIGN_TIMESTAMP=1 adds Apple's timestamp, which notarization asks for and which needs the network.
stamp=(--timestamp=none)
if [[ "${SHELLSTAR_SIGN_TIMESTAMP:-}" == 1 ]]; then stamp=(--timestamp); fi
plutil -lint Launcher.entitlements > /dev/null
# Nested code is signed first: the app's signature records the helper's. The helper needs none of the app's
# entitlements, and a name of its own keeps the two apart.
identifier=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' Info.plist)
codesign --force --sign "${SHELLSTAR_SIGN_IDENTITY:--}" --options runtime "${stamp[@]}" --identifier "$identifier.shellstar-browser" "$helper"
codesign --force --sign "${SHELLSTAR_SIGN_IDENTITY:--}" --options runtime "${stamp[@]}" --identifier "$identifier.shellstar-hook" "$hook"
codesign --force --sign "${SHELLSTAR_SIGN_IDENTITY:--}" --options runtime "${stamp[@]}" --entitlements Launcher.entitlements "$app"
codesign --verify --strict "$helper"
codesign --verify --strict "$hook"
codesign --verify --deep --strict "$app"
# Signed as it ships, the helper must still start and find the app around it.
[[ "$("$helper" --version)" == "shellstar-browser $version (protocol "* ]] \
    || { echo "The helper in the app does not start or does not say version $version" >&2; exit 1; }
[[ "$("$hook" --version)" == "shellstar-hook "* ]] || { echo "The hook helper in the app does not start" >&2; exit 1; }
dest="$PWD/build/Shellstar-$version.app"
if [[ -e "$dest" ]]; then mv "$dest" "$work/previous.app"; fi
mv "$app" "$dest" || { mv "$work/previous.app" "$dest"; exit 1; }
echo "Built $dest"
