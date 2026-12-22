# Sourced by build-app.sh and Tests/build-checks.sh from the repository's folder. This is the one place that
# knows how SwiftTerm is built and linked.
#
# terminal_kit builds the package into build/TerminalKit, with every SwiftPM cache in there too, so
# that nothing is written outside the repository. Afterwards TERMINAL_KIT holds the swiftc flags that
# find and link the library, and TERMINAL_KIT_LICENSE the licence text of the copy that was built.

# git apply with TerminalKit/resize.patch in the checkout $1, as the words after it say. It takes no line that is not
# exactly where the patch has it, and changes nothing then. A checkout without its .git must not be taken for a part of
# this repository, whose git would pass over its files without a word: it looks no higher than the checkout.
terminal_kit_patch() (
    export GIT_CEILING_DIRECTORIES="${1%/*}"
    patch="$PWD/TerminalKit/resize.patch"
    cd "$1" && shift && git apply "$@" "$patch"
)

terminal_kit() {
    local kit="$PWD/TerminalKit" out="$PWD/build/TerminalKit"
    local products="$out/scratch/release" checkout="$out/scratch/checkouts/SwiftTerm" stamp
    # The library is built again when the package, its pins, the patch or the compiler change, and not otherwise.
    stamp=$( { cat "$kit/Package.swift" "$kit/Package.resolved" "$kit/resize.patch" "$kit"/Sources/ShellstarTerminalKit/*.swift; swiftc --version 2>&1; } \
        | shasum -a 256 | cut -d ' ' -f 1)
    if [[ ! -f "$products/libShellstarTerminalKit.a" || ! -f "$checkout/LICENSE" || "$(cat "$out/built" 2>/dev/null)" != "$stamp" ]]; then
        mkdir -p "$out"
        rm -f "$out/built"
        # The versions come from Package.resolved as it is committed. A pin that no longer fits
        # Package.swift stops the build instead of moving on its own.
        local places=(--package-path "$kit" --scratch-path "$out/scratch" --cache-path "$out/cache"
                      --config-path "$out/config" --security-path "$out/security" --only-use-versions-from-resolved-file)
        # SwiftTerm as it was published, without the patch of a build before: SwiftPM checks it out again from its own copy.
        rm -rf "$checkout"
        swift package "${places[@]}" resolve > "$out/build.log" 2>&1 || true
        if [[ -f "$checkout/LICENSE" ]] && ! terminal_kit_patch "$checkout" >> "$out/build.log" 2>&1; then
            cat "$out/build.log" >&2
            echo "TerminalKit/resize.patch does not fit the pinned SwiftTerm. After a new pin, take out of it what the release has by now." >&2
            return 1
        fi
        # The patch is looked for again after the build, should SwiftPM have checked the sources out once more.
        if [[ ! -f "$checkout/LICENSE" ]] || ! swift build -c release "${places[@]}" --product ShellstarTerminalKit >> "$out/build.log" 2>&1 \
                || ! terminal_kit_patch "$checkout" --reverse --check >> "$out/build.log" 2>&1; then
            if [[ ! -f "$checkout/LICENSE" ]] && ! grep -Eq "Package\.resolved|check out revision" "$out/build.log"; then
                echo "SwiftTerm is not in build/TerminalKit yet and could not be downloaded from GitHub: connect to the network and build again (SwiftPM's own words are in build/TerminalKit/build.log)." >&2
            else
                cat "$out/build.log" >&2
                echo "TerminalKit did not build. The pins in TerminalKit/Package.resolved are used as they are, so check that they still fit Package.swift." >&2
            fi
            return 1
        fi
        echo "$stamp" > "$out/built"
    fi
    TERMINAL_KIT=(-I "$products" -L "$products" -lShellstarTerminalKit)
    TERMINAL_KIT_LICENSE="$checkout/LICENSE"
}
