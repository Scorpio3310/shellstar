# Sourced by build-app.sh and Tests/build-checks.sh from the repository's folder. This is the one place that
# knows how SwiftTerm is built and linked.
#
# terminal_kit builds the package into build/TerminalKit, with every SwiftPM cache in there too, so
# that nothing is written outside the repository. Afterwards TERMINAL_KIT holds the swiftc flags that
# find and link the library, and TERMINAL_KIT_LICENSE the licence text of the copy that was built.
terminal_kit() {
    local kit="$PWD/TerminalKit" out="$PWD/build/TerminalKit"
    local products="$out/scratch/release" checkout="$out/scratch/checkouts/SwiftTerm" stamp
    # The library is built again when the package, its pins or the compiler change, and not otherwise.
    stamp=$( { cat "$kit/Package.swift" "$kit/Package.resolved" "$kit"/Sources/ShellstarTerminalKit/*.swift; swiftc --version 2>&1; } \
        | shasum -a 256 | cut -d ' ' -f 1)
    if [[ ! -f "$products/libShellstarTerminalKit.a" || ! -f "$checkout/LICENSE" || "$(cat "$out/built" 2>/dev/null)" != "$stamp" ]]; then
        mkdir -p "$out"
        rm -f "$out/built"
        # The versions come from Package.resolved as it is committed. A pin that no longer fits
        # Package.swift stops the build instead of moving on its own.
        if ! swift build -c release --package-path "$kit" --scratch-path "$out/scratch" --cache-path "$out/cache" \
                --config-path "$out/config" --security-path "$out/security" --only-use-versions-from-resolved-file \
                --product ShellstarTerminalKit > "$out/build.log" 2>&1; then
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
