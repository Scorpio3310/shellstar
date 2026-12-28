#!/bin/bash
# The live check of the bar over a chat, on the screen: what macOS itself animates, no check in an unseen window can tell. One window
# of the app's own content opens and closes its pane, shows and hides its sidebar by the sidebar's own button, grows near the
# screen's edge, has the browser over the chat and goes in and out of full screen, all by itself, in about two minutes. After each
# step the bar has to be at rest and whole: nothing laid out again, nothing in the toolbar's menu, nothing over anything else.
#
#   Tests/live/bar.sh        in a worktree whose checks are built (Tests/build-checks.sh), and only in a virtual machine
#
# Nobody touches the mouse or the keyboard meanwhile. TRACE=1 writes every step of every movement too.
# The exit status: 0 every step went, 1 one didn't, 2 not run.
set -uo pipefail
cd "$(dirname "$0")/../.."
[ "$(sysctl -n kern.hv_vmm_present 2>/dev/null)" = 1 ] || { echo "The bar's live check brings a window to the screen: only in a virtual machine" >&2; exit 2; }
[ -x build/SwiftTests ] || { echo "Build the checks first: Tests/build-checks.sh" >&2; exit 2; }
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
SHELLSTAR_LIVE_BAR="$t" SHELLSTAR_OMLX_SETTINGS=$t/none.json SHELLSTAR_OMLX_CLI=$t/omlx CLAUDE_CONFIG_DIR=$t/claude SHELLSTAR_CLAUDE_MANAGED_SETTINGS=$t/managed.json \
  SHELLSTAR_BENCH_DIR=$t/bench SHELLSTAR_UNDO_DIR=$t/undo SHELLSTAR_CHATS_DIR=$t/chats HERMES_HOME=$t/hermes SHELLSTAR_CONFIG_DIR=$t/config \
  SHELLSTAR_UPDATE_FEED=http://127.0.0.1:1/releases SHELLSTAR_NEW_CHATS=terminal SHELLSTAR_OTHER_WRITERS=none ./build/SwiftTests
