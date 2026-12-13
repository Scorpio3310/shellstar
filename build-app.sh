#!/bin/bash
# Build the app into build/, signed for local use. An installed copy is never touched.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
# Info.plist holds the version. The Terminal menu repeats it so that it also runs outside the app.
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
grep -q "^VERSION=\"$version\"$" Claude-oMLX.command || { echo "Claude-oMLX.command is not version $version" >&2; exit 1; }
# The icon is compiled from AppIcon.icon, the Icon Composer document. Only Xcode has the compiler.
actool=$(xcrun --find actool 2>/dev/null) || {
    echo "actool not found, so the app icon cannot be compiled." >&2
    echo "It is part of Xcode, not of the Command Line Tools. Install Xcode, then run:" >&2
    echo "    sudo xcode-select -s /Applications/Xcode.app" >&2
    exit 1
}
work=$(mktemp -d "$PWD/build/compile.XXXXXX")
trap 'rm -rf "$work"' EXIT
app="$work/Claude-oMLX-$version.app"
resources="$app/Contents/Resources"
mkdir -p "$resources" "$app/Contents/MacOS"
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"
export SWIFT_MODULECACHE_PATH="$CLANG_MODULE_CACHE_PATH"
/bin/bash -n Claude-oMLX.command
# The built-in terminal is SwiftTerm, built once into build/TerminalKit and linked statically.
source TerminalKit/build.sh
terminal_kit
# swiftc takes the oldest supported system from -target. Keep it equal to LSMinimumSystemVersion.
target="arm64-apple-macosx$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Info.plist)"
swiftc -swift-version 6 -parse-as-library -O -target "$target" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    "${TERMINAL_KIT[@]}" Sources/*.swift -o "$app/Contents/MacOS/Launcher"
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
cp Claude-oMLX.command "$resources/"
chmod +x "$resources/Claude-oMLX.command"
# The MIT licence asks that its notice travels with every copy. The app carries the text of the
# SwiftTerm that was built, and THIRD-PARTY-NOTICES.md has to say the same.
if grep -vxFf THIRD-PARTY-NOTICES.md "$TERMINAL_KIT_LICENSE" | grep -q .; then
    echo "THIRD-PARTY-NOTICES.md does not have the licence of the SwiftTerm that was built" >&2; exit 1
fi
mkdir -p "$resources/Licenses"
cp "$TERMINAL_KIT_LICENSE" "$resources/Licenses/SwiftTerm.txt"
# macOS ties privacy permissions to the signature, and an ad hoc one changes with every build.
# OCL_SIGN_IDENTITY names a signing identity to use instead.
# Every build runs under the hardened runtime, so that what is tested is what a release runs with.
# Under it macOS refuses a program in a chat the camera, the microphone and the like unless the app
# that started it holds the entitlement: Launcher.entitlements lists the ones Info.plist explains.
# OCL_SIGN_TIMESTAMP=1 adds Apple's timestamp, which notarization asks for and which needs the network.
stamp=(--timestamp=none)
if [[ "${OCL_SIGN_TIMESTAMP:-}" == 1 ]]; then stamp=(--timestamp); fi
plutil -lint Launcher.entitlements > /dev/null
codesign --force --sign "${OCL_SIGN_IDENTITY:--}" --options runtime "${stamp[@]}" --entitlements Launcher.entitlements "$app"
codesign --verify --strict "$app"
dest="$PWD/build/Claude-oMLX-$version.app"
if [[ -e "$dest" ]]; then mv "$dest" "$work/previous.app"; fi
mv "$app" "$dest" || { mv "$work/previous.app" "$dest"; exit 1; }
echo "Built $dest"
