#!/bin/sh
# Starts the real harnesses in the demo's chats, on a Mac that has no oMLX (a test VM, say):
#
#   SHELLSTAR_DEMO_REAL=1 SHELLSTAR_DEMO_CHAT="$PWD/Tests/harness.sh" ./Tests/demo.sh
#
# The demo runs this in the pretend chat's place, with the arguments omlx-cli gets:
#   launch <harness> --model <id> [-- <the harness's own arguments>]
# and this starts the harness with the arguments oMLX gives it. What oMLX writes into the
# harness's own settings is missing, so none of them reaches a model: it shows that the harness
# starts in the app's terminal, how it draws there, and that it takes Continue and Resume as the
# launcher passes them. With SHELLSTAR_DEMO_REAL the demo lists a harness as installed when the PATH
# has it, as oMLX does.
tool=${2:-}; model=${4:-}
[ "${1:-}" = launch ] && [ "${3:-}" = --model ] && [ -n "$model" ] || { echo "usage: harness.sh launch <harness> --model <id> [-- <its own arguments>]" >&2; exit 2; }
shift 4
[ "${1:-}" = "--" ] && shift
case "$tool" in
  claude) exec claude "$@" ;;
  codex) exec codex -m "$model" "$@" ;;
  opencode) exec opencode "$@" ;;
  openclaw) exec openclaw tui "$@" ;;
  hermes) exec hermes chat --tui -m "$model" "$@" ;;
  pi) exec pi --model "omlx/$model" "$@" ;;
  vibe) exec vibe "$@" ;;
  copilot) exec copilot --model "omlx/$model" "$@" ;;
esac
echo "harness.sh: no harness called $tool" >&2
exit 1
