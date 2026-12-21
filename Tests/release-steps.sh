#!/bin/bash
# Checks what release.sh asks before it builds anything (Release/preflight.sh) and the line it ends with, in throwaway
# repositories with an origin of their own on this Mac. No release is made, and nothing is built, signed or sent.
# It also checks what the last line of Tests/parallel.py says of a run.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAILED: %s\n' "$1" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# The account's own git settings have no say here, such as commits that must be signed.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_TERMINAL_PROMPT=0
export GIT_AUTHOR_NAME=Check GIT_AUTHOR_EMAIL=check@example.invalid GIT_COMMITTER_NAME=Check GIT_COMMITTER_EMAIL=check@example.invalid

plist() {
    printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict><key>CFBundleShortVersionString</key><string>%s</string><key>CFBundleVersion</key><string>%s</string></dict></plist>\n' "$1" "$2"
}
git init --quiet --bare --initial-branch=main "$work/origin.git"
git init --quiet --initial-branch=main "$work/here"
cd "$work/here"
git remote add origin "$work/origin.git"
printf '/build/\n' > .gitignore
save() { git add -A; git commit --quiet --allow-empty -m "$1"; }
# The last release: beta 8, build 14, on main.
plist 1.0.0-beta.8 14 > Info.plist
printf '# Changelog\n\n## 1.0.0\n\nThe first.\n\n## 0.9.0\n\nOlder.\n' > CHANGELOG.md
save "Beta 8"
git tag v1.0.0-beta.8
git push --quiet origin main v1.0.0-beta.8
beta=$(git rev-parse HEAD)
checked() { mkdir -p build/test-logs; git rev-parse HEAD > build/test-logs/passed-commit; }
# What release_ready says of the commit here: nothing when it is ready.
ready() { ( die() { echo "$*"; exit 1; }; source "$root/Release/preflight.sh"; release_ready "$1" ) 2>&1; }
says() { # says VERSION WORDS WHAT
    local said
    if said=$(ready "$1"); then said=""; fi
    [[ "$said" == *"$2"* && -n "$said" ]] || fail "$3 (it said: ${said:-nothing, as if ready})"
    pass "$3"
}

plist 1.0.0 15 > Info.plist
save "1.0.0"
checked
says 1.0.0 "is not on GitHub's main branch" "A commit that is not on GitHub's main is not released"
git push --quiet origin HEAD:refs/heads/next
says 1.0.0 "is not on GitHub's main branch" "Nor one that is only on another branch there"
git push --quiet origin main
said=$(ready 1.0.0) || fail "A commit on main with a new build number and checks that passed is ready (it said: $said)"
[[ -z "$said" ]] || fail "It says nothing when all is well (it said: $said)"
pass "A commit on main, with a build number of its own and checks that passed, is ready"

rm build/test-logs/passed-commit
says 1.0.0 "run ./Tests/run.sh first" "A commit whose checks were not run is not released"
echo "$beta" > build/test-logs/passed-commit
says 1.0.0 "run ./Tests/run.sh first" "Nor one when the checks passed on another commit"
checked

plist 1.0.0 14 > Info.plist
save "The build number of beta 8"
git push --quiet origin main
checked
says 1.0.0 "v1.0.0-beta.8 had 14 already: make it 15" "A build number that an earlier release had is not used again"
plist 1.0.0 15 > Info.plist
save "15 again"
git push --quiet origin main
checked

# Main has gone on since: the commit here is still on it, and the tag must be on the commit that was built.
built=$(git rev-parse HEAD)
save "Later work"
git push --quiet origin main
git checkout --quiet --detach "$built"
said=$(ready 1.0.0) || fail "A commit that main has gone past can be released (it said: $said)"
line=$(source "$root/Release/preflight.sh"; release_command 1.0.0 build/release/Shellstar-1.0.0.dmg "$built" build/release/notes.md)
[[ "$line" == "gh release create v1.0.0 \"build/release/Shellstar-1.0.0.dmg\" --target $built --title \"Shellstar 1.0.0\" --latest --notes-file build/release/notes.md" ]] \
    || fail "The line that publishes a release names the commit that was built (it is: $line)"
pass "Main may have gone on: the line that publishes the release names the commit that was built, for GitHub to tag"

git tag v1.0.0 "$beta"
says 1.0.0 "is on another commit here" "A tag of the version on another commit here stops it"
git tag --force v1.0.0 "$built" > /dev/null
git push --quiet origin v1.0.0
says 1.0.0 "v1.0.0 is released already" "A version that is on GitHub already is not released again"
git remote set-url origin "$work/nowhere.git"
says 1.0.1 "GitHub can't be asked" "Without an answer from GitHub nothing is released"

notes() { ( die() { echo "$*"; exit 1; }; source "$root/Release/preflight.sh"; release_notes "$1" "$work/notes/notes.md" ) 2>&1; }
notes 1.0.0 > /dev/null && [[ "$(grep . "$work/notes/notes.md")" == "The first." ]] || fail "The notes are the version's section of the CHANGELOG"
notes 1.0.0-rc.1 > /dev/null && [[ "$(grep . "$work/notes/notes.md")" == "The first." ]] || fail "A prerelease has those of the version it leads to"
if said=$(notes 1.0.1); then fail "A version without notes is not released"; fi
[[ "$said" == 'CHANGELOG.md has no section "## 1.0.1"'* ]] || fail "It says which section is missing (it said: $said)"
pass "The release page's notes are the version's section of the CHANGELOG, and a version without one is not released"

# release.sh itself is not run: it signs and sends. It has to ask before it builds, and to end with that line.
cd "$root"
bash -n release.sh
order=$(sed -nE -e 's/^if \(\( notarize \)\); then release_ready "\$version"; fi$/ready/p' -e 's/^release_notes "\$version" "\$notes"$/notes/p' \
    -e 's/^SHELLSTAR_SIGN_IDENTITY=.*\.\/build-app\.sh.*$/build/p' \
    -e 's/^ *echo " *\$\(release_command "\$version" "\$dmg" "\$commit" "\$notes"\)"$/line/p' release.sh | paste -sd' ' -)
[[ "$order" == "ready notes build line" ]] || fail "release.sh asks before it builds and ends with the line that publishes (found: $order)"
[[ $(grep -c 'gh release create' release.sh) -eq 0 ]] || fail "release.sh has no other line that publishes"
pass "release.sh asks all this before it builds, and ends with that line"

/usr/bin/python3 - <<'PYTHON' || fail "The last line of a run says what was skipped"
import sys
sys.path.insert(0, "Tests")
sys.dont_write_bytecode = True
import parallel
whole = parallel.summary([], 10, "4m", 3, "9m", [], [])
assert whole == "All passed: 10 passed in 4m, 3 steps side by side that took 9m one after another", whole
skipped = parallel.summary([], 10, "4m", 3, "9m", ["work/a runs nothing here: go is not installed", "work/b: x needs node"], [("checks: updater", 7, 9)])
assert skipped.startswith("All passed: 10 passed, 2 SKIPPED in 4m") and "; skipped: work/a runs nothing here: go is not installed; work/b: x needs node" in skipped, skipped
assert skipped.endswith("; fewer checks than the last time: checks: updater 7, not 9"), skipped
assert parallel.summary(["app"], 1, "1s", 1, "1s", [], []).startswith("FAILED: 1 passed in 1s") and "failed: app" in parallel.summary(["app"], 1, "1s", 1, "1s", [], [])
PYTHON
pass "The last line of a run says what was skipped, by name and count, and which step passed fewer checks than before"
