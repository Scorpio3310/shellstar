#!/bin/sh
# Runs the hidden Go tests from the copy of the work tree and prints one SCORE line. go's own report goes to
# standard error, for the verifier's log.
#
# The hidden tests are packages of their own inside the module: hidden_tests/target and hidden_tests/keep hold
# only *_test.go files, which import the module's packages, internal ones too, as any code of the module may.
# So a test the agent broke in some package of its own does not stop them from building. "target" is what the
# task asks for, which fails before the change; "keep" is what worked before and must still work. A line
# GROUP <name>: <passed>/<total> for each comes before the SCORE line, which is their sum. A group's total is the
# number of its top-level Test functions, so a package that does not build still counts every test, as failed.
#
# The verifier's sandbox writes only to the copy and to TMPDIR, and has no network, so go's caches go there
# unless the ones given are writable, and go never fetches a toolchain or a module.
go=$(command -v go) || { echo "go is not installed" >&2; echo "SCORE: 0/1"; exit 1; }
[ -f go.mod ] || { echo "no go.mod in $(pwd)" >&2; echo "SCORE: 0/1"; exit 1; }
temporary=${TMPDIR:-/tmp}
temporary=${temporary%/}

# A folder for a cache: the one given when it can be written, else one in the temporary folder.
writable() {  # GIVEN FALLBACK
  if [ -n "$1" ] && mkdir -p "$1" 2> /dev/null && : > "$1/.shellstar-probe" 2> /dev/null; then
    rm -f "$1/.shellstar-probe"
    printf '%s' "$1"
  else
    mkdir -p "$2"
    printf '%s' "$2"
  fi
}
GOCACHE=$(writable "${GOCACHE:-}" "$temporary/shellstar-go/cache")
GOPATH=$(writable "${GOPATH:-}" "$temporary/shellstar-go/path")
GOTOOLCHAIN=local GOPROXY=off GOFLAGS=-mod=mod GOTELEMETRY=off GOWORK=off
export GOCACHE GOPATH GOTOOLCHAIN GOPROXY GOFLAGS GOTELEMETRY GOWORK

# The top-level tests of a group, by name, one a line.
names() {
  for file in hidden_tests/"$1"/*_test.go; do
    [ -f "$file" ] && sed -n 's/^func \(Test[A-Za-z0-9_]*\)(.*\*testing\.T).*/\1/p' "$file"
  done | sort -u
}

all_passed=0 all_total=0 grouped=0
for group in target keep; do
  [ -d "hidden_tests/$group" ] || continue
  grouped=1
  expected=$(names "$group")
  total=$(printf '%s\n' "$expected" | grep -c . || true)
  passed=0
  if [ "$total" -gt 0 ]; then
    # -json frames the events apart from what the tests print (test2json), so output can't pass for a result.
    report=$("$go" test -count=1 -json "./hidden_tests/$group" 2>&1)
    # The log reads as go test -v would: what the events say, and anything go said apart from them.
    printf '%s\n' "$report" | sed -n -e 's/,"OutputType":"[a-z]*"}$/}/' -e 's/^{.*"Action":"[a-z-]*output",.*"Output":"\(.*\)"}$/\1/p' \
      | sed 's/\\n$//; s/\\t/	/g; s/\\"/"/g; s/\\u003c/</g; s/\\u003e/>/g; s/\\u0026/\&/g; s/\\\\/\\/g' >&2
    printf '%s\n' "$report" | grep -v '^{' >&2
    results=$(printf '%s\n' "$report" | grep -oE '"Action":"(pass|fail|skip)","Package":"[^"]*/hidden_tests/'"$group"'","Test":"[^"/]*"' \
      | sed 's/^"Action":"\([a-z]*\)".*"Test":"\([^"]*\)"$/\1 \2/')
    for name in $expected; do
      # A test passes when its last word is a pass: a test that also failed, or was skipped, did not.
      last=$(printf '%s\n' "$results" | grep " $name\$" | tail -n 1)
      [ "$last" = "pass $name" ] && passed=$((passed + 1))
    done
  else
    echo "hidden_tests/$group has no Test functions" >&2
    total=1
  fi
  echo "GROUP $group: $passed/$total"
  all_passed=$((all_passed + passed)) all_total=$((all_total + total))
done
if [ "$grouped" -eq 0 ]; then echo "no hidden_tests/target or hidden_tests/keep" >&2; echo "SCORE: 0/1"; exit 1; fi
echo "SCORE: $all_passed/$all_total"
[ "$all_total" -gt 0 ] && [ "$all_passed" -eq "$all_total" ]
