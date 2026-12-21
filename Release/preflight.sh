# What has to be right before a release is built and after it is made, for release.sh to source. Each function works on
# the repository in the current folder and says what is wrong through `die`, which the caller defines. None of them
# changes anything outside this Mac: `release_ready` asks GitHub what its main branch and its tags are.

# The notes of a version, for the release page, into a file. A prerelease without a section of its own has those of the
# version it leads to: 1.0.0-beta.1 the notes under "## 1.0.0". A release page without notes says nothing of what
# changed, and the update window shows what is on it.
#   release_notes VERSION FILE
release_notes() {
    local section=$1
    if [[ "$section" == *-* ]] && ! grep -qxF "## $section" CHANGELOG.md; then section=${section%%-*}; fi
    mkdir -p "$(dirname "$2")"
    awk -v heading="## $section" '$0 == heading { on = 1; next } /^## / { on = 0 } on' CHANGELOG.md > "$2"
    grep -q '[^[:space:]]' "$2" || die "CHANGELOG.md has no section \"## $section\" with notes for the release page"
}

# Whether the commit here can be released as VERSION. The release's tag is made on GitHub, so the commit has to be there,
# on main: gh would put the tag on whatever main's latest commit is.
#   release_ready VERSION
release_ready() {
    local version=$1 commit tagged last build before
    commit=$(git rev-parse HEAD)
    git fetch --quiet origin main || die "GitHub can't be asked what its main branch is: is this Mac online?"
    git merge-base --is-ancestor "$commit" FETCH_HEAD \
        || die "the commit here, ${commit:0:9}, is not on GitHub's main branch: merge it into main and push that first"
    tagged=$(git ls-remote --tags origin "refs/tags/v$version") || die "GitHub can't be asked for its tags"
    [[ -z "$tagged" ]] || die "v$version is released already: give Info.plist and Shellstar.command a new version"
    tagged=$(git rev-parse --quiet --verify "refs/tags/v$version^{commit}" || true)
    [[ -z "$tagged" || "$tagged" == "$commit" ]] || die "the tag v$version is on another commit here, ${tagged:0:9}"
    # macOS and people tell two builds of one version apart by the build number: it goes up with every release.
    last=$(git for-each-ref --merged "$commit" --sort=-creatordate --count=1 --format='%(refname:short)' 'refs/tags/v*')
    if [[ -n "$last" && "$last" != "v$version" ]]; then
        build=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Info.plist)
        before=$(git show "$last:Info.plist" | plutil -extract CFBundleVersion raw -o - - 2>/dev/null || true)
        if [[ "$build" =~ ^[0-9]+$ && "$before" =~ ^[0-9]+$ ]]; then
            (( build > before )) || die "Info.plist's CFBundleVersion is $build, and $last had $before already: make it $(( before + 1 ))"
        fi
    fi
    # Tests/run.sh writes down the commit whose checks all passed, with nothing uncommitted beside it.
    [[ "$(head -n 1 build/test-logs/passed-commit 2>/dev/null)" == "$commit" ]] \
        || die "the checks have not all passed on this commit, ${commit:0:9}: run ./Tests/run.sh first"
}

# The line that publishes the release. --target names the commit that was built: without it GitHub would make the tag on
# main's latest commit, whatever that is by then. Every release goes out marked Latest, a prerelease too: the updater
# goes by the tag.
#   release_command VERSION DMG COMMIT NOTES
release_command() {
    printf 'gh release create v%s "%s" --target %s --title "Shellstar %s" --latest --notes-file %s\n' "$1" "$2" "$3" "$1" "$4"
}
