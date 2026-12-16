#!/bin/bash
# Make the release: the app signed with a Developer ID and notarized by Apple, in a disk image
# that opens on any Mac with macOS 26 or later without a warning from Gatekeeper.
#
# It needs, once:
#   1. A "Developer ID Application" certificate in the Keychain
#      (Xcode › Settings › Accounts › Manage Certificates).
#   2. A password for notarytool in the Keychain, under a name of your choice:
#        xcrun notarytool store-credentials shellstar-notary --apple-id <Apple ID> --team-id <team ID>
#      It asks for an app-specific password, which account.apple.com makes.
#
# Usage: ./release.sh [--no-notarize]
#   --no-notarize        stop after signing. That disk image is for trying things out: on another
#                        Mac, Gatekeeper warns about an app Apple has not checked.
#   SHELLSTAR_SIGN_IDENTITY    which certificate, when the Keychain has several
#   SHELLSTAR_NOTARY_PROFILE   notarytool's Keychain profile (default: shellstar-notary)
#
# The disk image lands in build/release/. Nothing is uploaded anywhere except to Apple's notary
# service; the last lines say how to attach the image to a GitHub release.
#
# The version is Info.plist's: 1.0.1, or a prerelease such as 1.0.0-beta.1 (alpha, beta or rc, and a
# number from 1). A prerelease is published as an ordinary release, marked Latest, so that the repository's page
# shows it, as oMLX does with its release candidates. The updater tells a prerelease by its tag, not by GitHub's
# mark: a copy on Beta, or one that is a prerelease itself, is offered it; a final copy on Stable never is.
set -euo pipefail
cd "$(dirname "$0")"
die() { echo "release: $*" >&2; exit 1; }

notarize=1
case "${1:-}" in
    "") ;;
    --no-notarize) notarize=0 ;;
    *) die "usage: ./release.sh [--no-notarize]" ;;
esac
name="Shellstar"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
# A version the updater does not read would never be offered, and its builds would never see another.
grammar='^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-(alpha|beta|rc)\.[1-9][0-9]*)?$'
[[ "$version" =~ $grammar ]] || die "Info.plist's version $version is not X.Y.Z or X.Y.Z-(alpha|beta|rc).N"
prerelease=0
if [[ "$version" == *-* ]]; then prerelease=1; fi

# A release is what a commit says it is.
if [[ -n "$(git status --porcelain 2>/dev/null)" ]]; then die "there are uncommitted changes: commit them first"; fi

identities=$(security find-identity -v -p codesigning | grep '"Developer ID Application: ' || true)
if [[ -n "${SHELLSTAR_SIGN_IDENTITY:-}" ]]; then identities=$(grep -F -- "$SHELLSTAR_SIGN_IDENTITY" <<<"$identities" || true); fi
[[ -n "$identities" ]] || die "no Developer ID Application certificate in the Keychain${SHELLSTAR_SIGN_IDENTITY:+ matches \"$SHELLSTAR_SIGN_IDENTITY\"}"
[[ $(grep -c . <<<"$identities") -eq 1 ]] || die "several Developer ID Application certificates: name one in SHELLSTAR_SIGN_IDENTITY"
identity=$(awk '{print $2}' <<<"$identities")

profile=${SHELLSTAR_NOTARY_PROFILE:-shellstar-notary}
if (( notarize )); then
    xcrun notarytool history --keychain-profile "$profile" > /dev/null 2>&1 \
        || die "notarytool cannot sign in with the Keychain profile \"$profile\" (the top of release.sh says how to store one)"
fi

work=$(mktemp -d "$PWD/build/release.XXXXXX" 2>/dev/null || { mkdir -p build && mktemp -d "$PWD/build/release.XXXXXX"; })
volume=""
cleanup() {
    if [[ -n "$volume" ]]; then hdiutil detach "$volume" -force > /dev/null 2>&1 || true; fi
    rm -rf "$work"
}
trap cleanup EXIT

# Apple checks the file and answers with a ticket. Its log says what it did not like.
submit() {
    local result status id
    result=$(xcrun notarytool submit "$1" --keychain-profile "$profile" --wait --output-format json) \
        || die "notarytool failed: $result"
    status=$(plutil -extract status raw - <<<"$result" 2>/dev/null || true)
    if [[ "$status" != Accepted ]]; then
        id=$(plutil -extract id raw - <<<"$result" 2>/dev/null || true)
        if [[ -n "$id" ]]; then xcrun notarytool log "$id" --keychain-profile "$profile" >&2 || true; fi
        die "Apple did not accept $(basename "$1") (status: ${status:-unknown})"
    fi
}

echo "==> Building $name $version"
SHELLSTAR_SIGN_IDENTITY="$identity" SHELLSTAR_SIGN_TIMESTAMP=1 ./build-app.sh > "$work/build.log" 2>&1 \
    || { tail -30 "$work/build.log" >&2; die "the build failed"; }
built="build/Shellstar-$version.app"

# What notarization asks of a signature, checked here so that a refusal is not the first to say it.
# Apple asks the same of each helper inside the app as of the app: shellstar-browser and shellstar-hook.
codesign --verify --deep --strict "$built" || die "the app's signature is not valid"
for code in "$built" "$built/Contents/Helpers/shellstar-browser" "$built/Contents/Helpers/shellstar-hook"; do
    if [[ "$code" == "$built" ]]; then what="the app"; else what="the helper ${code##*/}"; fi
    [[ -e "$code" ]] || die "$what is not in the build"
    signature=$(codesign -dvv "$code" 2>&1)
    grep -q '^Authority=Developer ID Application: ' <<<"$signature" || die "$what is not signed with a Developer ID"
    grep -Eq '^CodeDirectory .*flags=0x[0-9a-f]+\([^)]*runtime' <<<"$signature" || die "$what does not use the hardened runtime"
    grep -q '^Timestamp=' <<<"$signature" || die "the signature of $what has no timestamp from Apple"
    if codesign -d --entitlements - "$code" 2>/dev/null | grep -q get-task-allow; then die "$what can be debugged (get-task-allow)"; fi
done

# In the disk image the app has its plain name, as it will in Applications.
stage="$work/stage"
mkdir -p "$stage"
ditto "$built" "$stage/$name.app"

if (( notarize )); then
    echo "==> Notarizing the app (a few minutes)"
    ditto -c -k --keepParent "$stage/$name.app" "$work/app.zip"
    submit "$work/app.zip"
    # With the ticket inside, the first launch does not have to ask Apple online.
    xcrun stapler staple -q "$stage/$name.app"
    xcrun stapler validate -q "$stage/$name.app" || die "the notarization ticket is not in the app"
    spctl --assess --type execute "$stage/$name.app" || die "Gatekeeper does not accept the app"
fi

echo "==> Making the disk image"
ln -s /Applications "$stage/Applications"
# The window that opens: large icons on a picture, the app on the left and Applications on the right.
# Finder keeps that in .DS_Store, which finds the picture by the disk's name and the picture's path.
# Release/DS_Store was made once, in Finder, on a disk with this name and these files.
# Release/background.swift draws the picture.
cp Release/DS_Store "$stage/.DS_Store"
mkdir "$stage/.background"
cp Release/background.tiff "$stage/.background/background.tiff"
cp "$built/Contents/Resources/AppIcon.icns" "$stage/.VolumeIcon.icns"
# A writable image first: the mark that says "this disk has an icon of its own" is set on the disk itself.
hdiutil create -quiet -volname "$name" -srcfolder "$stage" -fs HFS+ -format UDRW -ov "$work/rw.dmg"
volume="$work/volume"
mkdir "$volume"
# Mounted inside the work folder and hidden from Finder, so no window opens and no name can clash.
diskutil image attach --nobrowse --mountPoint "$volume" "$work/rw.dmg" > /dev/null
xattr -wx com.apple.FinderInfo 0000000000000000040000000000000000000000000000000000000000000000 "$volume"
rm -rf "$volume/.fseventsd" "$volume/.Trashes"
sync
hdiutil detach "$volume" -quiet || hdiutil detach "$volume" -force -quiet
volume=""

mkdir -p build/release
dmg="build/release/Shellstar-$version.dmg"
rm -f "$dmg"
hdiutil convert -quiet "$work/rw.dmg" -format ULFO -o "$dmg"
hdiutil verify -quiet "$dmg"
codesign --force --sign "$identity" --timestamp "$dmg"

if (( notarize )); then
    echo "==> Notarizing the disk image (a few minutes)"
    submit "$dmg"
    xcrun stapler staple -q "$dmg"
    xcrun stapler validate -q "$dmg" || die "the notarization ticket is not in the disk image"
    spctl --assess --type open --context context:primary-signature "$dmg" || die "Gatekeeper does not accept the disk image"
fi

# The notes of this version, for the release page. A prerelease without a section of its own has those of the
# version it leads to: 1.0.0-beta.1 the notes under "## 1.0.0".
section=$version
if (( prerelease )) && ! grep -qxF "## $version" CHANGELOG.md; then section=${version%%-*}; fi
awk -v heading="## $section" '$0 == heading { on = 1; next } /^## / { on = 0 } on' CHANGELOG.md > build/release/notes.md
# A release page without notes says nothing of what changed, and the update window shows what is on it.
grep -q '[^[:space:]]' build/release/notes.md || die "CHANGELOG.md has no section \"## $section\" with notes for the release page"

echo
echo "Disk image: $dmg ($(du -h "$dmg" | cut -f1 | tr -d ' '))"
echo "SHA-256:    $(shasum -a 256 "$dmg" | cut -d' ' -f1)"
if (( notarize )); then
    echo "Signed with a Developer ID and notarized. To publish it on GitHub:"
    # Every release goes out marked Latest, a prerelease too: the updater goes by the tag.
    echo "    gh release create v$version \"$dmg\" --title \"Shellstar $version\" --latest --notes-file build/release/notes.md"
else
    echo "Signed with a Developer ID, NOT notarized: on another Mac, Gatekeeper warns about it."
fi
