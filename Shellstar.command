#!/bin/bash
#
#  Shellstar — project launcher
#
#  Double-click to pick a project folder and start a coding harness in it
#  on oMLX's local models: Claude Code, Codex, OpenCode… Remembers recent and
#  pinned folders, and drops you into a shell there whenever you want one.
#
#  Usage
#    Shellstar.command              open the launcher
#    Shellstar.command <folder>     launch straight into <folder>
#    Shellstar.command --last       reopen the most recent folder
#    Shellstar.command --help       show this help
#
#  Settings: ~/.config/shellstar/config   (press ? in the launcher)
#  Uses macOS bash 3.2 and the shared Launcher executable from build-app.sh.

shopt -s extglob

VERSION="1.0.10"
APP_TITLE="Shellstar"

# ── paths ───────────────────────────────────────────────────────────────────
case ${SHELLSTAR_CONFIG_DIR:-/} in /*) ;; *) SHELLSTAR_CONFIG_DIR=$PWD/$SHELLSTAR_CONFIG_DIR ;; esac
CONFIG_DIR="${SHELLSTAR_CONFIG_DIR:-$HOME/.config/shellstar}"
CONFIG_FILE="$CONFIG_DIR/config"
RECENTS_FILE="$CONFIG_DIR/recent-folders"
PINS_FILE="$CONFIG_DIR/pinned-folders"
MODELS_FILE="$CONFIG_DIR/project-models.json"
STATE_LOCK="$CONFIG_DIR/state.lock"
START_DIR=$PWD   # a relative folder argument means "from where I ran this", not from home
SELF=$0
# Started through a symlink (say ~/bin/shellstar): the helper sits next to the real file. macOS's own programs by their
# whole paths: this may run in a project, and a PATH with "." in it would find the project's.
if [ -L "$SELF" ]; then SELF=$(/bin/realpath "$SELF" 2>/dev/null) || SELF=$0; fi
HERE="$(cd "$(/usr/bin/dirname "$SELF")" && pwd)"
APP_DIR="$(cd "$HERE/../.." && pwd)"
if [ ! -x "$APP_DIR/Contents/MacOS/Launcher" ]; then APP_DIR="$HERE/build/Shellstar-$VERSION.app"; fi
HELPER="$APP_DIR/Contents/MacOS/Launcher"
# Only a harness enters a project (start_session). What this script runs itself starts where nobody else keeps files,
# wherever it was called from: python -m, for one, which omlx-cli ends in, runs what lies in the folder it starts in.
cd /
LEGACY_MODEL=""
SAVED_PATHS=(); SAVED_IDS=()
# The harness is what oMLX starts in a folder: claude, codex, opencode… TOOL is the one the model
# list was last read for and the next chat starts with. A folder uses the one saved for it
# (USES_*), else DEFAULT_TOOL from the config. NATIVE_TOOL is the app's word, which overrides both. NATIVE_ENGINE is
# its word for the chat's engine, which may be another one than the folder's.
DEFAULT_TOOL="claude"; NATIVE_TOOL=""; NATIVE_ENGINE=""; WANT="claude"; USES_SIG=""
USES_PATHS=(); USES_IDS=()
# The engine that serves the models: of new projects, of the models last read, and of a folder that has its
# own (ON_*). RUNNER is the command with omlx-cli's interface for ENGINE: omlx-cli itself for oMLX, and
# the app's helper for every other engine, which sets the harness up for it and then becomes the harness.
# LAUNCHER is what starts one harness: RUNNER, but on oMLX the helper for a harness that oMLX has no
# integration for (OWN_IDS), which starts it with the app's own recipe and oMLX's address and key.
DEFAULT_ENGINE="omlx"; ENGINE="omlx"; ENGINE_NAME="oMLX"; WANT_ENGINE="omlx"
ON_PATHS=(); ON_IDS=(); RUNNER=(); LAUNCHER=(); OWN_IDS=()
# The extra words a folder starts a harness with, one word each: o for oMLX's own, h for the harness's.
OPT_PATHS=(); OPT_TOOLS=(); OPT_KINDS=(); OPT_WORDS=()
PRE_WORDS=(); POST_WORDS=()
# Whether Settings asks new chats to start with Block Internet and with Quiet, which only the app's window has.
ASKS_BLOCK=0; ASKS_QUIET=0
# The engine's address when it is one of this Mac's own in a network and not 127.0.0.1 (around_proxy). Empty otherwise.
ENGINE_HERE=""
# What tells the harness of the chat's browser, from the app: only a chat in its window has one.
BROWSER_WORDS=()
# What gives the harness the app's hooks, which tell the app what the chat is doing. Also only in its window.
HOOK_WORDS=()
# Block Internet, from the app: what starts the harness, sandbox-exec with the chat's profile, or nothing. NET_UNFENCED:
# the chat is to be kept off the internet and this Mac cannot, so nothing starts. NET_BLOCKED: it is kept off, by NET_FENCE
# or by a profile in STAND_WRAP that does the same, since sandboxes do not nest. Also only in its window.
NET_FENCE=(); NET_UNFENCED=0; NET_BLOCKED=0
# Keep to This Folder, from the app: the chat is to be kept to its project and can't be, so nothing starts. What keeps it
# is in STAND_WRAP and STAND_SETS.
FENCE_FAILED=0
# A chat that is to be kept, by either, on an OpenCode that did not say whether it shares a server (opencode_shares):
# nothing starts.
SHARES_UNSAID=0
# Quiet: the harness's own words for it, from the app. Also only in its window.
QUIET_WORDS=()
# Why the harness cannot search in this chat, in a sentence of the app's (search_path). Empty when it can.
SEARCH_LACKS=""
# The project's instructions for the harness, from the app: the person's own, and CLAUDE.md for one that does not read
# it. Also only in its window.
INSTRUCTION_WORDS=()
# The harness's own words for a chat on pipes, from the app: they come first after "--".
PIPE_WORDS=()
# The chat's own way to its engine, from the app, where it has one (network_words).
DOOR=""
# The port for the harness's own server, from the app. Also only for a chat on pipes.
HARNESS_PORT=""
# With one of these set, as a shell file for work may do, Claude Code goes to that cloud provider with the chat, whatever
# address it is given. They go for the harness, which is started on the engine's models (engine_only). The app's own list,
# ClaudeSettings.providers, which the helper uses on the other engines and the app's warning names.
CLAUDE_PROVIDERS=(CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_VERTEX CLAUDE_CODE_USE_FOUNDRY CLAUDE_CODE_USE_MANTLE
  CLAUDE_CODE_USE_ANTHROPIC_AWS CLAUDE_CODE_USE_ANTHROPIC_GOOGLE_CLOUD CLAUDE_CODE_USE_GATEWAY)
# The harness's stand-in: its folder while it is there, and what the harness starts under and with. See stand_in.
STAND_IN=""; STAND_WRAP=(); STAND_SETS=()
# The mode and effort a chat had in the app's Chat view, as the harness's words, from the app. Only in its window.
MOVE_WORDS=()
# The first message of a new conversation, from the app: the last word the harness starts with.
FIRST_WORDS=()
# What each harness is called and can be asked for comes with the model list. Until it has come,
# and from a helper that says nothing of it, Claude Code is the one that is known.
TOOL_IDS=(claude); TOOL_NAMES=("Claude Code"); TOOL_CONTS=(--continue); TOOL_RESS=(--resume); TOOL_HINTS=(-); TOOL_OPENS=(--resume)
TI_NAME="claude"; TI_CONT=""; TI_RES=""; TI_HINT=""; TI_OPEN=""
SEL_NAME="claude"; SEL_CONT=""; SEL_RES=""
RUN_NAME="Claude Code"; RUN_CONT=""; RUN_RES=""; RUN_OPEN=""
SERVER_STATE="checking"; STATUS_TEXT="Checking oMLX"
CLAUDE_PROJECTS="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects"

# ── defaults (the config file overrides these) ──────────────────────────────
OMLX_CLI="/Applications/oMLX.app/Contents/MacOS/omlx-cli"
TOOL="claude"
MODEL=""
PROJECT_ROOTS=""
MAX_RECENTS=15
MIN_SESSION=10
WINDOW_SIZE="120x34"
THEME="sunset"
ANIMATE=1
MOUSE=1
EDITOR_APP=""

# ${#string} must count characters, not bytes: make sure the locale is UTF-8.
case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
  *[Uu][Tt][Ff]-8*|*[Uu][Tt][Ff]8*) ;;
  *) export LC_CTYPE="en_US.UTF-8" ;;
esac

E=$'\033'
SEL=0; TOP=0; IT_N=0; NPINS=0; TOAST=""; IN_ALT=0; UI_ON=0; STTY_SAVED=""
SERVER_UP=0; HAS_GIT=""; MODELS_NOTE=""; MODELS_KEPT=""; MODELS_TRIED=0; MODEL_ISSUE=""; LAST_NOTICE=""
RUN_DIR=""; RUN_STAMP=0; RUN_T0=0
EMBEDDED=0; TOOL_RUNS=0   # a chat in the app's own window, and whether its tool is running
PIPED=0                   # that chat speaks with the app over pipes, and not in a terminal (see main)
LAST_RM_P=""; LAST_RM_T=0; LAST_RM_I=0
FIRST_DRAW=1

BANNER=(
"███████╗██╗  ██╗███████╗██╗     ██╗     ███████╗████████╗ █████╗ ██████╗ "
"██╔════╝██║  ██║██╔════╝██║     ██║     ██╔════╝╚══██╔══╝██╔══██╗██╔══██╗"
"███████╗███████║█████╗  ██║     ██║     ███████╗   ██║   ███████║██████╔╝"
"╚════██║██╔══██║██╔══╝  ██║     ██║     ╚════██║   ██║   ██╔══██║██╔══██╗"
"███████║██║  ██║███████╗███████╗███████╗███████║   ██║   ██║  ██║██║  ██║"
"╚══════╝╚═╝  ╚═╝╚══════╝╚══════╝╚══════╝╚══════╝   ╚═╝   ╚═╝  ╚═╝╚═╝  ╚═╝"
)

# ════════════════════════════════════════════════════════════════════════════
#  Config
# ════════════════════════════════════════════════════════════════════════════

write_default_config() {
  local roots="" d tmp
  for d in "$HOME/Sites" "$HOME/Projects" "$HOME/Developer" "$HOME/Code" "$HOME/Documents/Projekti"; do
    [ -d "$d" ] && roots="${roots:+$roots:}\$HOME${d#"$HOME"}"
  done
  [ -z "$roots" ] && roots='$HOME'
  # Written whole and then moved into place: the app, or a second window, may read it at any moment.
  tmp=$(mktemp "$CONFIG_DIR/config.XXXXXX" 2>/dev/null) || return 1
  cat > "$tmp" <<EOF
# ${APP_TITLE} launcher — settings
# Legacy config. M saves a separate choice for each folder in project-models.json.

# oMLX's command-line tool
OMLX_CLI="/Applications/oMLX.app/Contents/MacOS/omlx-cli"

# The harness for folders with no saved choice: claude, codex, opencode, …  (see: omlx-cli launch list)
# T saves a separate choice for each folder in project-harnesses.json.
TOOL="claude"

# Fallback model for folders with no saved choice. Empty = ask on first use.
MODEL=""

# Where "browse" (b) looks and "new project" (+) creates folders. Separate several with ':'.
PROJECT_ROOTS="$roots"

# How many recent folders to show in this menu (pinned ones don't count). The app remembers more
MAX_RECENTS=15

# A folder joins the recent list when its session ends normally, or once it has run this many
# seconds (so Ctrl+C or a closed window still counts, and a launch that oMLX refuses does not).
MIN_SESSION=10

# Grow the Terminal window to at least COLUMNSxROWS on start. Empty = leave it alone.
WINDOW_SIZE="120x34"

# Colours of the logo: sunset, claude, ocean or mono
THEME="sunset"

# Animate the logo on start (1 = yes, 0 = no)
ANIMATE=1

# Click and scroll in the menus (1 = yes, 0 = no; hold Option to select text while it's on)
MOUSE=1

# App for "open in editor" (e). Empty = first found: Cursor, Visual Studio Code, Zed, Nova, Sublime Text.
EDITOR_APP=""
EOF
  mv -n "$tmp" "$CONFIG_FILE"; rm -f "$tmp"
}

# The config is shell and runs with your rights. Read it only when nobody else can have written it:
# it has to be your file, and not writable by group or others. A symlink is judged by its target.
check_config() {
  local owner mode who why="" fix
  read -r owner mode who <<< "$(stat -L -f '%u %Lp %Su' "$CONFIG_FILE" 2>/dev/null)"
  printf -v fix 'chmod go-w %q' "$CONFIG_FILE"
  case "$owner$mode" in ''|*[!0-9]*) why="its owner and permissions cannot be read"; fix="ls -l${fix#chmod go-w}" ;; esac
  if [ -z "$why" ] && [ "$owner" != "$(id -u)" ]; then
    why="it belongs to $who, not to you"; printf -v fix 'sudo chown "$USER" %q' "$CONFIG_FILE"
  fi
  if [ -z "$why" ] && (( 8#$mode & 8#022 )); then why="group or others can write to it (mode $mode)"; fi
  # An access list can grant the same, and the mode does not show it.
  if [ -z "$why" ] && ls -Llde "$CONFIG_FILE" 2>/dev/null | grep -v " user:$who " |
       grep -Eq '^ *[0-9]+: .* allow .*(write|append|chown)'; then
    why="its access list lets someone else change it"; printf -v fix 'chmod -N %q' "$CONFIG_FILE"
  fi
  [ -z "$why" ] && return 0
  pretty "$CONFIG_FILE"
  printf '\n  Not reading the settings in %s\n  because %s.\n\n' "$PRETTY" "$why"
  printf '  That file is run as shell commands, so it has to be yours, and yours alone to change.\n'
  printf '  Look at what it contains. If it is as you left it, repair it and start again:\n\n'
  printf '    %s\n' "$fix"
  any_key "to close"
  printf '\n'
  ((EMBEDDED)) && exit 78
  exit 1
}

init_config() {
  mkdir -p "$CONFIG_DIR"
  [ -f "$CONFIG_FILE" ] || write_default_config
  # No file (the folder is not writable): the defaults above apply.
  if [ -e "$CONFIG_FILE" ]; then
    check_config
    # shellcheck source=/dev/null
    . "$CONFIG_FILE"
  fi
  LEGACY_MODEL=$MODEL
  # The engine of new projects, as the app keeps it. No file, or a word it does not know, is oMLX.
  local engine=""
  if [ -r "$CONFIG_DIR/engine" ]; then IFS= read -r engine < "$CONFIG_DIR/engine" || :; fi
  case $engine in omlx|ollama|splash|endpoint) DEFAULT_ENGINE=$engine ;; esac
  ENGINE=$DEFAULT_ENGINE; WANT_ENGINE=$DEFAULT_ENGINE
  case $ENGINE in ollama) ENGINE_NAME="Ollama" ;; splash) ENGINE_NAME="Splash" ;; endpoint) ENGINE_NAME="Custom Endpoint" ;; esac
  # The app keeps the harness chosen there for new projects in a file of its own, which goes before TOOL.
  local chosen=""
  if [ -r "$CONFIG_DIR/harness" ]; then IFS= read -r chosen < "$CONFIG_DIR/harness" || :; fi
  if [[ $chosen =~ ^[a-z][a-z0-9_]*$ ]]; then
    case $chosen in claude_desktop|codex_app|dsh) ;; *) TOOL=$chosen ;; esac
  fi
  # A name oMLX could take, and none of the desktop apps: those are not a chat in a folder.
  [[ $TOOL =~ ^[a-z][a-z0-9_]*$ ]] || TOOL=claude
  case $TOOL in claude_desktop|codex_app|dsh) TOOL=claude ;; esac
  DEFAULT_TOOL=$TOOL; SEL_NAME=$TOOL
  if [ -z "${OMLX_BASE_PATH:-}" ] && [ -r "$HOME/Library/Application Support/oMLX/base-path" ]; then
    IFS= read -r OMLX_BASE_PATH < "$HOME/Library/Application Support/oMLX/base-path" || :
    if [ -n "$OMLX_BASE_PATH" ]; then export OMLX_BASE_PATH; fi
  fi
  [ -n "${SHELLSTAR_OMLX_CLI:-}" ] && OMLX_CLI=$SHELLSTAR_OMLX_CLI
  [ -n "$PROJECT_ROOTS" ] || PROJECT_ROOTS=$HOME
  case $MAX_RECENTS in ''|*[!0-9]*) MAX_RECENTS=15 ;; esac
  case $MIN_SESSION in ''|*[!0-9]*) MIN_SESSION=10 ;; esac
  MIN_SESSION=$((10#$MIN_SESSION))   # "08" is eight, not a broken octal number
  ROOTS=()
  local r
  local IFS=':'
  set -f   # split on ":" only: a root such as "Projects [old]" is a name, not a pattern
  for r in $PROJECT_ROOTS; do
    case $r in "~") r=$HOME ;; "~/"*) r="$HOME/${r#\~/}" ;; esac
    [ "$r" != "/" ] && r=${r%/}
    [ -n "$r" ] && ROOTS+=("$r")
  done
  set +f
  [ ${#ROOTS[@]} -gt 0 ] || ROOTS=("$HOME")
}

set_config() {  # KEY VALUE
  local key=$1 val=$2 tmp
  val=${val//\\/\\\\}; val=${val//\"/\\\"}; val=${val//\$/\\\$}; val=${val//\`/\\\`}
  if grep -q "^$key=" "$CONFIG_FILE" 2>/dev/null; then
    tmp=$(mktemp "$CONFIG_DIR/config.XXXXXX" 2>/dev/null) || return 1
    # -f: with a terminal on stdin, mv stops to ask before replacing a file that is read-only or locked.
    K="$key" L="$key=\"$val\"" awk 'index($0, ENVIRON["K"] "=") == 1 { print ENVIRON["L"]; next } { print }' \
      "$CONFIG_FILE" > "$tmp" && mv -f "$tmp" "$CONFIG_FILE" 2>/dev/null || { rm -f "$tmp"; return 1; }
  else
    printf '%s="%s"\n' "$key" "$val" 2>/dev/null >> "$CONFIG_FILE"
  fi
}

# ════════════════════════════════════════════════════════════════════════════
#  Recent & pinned folders
# ════════════════════════════════════════════════════════════════════════════

load_recents() {
  REC_P=(); REC_T=()
  [ -f "$RECENTS_FILE" ] || return 0
  local line t p j dup
  while IFS= read -r line || [ -n "$line" ]; do
    [ -z "$line" ] && continue
    t=0; p=$line
    case $line in
      [0-9]*$'\t'*) t=${line%%$'\t'*}; p=${line#*$'\t'} ;;
    esac
    case $t in *[!0-9]*) t=0; p=$line ;; esac
    t=$((10#$t))   # "089" is not an octal number
    [ "$p" != "/" ] && p=${p%/}
    listable "$p" || continue
    dup=0
    for ((j=0; j<${#REC_P[@]}; j++)); do [ "${REC_P[j]}" = "$p" ] && { dup=1; break; }; done
    [ $dup = 1 ] && continue
    REC_P+=("$p"); REC_T+=("$t")
  done < "$RECENTS_FILE"
}

load_pins() {
  PIN_P=()
  [ -f "$PINS_FILE" ] || return 0
  local l
  while IFS= read -r l || [ -n "$l" ]; do listable "$l" && PIN_P+=("$l"); done < "$PINS_FILE"
}

# The app lists absolute paths without control characters and nothing else. Do the same here:
# such a line can only come from a damaged file, and an escape character in it would redraw the screen.
listable() { [[ $1 == /* && $1 != *[[:cntrl:]]* ]]; }

is_pinned() {
  local i
  for ((i=0; i<${#PIN_P[@]}; i++)); do [ "${PIN_P[i]}" = "$1" ] && return 0; done
  return 1
}

# Pinned folders first (in pin order), then the rest by last use.
build_items() {
  local i j t
  load_recents; load_pins
  IT_P=(); IT_T=(); IT_PIN=(); DCACHE=(); DCACHE_P=()
  for ((i=0; i<${#PIN_P[@]}; i++)); do
    t=0
    for ((j=0; j<${#REC_P[@]}; j++)); do [ "${REC_P[j]}" = "${PIN_P[i]}" ] && { t=${REC_T[j]}; break; }; done
    IT_P+=("${PIN_P[i]}"); IT_T+=("$t"); IT_PIN+=(1)
  done
  NPINS=${#PIN_P[@]}
  for ((i=0; i<${#REC_P[@]} && ${#IT_P[@]}<NPINS+MAX_RECENTS; i++)); do
    is_pinned "${REC_P[i]}" && continue
    IT_P+=("${REC_P[i]}"); IT_T+=("${REC_T[i]}"); IT_PIN+=(0)
  done
  IT_N=${#IT_P[@]}
  ((SEL >= IT_N)) && SEL=$((IT_N-1))
  ((SEL < 0)) && SEL=0
}

select_path() {
  local i
  for ((i=0; i<IT_N; i++)); do [ "${IT_P[i]}" = "$1" ] && { SEL=$i; return 0; }; done
  return 1
}

toggle_pin() {
  ((IT_N)) || return
  local p=${IT_P[SEL]}
  "$HELPER" --edit toggle "$p" 2>/dev/null || { TOAST="Could not update pins"; return 1; }
  build_items; select_path "$p"
}

remove_item() {
  ((IT_N)) || return
  local p=${IT_P[SEL]}
  "$HELPER" --edit remove "$p" 2>/dev/null || { TOAST="Could not update history"; return 1; }
  LAST_RM_P=$p; LAST_RM_T=${IT_T[SEL]}; LAST_RM_I=-1
  ((IT_PIN[SEL])) && LAST_RM_I=$SEL
  TOAST="${MUT}Removed from history   ${KEYC}u${MUT} undo${RST}"
  build_items
}

undo_remove() {
  [ -n "$LAST_RM_P" ] || { TOAST="Nothing to undo"; return; }
  "$HELPER" --restore "$LAST_RM_P" "$LAST_RM_T" "$LAST_RM_I" 2>/dev/null || { TOAST="Could not restore project"; return 1; }
  build_items; select_path "$LAST_RM_P"
  TOAST="${GOOD}Restored${RST}"
  LAST_RM_P=""
}

#  Small helpers
# ════════════════════════════════════════════════════════════════════════════

term_size() {
  local s r c
  s=$(stty size 2>/dev/null)
  r=${s% *}; c=${s#* }
  case $r in ''|*[!0-9]*) r=24 ;; esac
  case $c in ''|*[!0-9]*) c=80 ;; esac
  ROWS=$r; COLS=$c
}

strip_ansi() { STRIPPED=${1//$E\[*([0-9;])m/}; }
sp()      { printf -v SP '%*s' "$1" ''; }
rule()    { printf -v RULE '%*s' "$1" ''; RULE=${RULE// /─}; }
pad()     { local n=$(( $2 - ${#1} )); ((n < 0)) && n=0; printf -v PADDED '%s%*s' "$1" "$n" ''; }
set_title() { printf '%s]0;%s\a' "$E" "$1"; }

trunc_end() {
  if (( $2 <= 0 )); then TRUNC=""   # a window too narrow for this column: a negative length ends the script
  elif (( ${#1} <= $2 )); then TRUNC=$1
  elif (( $2 == 1 )); then TRUNC=${1:0:1}
  else TRUNC="${1:0:$(($2-1))}…"
  fi
}

trunc_mid() {
  local s=$1 w=$2 n=${#1} h t
  if ((w <= 0)); then TRUNC=""; return; fi
  if ((n <= w)); then TRUNC=$s; return; fi
  if ((w <= 3)); then TRUNC=${s:0:w}; return; fi
  h=$(( (w-1)/2 )); t=$(( w-1-h ))
  TRUNC="${s:0:h}…${s:n-t}"
}

pretty() {
  case $1 in
    "$HOME") PRETTY="~" ;;
    "$HOME"/*) PRETTY="~${1#"$HOME"}" ;;
    *) PRETTY=$1 ;;
  esac
}

dname() {
  case $1 in
    /) DNAME="/" ;;
    "$HOME") DNAME="~" ;;
    *) DNAME=${1##*/} ;;
  esac
}

ago() {
  local t=$1 d
  if ((t <= 0)); then AGO=""; return; fi
  d=$(( NOW - t )); ((d < 0)) && d=0
  if   ((d < 60));      then AGO="just now"
  elif ((d < 3600));    then AGO="$((d/60))m ago"
  elif ((d < 86400));   then AGO="$((d/3600))h ago"
  elif ((d < 604800));  then AGO="$((d/86400))d ago"
  elif ((d < 2592000)); then AGO="$((d/604800))w ago"
  else AGO="$((d/2592000))mo ago"
  fi
}

fmt_dur() {
  local s=$1
  if   ((s < 60));   then DUR="${s}s"
  elif ((s < 3600)); then DUR="$((s/60))m $((s%60))s"
  else DUR="$((s/3600))h $(((s%3600)/60))m"
  fi
}

is_offline() {  # a folder on an external drive that isn't plugged in
  case $1 in
    /Volumes/*) local v=${1#/Volumes/}; v=${v%%/*}; [ ! -d "/Volumes/$v" ] ;;
    *) return 1 ;;
  esac
}

# Claude Code names a project's folder after its path, with every character other than an ASCII
# letter or digit replaced by "-". It counts as JavaScript does: an emoji is two characters. Done on
# bytes, because in a UTF-8 locale bash 3.2 lets [a-z] match accented letters as well.
chat_dir() {  # PATH → CHATDIR
  local LC_ALL=C s=$1
  s=${s//[$'\xf0'-$'\xf7'][$'\x80'-$'\xbf'][$'\x80'-$'\xbf'][$'\x80'-$'\xbf']/--}
  s=${s//[$'\xc0'-$'\xef']*([$'\x80'-$'\xbf'])/-}
  CHATDIR="$CLAUDE_PROJECTS/${s//[^a-zA-Z0-9]/-}"
}

chat_info() {  # PATH → CHATS (Claude Code conversations started there), CHAT_T (newest)
  CHATS=0; CHAT_T=0
  chat_dir "$1"
  set -- "$CHATDIR"/*.jsonl
  [ -e "$1" ] || return 0
  CHATS=$#
  CHAT_T=$(stat -f %m "$@" 2>/dev/null | sort -rn | head -1)
  case $CHAT_T in ''|*[!0-9]*) CHAT_T=0 ;; esac
}

abs_dir() {  # a path as the shell passed it → CLEANED: absolute, one spelling per folder, or ""
  local s=$1
  CLEANED=""
  [ -n "$s" ] || return
  case $s in /*) ;; *) s="$START_DIR/$s" ;; esac
  [ -f "$s" ] && s=$(dirname "$s")
  # "x/", "x/." and "//x" name the same folder as "x". The model and the history are kept per spelling.
  if [ -d "$s" ]; then s=$(cd "$s" 2>/dev/null && pwd); fi
  case $s in //*) s="/${s##+(/)}" ;; esac
  [ "$s" != "/" ] && s=${s%/}
  CLEANED=$s
}

clean_path() {  # whatever the user typed or dragged in → CLEANED (absolute) or ""
  local s=$1 head out=""
  s=${s#"${s%%[! ]*}"}; s=${s%"${s##*[! ]}"}
  if [[ $s == \'*\' || $s == \"*\" ]]; then s=${s:1:${#s}-2}; fi
  [[ $s == *\\* ]] && s=$(printf '%s' "$s" | sed 's/\\\(.\)/\1/g')
  case $s in
    "~") s=$HOME ;;
    "~/"*) s="$HOME/${s#\~/}" ;;
    file://*)  # a URL: every %XX is one byte of the name, not just %20
      s=${s#file://}; s=${s#localhost}
      while [[ $s == *%[0-9A-Fa-f][0-9A-Fa-f]* ]]; do
        head=${s%%\%[0-9A-Fa-f][0-9A-Fa-f]*}
        printf -v out '%s%s%b' "$out" "$head" "\\x${s:${#head}+1:2}"
        s=${s:${#head}+3}
      done
      s=$out$s ;;
  esac
  abs_dir "$s"
}

find_editor() {
  EDITOR_FOUND=""
  if [ -n "$EDITOR_APP" ]; then EDITOR_FOUND=$EDITOR_APP; return 0; fi
  local a
  for a in "Cursor" "Visual Studio Code" "Zed" "Nova" "Sublime Text" "Windsurf"; do
    if [ -d "/Applications/$a.app" ] || [ -d "$HOME/Applications/$a.app" ]; then EDITOR_FOUND=$a; return 0; fi
  done
  return 1
}

open_editor() {
  dname "$1"
  if find_editor && open -a "$EDITOR_FOUND" "$1" 2>/dev/null; then
    TOAST="${MUT}Opened ${TXT}${DNAME}${MUT} in ${EDITOR_FOUND}${RST}"
  else
    TOAST="${WARN}No editor found${RST} ${MUT}— set EDITOR_APP in the config${RST}"
  fi
}

# ════════════════════════════════════════════════════════════════════════════
#  The engine: oMLX, or another the app sets up
# ════════════════════════════════════════════════════════════════════════════

set_runner() {
  case $ENGINE in
    omlx) RUNNER=("$OMLX_CLI"); ENGINE_NAME="oMLX" ;;
    ollama) RUNNER=("$HELPER" --run "$ENGINE"); ENGINE_NAME="Ollama" ;;
    splash) RUNNER=("$HELPER" --run "$ENGINE"); ENGINE_NAME="Splash" ;;
    *) RUNNER=("$HELPER" --run "$ENGINE"); ENGINE_NAME="Custom Endpoint" ;;
  esac
}
# What starts the harness on ENGINE: RUNNER, and on oMLX the app's helper for a harness that oMLX has no
# integration for. oMLX's own harnesses are started by omlx-cli as they always were. The Chat view's OpenCode
# on oMLX goes through the helper first, which makes it ask after the person's shell files ran (the helper's
# --run does the same for the other engines).
set_launcher() {  # TOOL → LAUNCHER
  local i
  LAUNCHER=("${RUNNER[@]}")
  [ "$ENGINE" = omlx ] || return 0
  # A chat with a door of its own (EngineDoor in the app) is started there by the app's helper: omlx-cli would write the door's
  # address, which goes with the chat, into the harness's own files.
  if [ -n "$DOOR" ]; then LAUNCHER=("$HELPER" --run omlx); return 0; fi
  for ((i=0; i<${#OWN_IDS[@]}; i++)); do
    if [ "${OWN_IDS[i]}" = "$1" ]; then LAUNCHER=("$HELPER" --run omlx); return 0; fi
  done
  if ((PIPED)) && [ "$1" = opencode ] && [ "${PIPE_WORDS[0]:-}" = acp ]; then LAUNCHER=("$HELPER" --asks "${LAUNCHER[@]}"); fi
  return 0
}
# What the header says the menu is for: the engine whose models it shows, in few enough letters.
engine_tag() { if [ "$ENGINE" = endpoint ]; then printf 'your endpoint'; else printf '%s' "$ENGINE_NAME"; fi; }

check_server() {
  local data kind a b c d e was="" sig=""
  SAVED_PATHS=(); SAVED_IDS=()
  MODEL_IDS=(); MODEL_INFOS=(); MODEL_OK=(); MODEL_LIMITS=(); MODEL_ALIASES=()
  SERVER_STATE="invalid"; STATUS_TEXT="Check launcher settings"; SERVER_UP=0; MODEL_ISSUE=""
  if [ -e "$MODELS_FILE" ]; then was=$(models_id); fi
  # The helper's own complaints go to stderr and would be drawn over the menu.
  set_runner
  if ! data=$("$HELPER" --snapshot "$TOOL" "$ENGINE" 2>/dev/null); then
    # It gives up when it cannot read the per-folder models, and the menu must not hang on that file.
    # Whether the helper reads it is the only test: a check of the JSON made here could disagree.
    [ -n "$was" ] && ((!MODELS_TRIED)) || return 1
    if ! park_models "$was"; then STATUS_TEXT="Cannot read project-models.json"; return 1; fi
    data=$("$HELPER" --snapshot "$TOOL" "$ENGINE" 2>/dev/null) || { unpark_models; return 1; }
    if [ -n "$MODELS_KEPT" ]; then
      MODELS_NOTE="Saved models unreadable, kept as ${MODELS_KEPT##*/}"; TOAST="${WARN}${MODELS_NOTE}${RST}"
    fi
  fi
  # What the helper says of the harnesses replaces what was known. When it says nothing, that stays.
  case $data in *$'\ntool\t'*)
    USES_PATHS=(); USES_IDS=(); ON_PATHS=(); ON_IDS=(); TOOL_IDS=(); TOOL_NAMES=(); TOOL_CONTS=(); TOOL_RESS=(); TOOL_HINTS=(); TOOL_OPENS=()
    OWN_IDS=(); ASKS_BLOCK=0; ASKS_QUIET=0; ENGINE_HERE=""
    OPT_PATHS=(); OPT_TOOLS=(); OPT_KINDS=(); OPT_WORDS=() ;;
  esac
  while IFS=$'\t' read -r kind a b c d e f; do
    case $kind in
      status) SERVER_STATE=$a; STATUS_TEXT=$b ;;
      # The engine the models are of, its name, and the engine of new projects. An older helper says none: oMLX.
      engine) case $a in omlx|ollama|splash|endpoint) ENGINE=$a; ENGINE_NAME=$b ;; esac
              case $c in omlx|ollama|splash|endpoint) DEFAULT_ENGINE=$c ;; esac ;;
      on) ON_PATHS+=("$a"); ON_IDS+=("$b") ;;   # a folder whose chats run on an engine of their own
      # A model: its id, what to show of it, whether it can be used, its context window in tokens (a
      # dash when unknown) and its alias. An older helper gives the alias fourth.
      model) MODEL_IDS+=("$a"); MODEL_INFOS+=("$b"); MODEL_OK+=("$c")
             if [[ $d =~ ^([0-9]+|-)$ ]]; then MODEL_LIMITS+=("$d"); MODEL_ALIASES+=("$e"); else MODEL_LIMITS+=("-"); MODEL_ALIASES+=("$d"); fi ;;
      saved) SAVED_PATHS+=("$a"); SAVED_IDS+=("$b") ;;
      # A harness: its name, then what follows "--" to go on with the newest conversation and to
      # list the earlier ones, then how it is installed, then what stands before a conversation's
      # id to open that one. A dash is "it has none", and so is a helper that does not say.
      tool) TOOL_IDS+=("$a"); TOOL_NAMES+=("$b"); TOOL_CONTS+=("$c"); TOOL_RESS+=("$d"); TOOL_HINTS+=("$e"); TOOL_OPENS+=("${f:--}") ;;
      net) case $a in block) ASKS_BLOCK=1 ;; quiet) ASKS_QUIET=1 ;;
             here) [[ -z $b || $b == *[!0-9A-Fa-f.:]* ]] || ENGINE_HERE=$b ;; esac ;;
      own) OWN_IDS+=("$a") ;;   # a harness oMLX has no integration for: on oMLX the helper starts it
      uses) USES_PATHS+=("$a"); USES_IDS+=("$b"); sig+="$a=$b;" ;;
      # One extra word for a folder and harness, in the order the words are passed. The word is the
      # last thing on the line, so it may be empty or have blanks in it.
      opt) case $c in o|h) OPT_PATHS+=("$a"); OPT_TOOLS+=("$b"); OPT_KINDS+=("$c"); OPT_WORDS+=("$d") ;; esac ;;
      issue) MODEL_ISSUE=$a ;;   # why models are unavailable, e.g. a tier model in oMLX that is too small
      # Something the app wants said, such as saved models it could not read. Once, not on every refresh.
      notice) if [ -n "$a" ] && [ "$a" != "$LAST_NOTICE" ]; then LAST_NOTICE=$a; TOAST="${WARN}${a}${RST}"; fi ;;
    esac
  done <<< "$data"
  if [ "$SERVER_STATE" = ready ]; then SERVER_UP=1; fi
  set_runner
  # The window chose another harness for some folder: what the menu says of each folder is stale.
  if [ "$sig" != "$USES_SIG" ]; then USES_SIG=$sig; DCACHE=(); DCACHE_P=(); fi
  return 0
}

models_id() { stat -f '%i %m %z' "$MODELS_FILE" 2>/dev/null; }   # changes whenever the file is replaced

# Move the file the helper could not read aside, whole and under a new name, so that nothing is lost
# and M can save again. Never edited, overwritten or deleted. The app takes the same lock for its own
# writes, and the file is looked at once more inside it: the app may have just put a good one there.
park_models() {
  local kept mask rc=1
  MODELS_KEPT=""
  mask=$(umask); umask 077   # for the lock file, when this is what creates it
  {
    if lockf -s -t 5 9; then
      rc=0
      if [ "$(models_id)" = "$1" ]; then
        # A name nothing has, and mv -n: an earlier copy is never replaced either.
        kept=$(mktemp -u "$MODELS_FILE.unreadable-XXXXXX") && mv -n "$MODELS_FILE" "$kept" &&
          [ ! -e "$MODELS_FILE" ] && MODELS_KEPT=$kept || rc=1
      fi
    fi
  } 2>/dev/null 9>>"$STATE_LOCK"
  umask "$mask"
  return $rc
}

# The helper still fails, so that file was not the reason. Back where it was, unless a new one is
# there, and not tried again: the next refresh would only move it back and forth.
unpark_models() {
  MODELS_TRIED=1
  [ -n "$MODELS_KEPT" ] || return 0
  { lockf -s -t 5 9 && [ ! -e "$MODELS_FILE" ] && mv -n "$MODELS_KEPT" "$MODELS_FILE"; } 2>/dev/null 9>>"$STATE_LOCK"
  MODELS_KEPT=""
}

resolve_model() {
  local p=$1 i
  # The config's MODEL is from before there were other engines: an oMLX model.
  MODEL=""; [ "$ENGINE" = omlx ] && MODEL=$LEGACY_MODEL
  for ((i=0; i<${#SAVED_PATHS[@]}; i++)); do
    if [ "${SAVED_PATHS[i]}" = "$p" ]; then MODEL=${SAVED_IDS[i]}; break; fi
  done
  model_info
}

# The harness of a folder: the one saved for it, else the one from the config.
resolve_tool() {  # PATH → WANT WANT_ENGINE
  local p=$1 i
  WANT=$DEFAULT_TOOL
  for ((i=0; i<${#USES_PATHS[@]}; i++)); do
    if [ "${USES_PATHS[i]}" = "$p" ]; then WANT=${USES_IDS[i]}; break; fi
  done
  WANT_ENGINE=$DEFAULT_ENGINE
  for ((i=0; i<${#ON_PATHS[@]}; i++)); do
    if [ "${ON_PATHS[i]}" = "$p" ]; then WANT_ENGINE=${ON_IDS[i]}; break; fi
  done
  [ -z "$NATIVE_ENGINE" ] || WANT_ENGINE=$NATIVE_ENGINE
}

# The extra words the folder starts this harness with, as the window keeps them: oMLX's own options
# (PRE_WORDS), which go before "--", and the harness's (POST_WORDS), which go after it.
launch_words() {  # DIR TOOL → PRE_WORDS POST_WORDS
  local i
  PRE_WORDS=(); POST_WORDS=()
  for ((i=0; i<${#OPT_PATHS[@]}; i++)); do
    [ "${OPT_PATHS[i]}" = "$1" ] && [ "${OPT_TOOLS[i]}" = "$2" ] || continue
    if [ "${OPT_KINDS[i]}" = o ]; then PRE_WORDS+=("${OPT_WORDS[i]}"); else POST_WORDS+=("${OPT_WORDS[i]}"); fi
  done
}

# The app's words for the harness that let it use the chat's browser, one a line, as they go after "--".
# Like SHELLSTAR_EMBEDDED they are the app's word to this script, which the tool has no use for. A line that
# could stand for something else, or for two words, is no word of the app's: then none of them is taken.
browser_words() {  # → BROWSER_WORDS
  local line
  BROWSER_WORDS=()
  if ((EMBEDDED)) && [ -n "${SHELLSTAR_BROWSER_WORDS:-}" ]; then
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      if [[ $line == *[[:cntrl:]]* ]]; then BROWSER_WORDS=(); break; fi
      BROWSER_WORDS+=("$line")
    done <<< "$SHELLSTAR_BROWSER_WORDS"
  fi
  unset SHELLSTAR_BROWSER_WORDS
}

# The app's words that give the harness its hooks, one a line, on the same terms as the browser's.
hook_words() {  # → HOOK_WORDS
  local line
  HOOK_WORDS=()
  if ((EMBEDDED)) && [ -n "${SHELLSTAR_HOOK_WORDS:-}" ]; then
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      if [[ $line == *[[:cntrl:]]* ]]; then HOOK_WORDS=(); break; fi
      HOOK_WORDS+=("$line")
    done <<< "$SHELLSTAR_HOOK_WORDS"
  fi
  unset SHELLSTAR_HOOK_WORDS
}

# Block Internet's profile, from the app (see NetworkBlock there): the harness, and everything it starts, runs under it
# and reaches only this Mac. The terminal, this script and the person's shell stay outside it. Like the words, it is the
# app's word to this script, which the tool has no use for.
net_fence() {  # → NET_FENCE NET_UNFENCED NET_BLOCKED
  local line
  NET_FENCE=(); NET_UNFENCED=0; NET_BLOCKED=0
  if ((EMBEDDED)) && [ -n "${SHELLSTAR_BLOCK_PROFILE:-}" ]; then
    if [ -x /usr/bin/sandbox-exec ]; then NET_FENCE=(/usr/bin/sandbox-exec -p "$SHELLSTAR_BLOCK_PROFILE"); NET_BLOCKED=1; else NET_UNFENCED=1; fi
    # Variables that lead the harness to its temporary folder and to a background program of its own inside the sandbox,
    # whatever the shell files say.
    if ((NET_BLOCKED)) && [ -n "${SHELLSTAR_BLOCK_SETS:-}" ]; then
      NET_FENCE+=(/usr/bin/env)
      while IFS= read -r line; do case $line in TMPDIR=/*|XDG_STATE_HOME=/*|JUPYTER_RUNTIME_DIR=/*) NET_FENCE+=("$line") ;; esac; done <<< "$SHELLSTAR_BLOCK_SETS"
    fi
  fi
  # SHELLSTAR_FENCED tells the app's helper of the sandbox (embedded_tool). What a shell file says of it counts for nothing.
  unset SHELLSTAR_BLOCK_PROFILE SHELLSTAR_BLOCK_SETS SHELLSTAR_FENCED
}

# Codex's terminals may share a server in the background (codex app-server daemon), which runs their commands outside this
# chat's sandbox. A chat in one asks for none, with a word that an older Codex would stop at: so Codex is asked first.
codex_shares() {  # DIR
  (cd / && export PATH="$(whole_paths "$PATH" "$1")" && "${NET_FENCE[@]}" codex --help) 2>/dev/null </dev/null | grep -q -- '--no-daemon'
}

# OpenCode's terminals share a service in the background from version 2 on (opencode serve --service). It has the
# configuration, the engine, the browser and the hooks of the chat that started it, runs every chat's commands outside
# their sandboxes, and stays when they are gone. So each chat has a server of its own, with a word that version 1, which has
# no such service, stops at: OpenCode is asked first. Not in a chat whose own words name a server, or say it already.
opencode_shares() {  # DIR → 0: it has the word, 1: it needs none, 2: it did not say
  local said word
  for word in "${POST_WORDS[@]}"; do case $word in --standalone|--server|--server=*) return 1 ;; esac; done
  (export PATH="$(whole_paths "$PATH" "$1")" && command -v opencode >/dev/null 2>&1) || return 1   # what starts it says that
  said=$( (cd / && export PATH="$(whole_paths "$PATH" "$1")" && "${NET_FENCE[@]}" opencode --help) 2>&1 </dev/null )
  case $said in *--standalone*) return 0 ;; *--session*) return 1 ;; esac
  return 2
}

# Keep to This Folder's word, from the app (see Fence.Ask there): the harness, and everything it starts, may change files
# only in its project. The helper makes the profile here and not in the app, as only the person's shell knows the PATH
# where the harness and its tools are. It answers in words that end in a NUL byte: the command the harness runs under, an
# empty word, its variables, and "." last. An answer without that end is none, and then nothing starts. Only the harness
# is under it (see stand_in): omlx-cli and the helper have the harness's settings to write.
#
# Before net_fence, whose profile the helper asks for in this one, since sandboxes do not nest: NET_FENCE goes then.
fence() {  # → STAND_WRAP STAND_SETS FENCE_FAILED
  local word line words=() i n
  FENCE_FAILED=0; STAND_WRAP=(); STAND_SETS=()
  if ((EMBEDDED)) && [ -n "${SHELLSTAR_FENCE:-}" ]; then
    FENCE_FAILED=1
    # The terminal the chat is in is the one it may write to. A chat on pipes has none.
    line=""; ((PIPED)) || line=$(/usr/bin/tty 2>/dev/null) || line=""
    while IFS= read -r -d '' word; do words+=("$word"); done < <("$HELPER" --fence "$line")
    n=${#words[@]}
    if ((n)) && [ "${words[n-1]}" = . ]; then
      for ((i=0; i<n-1; i++)); do [ -n "${words[i]}" ] || break; STAND_WRAP+=("${words[i]}"); done
      for ((i++; i<n-1; i++)); do STAND_SETS+=("${words[i]}"); done
      ((${#STAND_WRAP[@]} && ${#STAND_SETS[@]})) && FENCE_FAILED=0
    fi
  fi
  unset SHELLSTAR_FENCE
}

# Quiet's words for the harness, one a line, on the same terms as the browser's: Codex takes its switches there.
quiet_words() {  # → QUIET_WORDS
  local line
  QUIET_WORDS=()
  if ((EMBEDDED)) && [ -n "${SHELLSTAR_QUIET_WORDS:-}" ]; then
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      if [[ $line == *[[:cntrl:]]* ]]; then QUIET_WORDS=(); break; fi
      QUIET_WORDS+=("$line")
    done <<< "$SHELLSTAR_QUIET_WORDS"
  fi
  unset SHELLSTAR_QUIET_WORDS
}

# The project's instructions as the harness's words, from the app. A word may hold lines, so the words are separated by
# the record separator (0x1E) rather than by lines. Nothing else unprintable comes through.
instruction_words() {  # → INSTRUCTION_WORDS
  local word sep=$'\x1e'
  INSTRUCTION_WORDS=()
  if ((EMBEDDED)) && [ -n "${SHELLSTAR_INSTRUCTION_WORDS:-}" ]; then
    # Read, not cut from a string: bash 3.2 took eleven seconds for that with the longest text the app sends.
    while IFS= read -r -d "$sep" word; do
      [ -n "$word" ] && INSTRUCTION_WORDS+=("$word")
    done <<< "$SHELLSTAR_INSTRUCTION_WORDS$sep"
  fi
  unset SHELLSTAR_INSTRUCTION_WORDS
}

# The words that start the harness in the mode and at the effort a chat had in the app's Chat view, one a line, on the
# same terms as the browser's: a chat that moves to its terminal goes on as it was.
move_words() {  # → MOVE_WORDS
  local line
  MOVE_WORDS=()
  if ((EMBEDDED)) && [ -n "${SHELLSTAR_MOVE_WORDS:-}" ]; then
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      if [[ $line == *[[:cntrl:]]* ]]; then MOVE_WORDS=(); break; fi
      MOVE_WORDS+=("$line")
    done <<< "$SHELLSTAR_MOVE_WORDS"
  fi
  unset SHELLSTAR_MOVE_WORDS
}

# The first message of a new conversation, as it was written on the project's page in the app: what stands before it on the
# first line ("--", or an option that ends in "="), and the message after that, whatever is in it. It is one word, and "--"
# or its option keeps it from being read as anything else. Also for a chat that opens in Terminal, whose command file says it.
first_words() {  # MODE → FIRST_WORDS
  local said=${SHELLSTAR_FIRST_MESSAGE:-} way
  FIRST_WORDS=(); unset SHELLSTAR_FIRST_MESSAGE
  [ "$1" = new ] && ((!PIPED)) && [[ $said == *$'\n'* ]] || return 0
  way=${said%%$'\n'*}; said=${said#*$'\n'}
  [ -n "$said" ] || return 0
  case $way in
    --) FIRST_WORDS=(-- "$said") ;;
    --*=) FIRST_WORDS=("$way$said") ;;
  esac
}

# The words that make the harness speak with the app over pipes, one a line, on the same terms as the browser's:
# Claude Code's stream-json options, Codex's app-server. Only a chat on pipes takes them.
pipe_words() {  # → PIPE_WORDS
  local line
  PIPE_WORDS=()
  if ((PIPED)) && [ -n "${SHELLSTAR_PIPE_WORDS:-}" ]; then
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      if [[ $line == *[[:cntrl:]]* ]]; then PIPE_WORDS=(); break; fi
      PIPE_WORDS+=("$line")
    done <<< "$SHELLSTAR_PIPE_WORDS"
  fi
  unset SHELLSTAR_PIPE_WORDS
}

# The port for a server that the harness opens for itself, from the app (HarnessPort there), which every chat that is held has
# shut from its start. Nobody after this is told.
harness_port() {  # → HARNESS_PORT
  HARNESS_PORT=""
  if ((PIPED)) && [[ ${SHELLSTAR_HARNESS_PORT:-} =~ ^[1-9][0-9]{3,4}$ ]]; then HARNESS_PORT=$SHELLSTAR_HARNESS_PORT; fi
  unset SHELLSTAR_HARNESS_PORT
}
# OpenCode 1's agent takes a port. Version 2 has no word for it, stops at one, and finds a port itself.
opencode_port() {  # DIR
  (cd / && export PATH="$(whole_paths "$PATH" "$1")" && "${NET_FENCE[@]}" opencode acp --help) 2>&1 </dev/null | grep -q -- '--port'
}

# Tells the app that this script holds the pipes, with the launch's own word. Until then the person's shell files had
# them, where a "read" or another shell would take what the app sends, so the app sends nothing before this line. It
# begins on a line of its own, whatever those files printed last, and the tool never sees the word.
pipes_ready() {
  [ -n "${SHELLSTAR_PIPE_READY:-}" ] && printf '\nshellstar-ready %s\n' "$SHELLSTAR_PIPE_READY" >&4
  unset SHELLSTAR_PIPE_READY
}

# The app's BROWSER for the chat, which opens pages on this Mac beside it. The person's shell files ran after the
# app set it, and may have set a BROWSER of their own: theirs is then where every other page goes.
browser_opener() {
  if ((EMBEDDED)) && [ -n "${SHELLSTAR_BROWSER_OPENER:-}" ] && [[ $SHELLSTAR_BROWSER_OPENER != *[[:space:][:cntrl:]]* ]]; then
    if [ -n "${BROWSER:-}" ] && [ "$BROWSER" != "$SHELLSTAR_BROWSER_OPENER" ] && [[ $BROWSER != */BrowserOpen/shellstar-open.js ]]; then
      export SHELLSTAR_BROWSER_FALLBACK="$BROWSER"
    fi
    export BROWSER="$SHELLSTAR_BROWSER_OPENER"
  fi
  unset SHELLSTAR_BROWSER_OPENER
}

# The folder with Hermes Agent's shellstar-browser command, in front of PATH. The person's shell files ran after the
# app set PATH, and may have set one of their own. Hermes hands this PATH to the commands it runs for the chat.
browser_path() {
  if ((EMBEDDED)) && [[ ${SHELLSTAR_BROWSER_PATH:-} == /* && $SHELLSTAR_BROWSER_PATH != *[:[:cntrl:]]* ]]; then
    # Behind the chat's own folder stands the one of every chat's, for a conversation that goes on in a later one.
    case ":$PATH:" in
      ":$SHELLSTAR_BROWSER_PATH:"*) ;;
      *) export PATH="$SHELLSTAR_BROWSER_PATH:${SHELLSTAR_BROWSER_PATH%/*}/session${PATH:+:$PATH}" ;;
    esac
  fi
  unset SHELLSTAR_BROWSER_PATH
}

# The chat's own proxy, through which the app watches what the chat's programs send and get. The person's shell
# files ran after the app set the proxy variables, and may have set their own: the app's go back on just before the
# harness starts, and only for it (see network_proxy). Only a proxy on this Mac's loopback address is taken.
network_words() {  # → NET_PROXY NET_NO_PROXY DOOR
  # The chat's own way to its engine, where it has one. The helper reads it, and takes it from what the harness gets.
  if ((EMBEDDED)); then DOOR=${SHELLSTAR_DOOR:-}; else DOOR=""; unset SHELLSTAR_DOOR SHELLSTAR_DOOR_FOLDER SHELLSTAR_DOOR_FOR; fi
  NET_PROXY=""; NET_NO_PROXY=""
  if [[ ${SHELLSTAR_NET_PROXY:-} =~ ^http://127\.0\.0\.1:[0-9]{1,5}$ && ${SHELLSTAR_NET_NO_PROXY:-} != *[[:space:][:cntrl:]]* ]]; then
    NET_PROXY=$SHELLSTAR_NET_PROXY; NET_NO_PROXY=$SHELLSTAR_NET_NO_PROXY
  fi
  unset SHELLSTAR_NET_PROXY SHELLSTAR_NET_NO_PROXY
}

# Where the harness keeps a proxy of the person's, what is on this Mac is reached around it: the engine, a server the chat
# starts, and one a harness runs for itself. A proxy elsewhere would look for them on its own computer. The names are added
# to the person's list, never put in its place, and only when there is a proxy: with a list alone, Python's programs forget
# the proxy of System Settings. Some programs read NO_PROXY first and some no_proxy, so both have it. ::1 has no brackets,
# as Python's httpx takes such an entry for a bad address and stops; Node.js doesn't know ::1 without them.
around_proxy() {
  local name list host theirs=${NO_PROXY:-${no_proxy:-}}
  for name in NO_PROXY no_proxy; do
    list=${!name:-$theirs}
    if [[ ",${list//[[:space:]]/,}," != *",*,"* ]]; then   # "*" is every host already, and for some only by itself
      for host in localhost .localhost 127.0.0.1 0.0.0.0 ::1 $ENGINE_HERE; do
        [[ ",${list//[[:space:]]/,}," == *",$host,"* ]] || list=${list%,}${list:+,}$host
      done
    fi
    export "$name=$list"
  done
}

# OpenCode 1 searches with ripgrep: with the one on the PATH, else with one that it fetches itself, which it cannot in a
# chat that is kept off the internet or to its folder. SHELLSTAR_SEARCH is the app's word for such a chat: the folder of a
# ripgrep that this Mac has where that OpenCode does not look, which goes to the end of the PATH when there is none on it, or
# the sentence that says what is missing. The PATH is the person's own by now, which the app does not know.
search_path() {  # → PATH or SEARCH_LACKS
  local word=${SHELLSTAR_SEARCH:-}
  SEARCH_LACKS=""
  unset SHELLSTAR_SEARCH
  [ -n "$word" ] && ((EMBEDDED)) || return 0
  [ -z "$(PATH=$(whole_paths "$PATH") type -P rg)" ] || return 0
  if [[ $word == /* ]]; then
    [ ! -x "$word/rg" ] || export PATH="${PATH:+$PATH:}$word"
  elif ((PIPED)); then printf 'shellstar-note: %s\n' "$word" >&2
  else SEARCH_LACKS=$word
  fi
}

# Puts the chat's proxy into the environment the harness starts with. Run in the subshell that becomes the harness.
#
# A proxy the person's shell files set is not lost: the app says whether the chat's proxy goes on through it, and the
# chat's is used as ever, or, for one it cannot use, such as a SOCKS proxy, that the chat keeps the person's. It is told
# the address without a name and a password, which stay here. A chat with Block Internet always gets its own proxy, as the
# person's, when it runs on this Mac, would take the chat to the internet.
network_proxy() {
  local theirs=${HTTPS_PROXY:-${https_proxy:-${HTTP_PROXY:-${http_proxy:-${ALL_PROXY:-${all_proxy:-}}}}}}
  if [ -z "$NET_PROXY" ]; then [ -z "$theirs" ] || around_proxy; return 0; fi
  if [ -n "$theirs" ]; then
    theirs=$(printf '%s' "$theirs" | /usr/bin/sed -E 's#^([A-Za-z0-9+.-]+://)?[^/]*@#\1@#')
    theirs=$(printf '%s\n%s\n' "$theirs" "${NO_PROXY:-${no_proxy:-}}" |
      /usr/bin/curl -q -s --noproxy '*' --max-time 3 --data-binary @- "$NET_PROXY/upstream" 2>/dev/null)
    if [ "$theirs" = leave ] && ((!NET_BLOCKED)); then around_proxy; return 0; fi
  fi
  export HTTPS_PROXY="$NET_PROXY" HTTP_PROXY="$NET_PROXY" ALL_PROXY="$NET_PROXY"
  export https_proxy="$NET_PROXY" http_proxy="$NET_PROXY" all_proxy="$NET_PROXY"
  export NO_PROXY="$NET_NO_PROXY" no_proxy="$NET_NO_PROXY" NODE_USE_ENV_PROXY=1
}

# Takes what would send the chat past the engine out of the environment the harness starts with (CLAUDE_PROVIDERS). Run in
# the subshell that becomes the harness, whatever the engine.
engine_only() { [ "$TOOL" != claude ] || unset "${CLAUDE_PROVIDERS[@]}"; }

# What the launcher knows of a harness: its name, what follows "--" when oMLX starts it to go on with
# the newest conversation (TI_CONT) and to show its own list of earlier ones (TI_RES), and how it is
# installed. Empty means it has none. One the launcher has not heard of can only begin a new chat.
tool_info() {  # NAME → TI_NAME TI_CONT TI_RES TI_HINT TI_OPEN
  local i
  TI_NAME=$1; TI_CONT=""; TI_RES=""; TI_HINT=""; TI_OPEN=""
  for ((i=0; i<${#TOOL_IDS[@]}; i++)); do
    [ "${TOOL_IDS[i]}" = "$1" ] || continue
    TI_NAME=${TOOL_NAMES[i]}
    [ "${TOOL_CONTS[i]}" = - ] || TI_CONT=${TOOL_CONTS[i]}
    [ "${TOOL_RESS[i]}" = - ] || TI_RES=${TOOL_RESS[i]}
    [ "${TOOL_HINTS[i]}" = - ] || TI_HINT=${TOOL_HINTS[i]}
    [ "${TOOL_OPENS[i]:--}" = - ] || TI_OPEN=${TOOL_OPENS[i]}
    break
  done
}

model_info() {
  local i
  MODEL_INDEX=-1; MODEL_DETAIL=""; CAN_USE=0
  [ -n "$MODEL" ] || return 0
  MODEL_DETAIL="Unavailable"
  for ((i=0; i<${#MODEL_IDS[@]}; i++)); do
    if [ "${MODEL_IDS[i]}" = "$MODEL" ] || [ "${MODEL_ALIASES[i]}" = "$MODEL" ]; then
      MODEL_INDEX=$i; MODEL_DETAIL=${MODEL_INFOS[i]}; CAN_USE=${MODEL_OK[i]}; break
    fi
  done
  ((SERVER_UP)) || MODEL_DETAIL=$STATUS_TEXT
}

ensure_server() {  # [checked] when check_server has just asked
  [ "${1:-}" = checked ] || check_server
  # What starts a chat on oMLX, also when its server answers already. Only here is it known that the folder runs on it.
  [ "$ENGINE" != omlx ] || [ -x "$OMLX_CLI" ] || fatal "oMLX's command-line tool isn't at $OMLX_CLI" \
    "Install oMLX in /Applications, or point OMLX_CLI in $CONFIG_FILE at it."
  ((SERVER_UP)) && return 0
  # A custom endpoint is someone else's server: there is nothing here to start.
  # On pipes nobody can answer, and the Chat view has a button for it.
  if [ "$SERVER_STATE" = offline ] && [ "$ENGINE" != endpoint ] && ((!PIPED)); then
    printf '\n  %s○ %s is offline%s\n' "$WARN" "$ENGINE_NAME" "$RST"
    if ask_yn "Start it now?" y; then
      printf '  Starting %s…\n' "$ENGINE_NAME"
      "${RUNNER[@]}" start
      check_server
      ((SERVER_UP)) && return 0
    fi
  fi
  printf '\n  %s%s%s   Try again when ready.\n' "$WARN" "$STATUS_TEXT" "$RST"
  return 1
}

set_interface() {
  PL_LABEL=("Quick window" "Terminal")
  PL_INFO=("Choose here, launch in Terminal" "Use the terminal project menu")
  PL_START=0
  if [ -f "$CONFIG_DIR/interface" ] && grep -qx terminal "$CONFIG_DIR/interface"; then PL_START=1; fi
  pick_list "Settings" "When opening the app" "save" 0 || return 1
  local kind=window
  ((PL_PICK == 1)) && kind=terminal
  if "$HELPER" --interface "$kind" 2>/dev/null; then
    TOAST="${GOOD}✓${RST} Next launch: ${PL_LABEL[PL_PICK]}"
  else TOAST="Could not save your preference"; fi
}

#  Look
# ════════════════════════════════════════════════════════════════════════════

setup_theme() {
  RST="$E[0m"; BOLD="$E[1m"; NOBOLD="$E[22m"
  TXT="$E[39m"; WHITE="$E[38;5;231m"; MUT="$E[38;5;246m"; DIM2="$E[38;5;243m"; FAINT="$E[38;5;239m"
  GOOD="$E[38;5;114m"; WARN="$E[38;5;221m"; BAD="$E[38;5;203m"; SELBG="$E[48;5;236m"
  local a a2 sh
  case $THEME in
    claude) GRAD=(223 223 222 216 216 215 209 209 208 173 173 167 131); a=209; a2=216; sh=95 ;;
    ocean)  GRAD=(159 123 117 87 81 45 39 33 27 63 99); a=45; a2=117; sh=60 ;;
    mono)   GRAD=(255 254 253 252 251 250 249 248 247 246 245); a=252; a2=250; sh=238 ;;
    *)      GRAD=(215 215 209 209 203 204 204 205 205 206 170 171 135); a=209; a2=212; sh=60 ;;
  esac
  ACC="$E[38;5;${a}m"; ACC2="$E[38;5;${a2}m"; KEYC=$ACC2; SHADOW="$E[38;5;${sh}m"
  if [ -n "${NO_COLOR:-}" ]; then
    RST=""; BOLD=""; NOBOLD=""; TXT=""; WHITE=""; MUT=""; DIM2=""; FAINT=""; GOOD=""; WARN=""; BAD=""
    SELBG="$E[7m"; ACC=""; ACC2=""; KEYC=""; SHADOW=""; RST="$E[0m"
  fi
}

# The app's window is light or dark with the system, and the greys above are picked for a dark one.
# There the name is in the terminal's own text colour and the quiet parts are that colour, faint.
embedded_theme() {
  [ -n "${NO_COLOR:-}" ] && return 0
  WHITE=$TXT; MUT="$E[39m$E[2m"; DIM2=$MUT; FAINT=$MUT
}

# Gradient on the █ blocks, a darker tone on the ╔═╝ "shadow" strokes.
build_banner() {
  local i j w=${#BANNER[0]} n=${#GRAD[@]} ch col row
  BW=$w; BCELL=(); BCHAR=(); BANNER_C=()
  for ((i=0; i<${#BANNER[@]}; i++)); do
    row=${BANNER[i]}; BANNER_C[i]=""
    for ((j=0; j<w; j++)); do
      ch=${row:j:1}
      case $ch in
        "█") col="$E[38;5;${GRAD[j*n/w]}m" ;;
        " ") col="" ;;
        *)   col=$SHADOW ;;
      esac
      [ -n "${NO_COLOR:-}" ] && col=""
      BCHAR[i*w+j]=$ch
      BCELL[i*w+j]="$col$ch"
      BANNER_C[i]+="$col$ch"
    done
    BANNER_C[i]+=$RST
  done
}

# The logo "writes itself" left to right, with a bright leading edge.
animate_banner() {
  local w=$BW c i j step=3 out seg hl
  local -a pre
  for ((c=0; c<w; c+=step)); do
    out="$E[2;1H"
    for ((i=0; i<${#BANNER[@]}; i++)); do
      seg=""; hl=""
      for ((j=c; j<c+step && j<w; j++)); do seg+=${BCELL[i*w+j]}; hl+=${BCHAR[i*w+j]}; done
      out+="  ${pre[i]}${WHITE}${hl}${RST}$E[K"$'\n'
      pre[i]+=$seg
    done
    printf '%s' "$out"
    sleep 0.012
  done
}

setup_greeting() {
  local h
  h=$(date +%H); h=${h#0}
  if   ((h < 5));  then GREET="Burning the midnight oil"
  elif ((h < 12)); then GREET="Good morning"
  elif ((h < 18)); then GREET="Good afternoon"
  else GREET="Good evening"
  fi
  FIRSTNAME=$(id -F 2>/dev/null); FIRSTNAME=${FIRSTNAME%% *}
  [ -n "$FIRSTNAME" ] || FIRSTNAME=$USER
  GREET="$GREET, $FIRSTNAME"
}

# ── frame building: everything is drawn into FRAME, then printed in one go ──
# A frame taller than the window would scroll it, and a click would then land on another row than
# the one drawn there. Lines that do not fit are left out; the callers put what matters first.
emit()  { ((FLINES < ROWS)) && FRAME+="$1$E[K"$'\n'; FLINES=$((FLINES+1)); }
flush() { printf '%s' "$E[H${FRAME%$'\n'}$E[J"; }

build_keys() {  # "key|label" … → KEYLINES, wrapped to the window width
  KEYLINES=()
  local cur="" curw=0 item k l w maxw=$((COLS-4))
  for item in "$@"; do
    k=${item%%|*}; l=${item#*|}
    w=$(( ${#k} + 1 + ${#l} ))
    if ((curw > 0 && curw + 3 + w > maxw)); then KEYLINES+=("$cur"); cur=""; curw=0; fi
    if ((curw > 0)); then cur+="   "; curw=$((curw+3)); fi
    cur+="${KEYC}${k}${RST} ${MUT}${l}${RST}"; curw=$((curw+w))
  done
  [ -n "$cur" ] && KEYLINES+=("$cur")
}

subtitle_line() {
  local left=$1 right width gap
  strip_ansi "$left"; width=${#STRIPPED}
  if ((SERVER_UP)); then right="${GOOD}●${RST} ${TXT}${ENGINE_NAME}${RST}  ${MUT}·  ${SEL_NAME}${RST}"
  else right="${WARN}○ ${STATUS_TEXT}${RST}"; fi
  strip_ansi "$right"; gap=$(( COLS - 4 - width - ${#STRIPPED} ))
  if ((gap < 2)); then emit "  $left"; emit "  $right"; return; fi
  sp "$gap"; emit "  $left$SP$right"
}

header_full() {
  local i side
  emit ""
  for ((i=0; i<${#BANNER_C[@]}; i++)); do
    side=""
    if ((COLS >= BW + 2 + 6 + 18)); then
      case $i in
        2) side="      ${ACC2}${BOLD}for $(engine_tag)${RST}" ;;
        3) side="      ${MUT}project launcher${RST}" ;;
        4) side="      ${FAINT}v${VERSION}${RST}" ;;
      esac
    fi
    emit "  ${BANNER_C[i]}${side}"
  done
  emit ""
  subtitle_line "${ACC}❯${RST} ${TXT}${GREET}${RST}"
  emit ""
}

header_compact() {
  ((ROWS >= 12)) || return 0   # a window this low keeps its rows for the list
  emit ""
  subtitle_line "${ACC}❯${RST}${BOLD}* Shellstar${RST} ${ACC2}for $(engine_tag)${RST}"
  emit ""
}

heading() {
  local n=$(( ${LISTW:-$((COLS-1))} - 4 - ${#1} - 1 - 1 ))
  ((n < 0)) && n=0
  rule "$n"
  emit "    ${DIM2}$1${RST} ${FAINT}${RULE}${RST}"
}

# ════════════════════════════════════════════════════════════════════════════
#  Main menu
# ════════════════════════════════════════════════════════════════════════════

main_keys() {
  local -a keys=("↵|new")
  # What the selected folder's harness can be asked for. With no folder, the config's harness.
  resolve_tool "${IT_P[SEL]:-}"
  # The model line under the list is about that folder too, and which models can be used depends
  # on the harness. So the models are read again when the selection moves to a folder with another.
  if [ "$WANT" != "$TOOL" ] || [ "$WANT_ENGINE" != "$ENGINE" ]; then
    TOOL=$WANT; ENGINE=$WANT_ENGINE; check_server; resolve_tool "${IT_P[SEL]:-}"
  fi
  tool_info "$WANT"
  SEL_NAME=$TI_NAME; SEL_CONT=$TI_CONT; SEL_RES=$TI_RES
  [ -n "$SEL_CONT" ] && keys+=("c|continue")
  [ -n "$SEL_RES" ] && keys+=("r|resume")
  keys+=("m|model" "t|harness" "n|folder" "b|browse" ",|settings" "?|more" "q|quit")
  build_keys "${keys[@]}"
}

build_drows() {  # the list as screen rows: headings, spacers and items
  DROWS=()
  local i
  if ((NPINS > 0)); then
    DROWS+=("h:PINNED")
    for ((i=0; i<NPINS; i++)); do DROWS+=("i:$i"); done
  fi
  if ((IT_N > NPINS)); then
    ((NPINS > 0)) && DROWS+=("s:")
    DROWS+=("h:RECENT")
    for ((i=NPINS; i<IT_N; i++)); do DROWS+=("i:$i"); done
  fi
}

render_item() {  # INDEX SELECTED → ROWSTR
  local i=$1 sel=$2 p=${IT_P[$1]} num="  " pin="  " when whenc name path=""
  dname "$p"
  ((i < 9)) && num="$((i+1)) "
  ((IT_PIN[i])) && pin="★ "
  if [ -d "$p" ]; then
    ago "${IT_T[i]}"; when=$AGO; whenc=$FAINT; ((sel)) && whenc=$MUT
  elif is_offline "$p"; then when="offline"; whenc=$WARN
  else when="missing"; whenc=$BAD
  fi
  trunc_end "$DNAME" "$NW"; pad "$TRUNC" "$NW"; name=$PADDED
  if ((PW > 0)); then pretty "$p"; trunc_mid "$PRETTY" "$PW"; pad "$TRUNC" "$PW"; path="  $PADDED"; fi
  printf -v when '%8s' "$when"
  if ((sel)); then
    ROWSTR="  ${SELBG}${ACC}▌ ${KEYC}${num}${ACC}${pin}${BOLD}${WHITE}${name}${NOBOLD}${MUT}${path}  ${whenc}${when} ${RST}"
  else
    local namec=$TXT
    [ -d "$p" ] || namec=$FAINT
    ROWSTR="    ${FAINT}${num}${ACC}${pin}${namec}${name}${DIM2}${path}  ${whenc}${when} ${RST}"
  fi
}

detail_for() {  # INDEX → DETAILSTR (cached; git and chat counts cost a few ms)
  local i=$1 p=${IT_P[$1]} s="" br n budget
  if [ "${DCACHE_P[i]}" = "$p" ]; then DETAILSTR=${DCACHE[i]}; return; fi
  if [ ! -d "$p" ]; then
    if is_offline "$p"; then s="   ${WARN}offline${RST} ${MUT}— that drive isn't connected${RST}"
    else s="   ${BAD}missing${RST} ${MUT}— press ${KEYC}x${MUT} to drop it from the list${RST}"; fi
  else
    # The helper asks git, as the window does: a repository can name programs for git to run as it looks for changes
    # (core.fsmonitor), and nobody has said yet that this folder is to be trusted. It gives up on a slow one.
    if [ -e "$p/.git" ] && IFS=$'\t' read -r br n < <("$HELPER" --git "$p" 2>/dev/null) && [ -n "$br" ]; then
      s+="   ${FAINT}git${RST} ${ACC2}${br}${RST}"
      # Without a count git was not asked, or had not answered in time.
      if [[ $n =~ ^[1-9][0-9]*$ ]]; then s+=" ${WARN}±${n}${RST}"; elif [ "$n" = 0 ]; then s+=" ${GOOD}✓${RST}"; fi
    fi
    # The instructions file and the saved conversations are Claude Code's. Another harness keeps its own.
    resolve_tool "$p"
    if [ "$WANT" = claude ]; then
      if [ -f "$p/CLAUDE.md" ] || [ -f "$p/.claude/CLAUDE.md" ]; then s+="   ${FAINT}◆${RST} ${MUT}CLAUDE.md${RST}"; fi
      chat_info "$p"
      if ((CHATS)); then
        ago "$CHAT_T"
        if ((CHATS == 1)); then s+="   ${FAINT}↺${RST} ${MUT}1 chat · $AGO${RST}"
        else s+="   ${FAINT}↺${RST} ${MUT}$CHATS chats · last $AGO${RST}"; fi
      else
        s+="   ${FAINT}↺ no chats yet${RST}"
      fi
    fi
  fi
  strip_ansi "$s"
  budget=$(( COLS - 1 - 4 - ${#STRIPPED} ))
  pretty "$p"; trunc_mid "$PRETTY" "$budget"
  DETAILSTR="  ${ACC}›${RST} ${TXT}${TRUNC}${RST}${s}"
  DCACHE[i]=$DETAILSTR; DCACHE_P[i]=$p
}

draw_menu() {
  term_size; NOW=$(date +%s)
  FRAME=""; FLINES=0; ROWMAP=()
  build_drows
  main_keys
  local footer_h=$(( 5 + ${#KEYLINES[@]} )) need=${#DROWS[@]} avail i r nd selrow=0 end
  ((need == 0)) && need=3
  ((need > 6)) && need=6
  if ((COLS >= 100 && ROWS >= 36 && ROWS >= 10 + need + footer_h + 1)); then header_full; else header_compact; fi
  avail=$(( ROWS - 1 - FLINES - footer_h )); ((avail < 1)) && avail=1

  if ((IT_N == 0)); then
    emit "    ${TXT}No projects yet.${RST}"
    emit ""
    pretty "${ROOTS[0]}"
    emit "    ${KEYC}n${RST} Choose folder    ${KEYC}+${RST} New project"
  else
    # column widths
    NW=10
    for ((i=0; i<IT_N; i++)); do dname "${IT_P[i]}"; ((${#DNAME} > NW)) && NW=${#DNAME}; done
    ((NW > 28)) && NW=28
    PW=$(( COLS - 1 - 21 - NW ))
    ((PW > 50)) && PW=50
    if ((PW < 12)); then PW=0; ((NW > COLS - 20)) && NW=$(( COLS - 20 )); ((NW < 4)) && NW=4; fi
    LISTW=$(( 21 + NW + PW )); ((PW == 0)) && LISTW=$(( 19 + NW ))
    # scroll so the selection stays visible
    nd=${#DROWS[@]}
    for ((r=0; r<nd; r++)); do [ "${DROWS[r]}" = "i:$SEL" ] && { selrow=$r; break; }; done
    if ((nd <= avail)); then TOP=0
    else
      ((selrow < TOP)) && TOP=$selrow
      ((selrow >= TOP + avail)) && TOP=$(( selrow - avail + 1 ))
      if ((TOP > 0)) && [[ ${DROWS[TOP-1]} == h:* ]] && ((selrow < TOP + avail - 1)); then TOP=$((TOP-1)); fi
      ((TOP > nd - avail)) && TOP=$(( nd - avail ))
      ((TOP < 0)) && TOP=0
    fi
    end=$(( TOP + avail )); ((end > nd)) && end=$nd
    for ((r=TOP; r<end; r++)); do
      case ${DROWS[r]} in
        h:*) heading "${DROWS[r]#h:}" ;;
        s:)  emit "" ;;
        i:*) i=${DROWS[r]#i:}
             render_item "$i" $(( i == SEL ))
             ROWMAP[FLINES+1]=$i
             emit "$ROWSTR" ;;
      esac
    done
  fi

  emit ""
  if ((IT_N)); then
    detail_for "$SEL"; emit "$DETAILSTR"
    resolve_model "${IT_P[SEL]}"
    local detail="${MODEL_DETAIL:-Choose on first launch}" room
    trunc_end "$detail" "$((COLS-6))"; detail=$TRUNC
    room=$(( COLS - 12 - ${#detail} ))
    if ((room >= 16)); then
      trunc_mid "${MODEL:-Choose model}" "$room"
      emit "  ${ACC}M${RST} ${BOLD}${TRUNC}${RST}   ${MUT}${detail}${RST}"
    else
      trunc_mid "${MODEL:-Choose model}" "$((COLS-6))"; emit "  ${ACC}M${RST} ${TRUNC}"; emit "    ${MUT}${detail}${RST}"
    fi
  else emit ""; fi
  if [ -n "$TOAST" ]; then emit "  $TOAST"; else emit ""; fi
  for ((i=0; i<${#KEYLINES[@]}; i++)); do emit "  ${KEYLINES[i]}"; done
  flush
}

# ════════════════════════════════════════════════════════════════════════════
#  Terminal modes & input
# ════════════════════════════════════════════════════════════════════════════

mouse_on()  { [ "$MOUSE" = 1 ] && printf '%s[?1000h%s[?1006h' "$E" "$E"; }
mouse_off() { printf '%s[?1000l%s[?1006l' "$E" "$E"; }

ui_enter() {  # full-screen menu mode
  if ((IN_ALT == 0)); then tput smcup 2>/dev/null; IN_ALT=1; fi
  stty -echo -icanon 2>/dev/null
  # Ctrl+Z here would hand a hidden cursor, mouse reporting and the other screen to the shell behind us.
  stty susp undef dsusp undef 2>/dev/null
  tput civis 2>/dev/null
  printf '%s[?7l' "$E"   # no wrapping: a line that is too long is cut, it does not push the frame up
  mouse_on
  UI_ON=1
}

ui_input() {  # still full-screen, but typing works normally
  mouse_off
  printf '%s[?7h' "$E"
  [ -n "$STTY_SAVED" ] && stty "$STTY_SAVED" 2>/dev/null
  tput cnorm 2>/dev/null
  UI_ON=0
}

ui_leave() {  # back to the normal terminal
  ui_input
  if ((IN_ALT)); then tput rmcup 2>/dev/null; IN_ALT=0; fi
}

cleanup() {
  trap '' HUP INT QUIT TERM   # once is enough: a second signal must not cut this short
  ui_leave
  # In the app's window the title is the second line of the chat's row. A tool that ran has set its
  # own, and that one stays. A chat that never started has none, so its row says that instead.
  if ((!EMBEDDED)); then set_title ""; elif ((RUN_STAMP == 0)); then set_title "Could not start"; fi
  # A session cut off by a closed window or a kill still counts, by the same rule as any other.
  record_run 1
  drop_stand_in
}

quit() {
  ui_leave
  printf '\n  %s❯%s See you, %s.\n\n' "$ACC" "$RST" "$FIRSTNAME"
  exit 0
}

# In the app's window there is no menu to say goodbye from. Ctrl+C before the tool runs gives the chat up.
on_int() { ((EMBEDDED)) && exit 130; quit; }

# One key → KEY: UP DOWN LEFT RIGHT HOME END PGUP PGDN DEL ENTER BACKSPACE TAB
# ESC MOUSE (MB/MX/MY/MEV set) TIMEOUT, or the character itself.
EOF_COUNT=0
read_key() {  # Bash 3.2 may leave line buffering on outside the full-screen menu.
  if ((UI_ON)); then
    read_key_raw "$@"
  else
    stty -echo -icanon 2>/dev/null
    read_key_raw "$@"
    [ -n "$STTY_SAVED" ] && stty "$STTY_SAVED" 2>/dev/null
  fi
}

read_key_raw() {  # [timeout seconds]
  local k k2 k3 k4 rc seq ch t0=$SECONDS
  KEY=""
  if [ -n "${1:-}" ]; then IFS= read -rsn1 -t "$1" k; rc=$?; else IFS= read -rsn1 k; rc=$?; fi
  if ((rc != 0)); then
    # A real timeout takes ~$1 seconds; an instant failure means stdin is gone.
    if [ -z "${1:-}" ] || (( SECONDS - t0 < 1 )); then
      EOF_COUNT=$((EOF_COUNT+1)); ((EOF_COUNT > 3)) && exit 0
    else
      EOF_COUNT=0
    fi
    KEY=TIMEOUT; return
  fi
  EOF_COUNT=0
  case $k in
    $'\e')
      IFS= read -rsn1 -t 1 k2
      case $k2 in
        '['|'O')
          IFS= read -rsn1 -t 1 k3
          case $k3 in
            A) KEY=UP ;; B) KEY=DOWN ;; C) KEY=RIGHT ;; D) KEY=LEFT ;; H) KEY=HOME ;; F) KEY=END ;;
            '<')  # SGR mouse: ESC [ < b ; x ; y M|m
              seq=""
              while IFS= read -rsn1 -t 1 ch; do seq+=$ch; case $ch in M|m) break ;; esac; done
              MEV=${seq: -1}; seq=${seq%?}
              MB=${seq%%;*}; seq=${seq#*;}; MX=${seq%%;*}; MY=${seq#*;}
              KEY=MOUSE
              # MY indexes the row map. Anything but three numbers is not a report (pasted text, a cut-off sequence).
              case "$MB|$MX|$MY" in *[!0-9\|]*|\|*|*\|\|*|*\|) KEY=ESCSEQ ;; esac ;;
            M)    # old X10 mouse: ESC [ M b x y (each byte + 32)
              IFS= read -rsn1 -t 1 k4; MB=$(( $(printf '%d' "'$k4") - 32 ))
              IFS= read -rsn1 -t 1 k4; MX=$(( $(printf '%d' "'$k4") - 32 ))
              IFS= read -rsn1 -t 1 k4; MY=$(( $(printf '%d' "'$k4") - 32 ))
              MEV=M; ((MB == 3)) && MEV=m
              KEY=MOUSE; ((MB < 0 || MX < 1 || MY < 1)) && KEY=ESCSEQ ;;
            [0-9])
              seq=$k3
              while IFS= read -rsn1 -t 1 ch; do seq+=$ch; case $ch in '~'|[A-Za-z]) break ;; esac; done
              case $seq in
                3~) KEY=DEL ;; 5~) KEY=PGUP ;; 6~) KEY=PGDN ;; 1~|7~) KEY=HOME ;; 4~|8~) KEY=END ;;
                *A) KEY=UP ;; *B) KEY=DOWN ;; *C) KEY=RIGHT ;; *D) KEY=LEFT ;;
                *) KEY=ESCSEQ ;;
              esac ;;
            *) KEY=ESCSEQ ;;
          esac ;;
        *) KEY=ESC ;;
      esac ;;
    '') KEY=ENTER ;;
    $'\x7f'|$'\b') KEY=BACKSPACE ;;
    $'\t') KEY=TAB ;;
    *) KEY=$k ;;
  esac
}

# After text that is about to go: the window closes, or the menu draws over it. In the app's window
# the text stays where it is, above the app's own bar, and there is nothing to wait for.
any_key() {  # WHAT THE KEY DOES, e.g. "to close"
  ((EMBEDDED)) && return 0
  printf '\n  %spress any key %s%s' "$FAINT" "$1" "$RST"; read_key
}

ask_yn() {  # QUESTION DEFAULT(y|n) → 0 for yes
  local hint="y/N"
  # On pipes nobody can answer, and what comes in there is the harness's: the answer is no.
  if ((PIPED)); then printf '  %s no\n' "$1"; return 1; fi
  [ "$2" = y ] && hint="Y/n"
  printf '  %s %s[%s]%s ' "$1" "$FAINT" "$hint" "$RST"
  while :; do
    read_key
    case $KEY in
      y|Y) printf 'yes\n'; return 0 ;;
      n|N|ESC) printf 'no\n'; return 1 ;;
      ENTER) if [ "$2" = y ]; then printf 'yes\n'; return 0; else printf 'no\n'; return 1; fi ;;
    esac
  done
}

# ════════════════════════════════════════════════════════════════════════════
#  Pickers & prompts
# ════════════════════════════════════════════════════════════════════════════

# A list to choose from. In: PL_LABEL[] PL_INFO[] PL_START, args TITLE SUBTITLE ACTION FILTERABLE.
# Out: PL_PICK (index). Returns 1 when cancelled.
pick_list() {
  local title=$1 sub=$2 act=${3:-open} filterable=${4:-0}
  local filter="" lf="" sel=${PL_START:-0} top=0 i n r end avail lw iw lastsize="" redraw=1 label info
  local -a vis low
  local all
  all=$(printf '%s\n' "${PL_LABEL[@]}" | tr '[:upper:]' '[:lower:]')
  i=0
  while IFS= read -r label; do low[i]=$label; i=$((i+1)); done <<< "$all"

  while :; do
    vis=()
    for ((i=0; i<${#PL_LABEL[@]}; i++)); do
      if [ -z "$lf" ] || [[ ${low[i]} == *"$lf"* ]]; then vis+=("$i"); fi
    done
    n=${#vis[@]}
    ((sel >= n)) && sel=$((n-1)); ((sel < 0)) && sel=0

    if ((redraw)); then
      term_size; FRAME=""; FLINES=0; PROWMAP=()
      header_compact
      emit "  ${BOLD}${WHITE}${title}${RST}  ${MUT}${sub}${RST}"
      if ((filterable)); then
        if [ -n "$filter" ]; then emit "  ${FAINT}filter ›${RST} ${TXT}${filter}${ACC}▏${RST}"
        else emit "  ${FAINT}filter › type to narrow the list${RST}"; fi
      fi
      emit ""
      if ((filterable)); then build_keys "↑↓|move" "⏎|$act" "type|filter" "⌫|erase" "esc|back"
      else build_keys "↑↓|move" "⏎|$act" "esc|back"; fi
      avail=$(( ROWS - 1 - FLINES - 1 - ${#KEYLINES[@]} )); ((avail < 1)) && avail=1
      ((sel < top)) && top=$sel
      ((sel >= top + avail)) && top=$(( sel - avail + 1 ))
      ((top > n - avail)) && top=$(( n - avail )); ((top < 0)) && top=0
      lw=8
      for ((r=0; r<n; r++)); do i=${vis[r]}; ((${#PL_LABEL[i]} > lw)) && lw=${#PL_LABEL[i]}; done
      ((lw > 40)) && lw=40
      ((lw > COLS - 12)) && lw=$(( COLS - 12 ))
      iw=$(( COLS - 1 - 4 - lw - 2 - 1 )); ((iw > 56)) && iw=56; ((iw < 0)) && iw=0
      end=$(( top + avail )); ((end > n)) && end=$n
      if ((n == 0)); then emit "    ${MUT}Nothing matches “${filter}”.${RST}"; fi
      for ((r=top; r<end; r++)); do
        i=${vis[r]}
        trunc_end "${PL_LABEL[i]}" "$lw"; pad "$TRUNC" "$lw"; label=$PADDED
        trunc_end "${PL_INFO[i]}" "$iw"; pad "$TRUNC" "$iw"; info=$PADDED
        PROWMAP[FLINES+1]=$r
        if ((r == sel)); then emit "  ${SELBG}${ACC}▌ ${BOLD}${WHITE}${label}${NOBOLD}  ${MUT}${info} ${RST}"
        else emit "    ${TXT}${label}  ${DIM2}${info}${RST}"; fi
      done
      emit ""
      for ((i=0; i<${#KEYLINES[@]}; i++)); do emit "  ${KEYLINES[i]}"; done
      flush
      redraw=0
    fi

    read_key 2
    redraw=1
    case $KEY in
      TIMEOUT)
        term_size; [ "$lastsize" = "$COLS:$ROWS" ] && redraw=0; lastsize="$COLS:$ROWS" ;;
      UP)   if ((sel > 0)); then sel=$((sel-1)); else sel=$((n-1)); fi ;;
      DOWN) if ((sel < n-1)); then sel=$((sel+1)); else sel=0; fi ;;
      PGUP) sel=$((sel-avail)) ;;
      PGDN) sel=$((sel+avail)); ((sel >= n)) && sel=$((n-1)) ;;
      HOME) sel=0 ;;
      END)  sel=$((n-1)) ;;
      ENTER|RIGHT|TAB) if ((n)); then PL_PICK=${vis[sel]}; return 0; fi ;;
      ESC|LEFT) return 1 ;;
      BACKSPACE|DEL) filter=${filter%?}; lf=$(printf '%s' "$filter" | tr '[:upper:]' '[:lower:]'); sel=0 ;;
      MOUSE)
        if [ "$MEV" = M ]; then
          case $MB in
            64) ((sel > 0)) && sel=$((sel-1)) ;;
            65) ((sel < n-1)) && sel=$((sel+1)) ;;
            0)  r=${PROWMAP[MY]}
                if [ -n "$r" ]; then
                  if ((r == sel)); then PL_PICK=${vis[sel]}; return 0; fi
                  sel=$r
                fi ;;
          esac
        fi ;;
      ESCSEQ) ;;
      *)
        if ((filterable)) && ((${#KEY} == 1)); then
          filter+=$KEY; lf=$(printf '%s' "$filter" | tr '[:upper:]' '[:lower:]'); sel=0
        else
          case $KEY in
            q|Q) return 1 ;;
            k) ((sel > 0)) && sel=$((sel-1)) ;;
            j) ((sel < n-1)) && sel=$((sel+1)) ;;
            [1-9]) if ((KEY <= n)); then PL_PICK=${vis[KEY-1]}; return 0; fi ;;
          esac
        fi ;;
    esac
  done
}

prompt_screen() {  # TITLE TEXT
  term_size; FRAME=""; FLINES=0
  header_compact
  emit "  ${BOLD}${WHITE}$1${RST}"
  emit "  ${MUT}$2${RST}"
  emit ""
  printf '%s' "$E[H$E[2J${FRAME}"
  ui_input
}

# readline prompt: colours wrapped in \001 \002 so it knows they take no space
RL_ARROW=$'\001'"$E[38;5;209m"$'\002''›'$'\001'"$E[0m"$'\002'

prompt_path() {  # → CLEANED; returns 1 when cancelled
  local input
  prompt_screen "Open a folder" "Type a path (Tab completes), or drag a folder from Finder onto this window. Empty line = back."
  read -e -r -p "  $RL_ARROW " input
  clean_path "$input"
  if [ -z "$CLEANED" ]; then ui_enter; return 1; fi
  if [ ! -d "$CLEANED" ]; then
    pretty "$CLEANED"
    printf '\n  %s%s%s doesn'"'"'t exist.\n' "$TXT" "$PRETTY" "$RST"
    if ask_yn "Create it?" n && mkdir -p "$CLEANED"; then return 0; fi
    ui_enter; return 1
  fi
  return 0
}

pick_finder() {  # → PICKED
  local start=${ROOTS[0]} res
  [ -d "$start" ] || start=$HOME
  res=$(osascript - "$start" 2>/dev/null <<'OSA'
on run argv
  try
    set startDir to (POSIX file (item 1 of argv)) as alias
    set chosen to choose folder with prompt "Pick a project folder" default location startDir
  on error number n
    if n is -128 then return ""
    set chosen to choose folder with prompt "Pick a project folder"
  end try
  return POSIX path of chosen
end run
OSA
  )
  [ -n "$res" ] || return 1
  [ "$res" != "/" ] && res=${res%/}
  PICKED=$res
}

browse() {  # → PICKED
  local root line t p count=0 where
  local -a dirs
  PL_LABEL=(); PL_INFO=(); PL_VAL=(); PL_START=0
  NOW=$(date +%s)
  # every non-hidden folder in the project roots, newest first
  while IFS= read -r line; do
    t=${line%%$'\t'*}; p=${line#*$'\t'}; p=${p%/}
    dname "$p"; ago "$t"; pretty "${p%/*}"
    PL_LABEL+=("$DNAME"); PL_VAL+=("$p")
    if ((${#ROOTS[@]} > 1)); then PL_INFO+=("$AGO  ·  $PRETTY"); else PL_INFO+=("$AGO"); fi
    count=$((count+1))
  done < <(for root in "${ROOTS[@]}"; do
             # One line per folder. A name with a line break in it would read as two folders, and
             # Claude Code is not started in a folder with control characters anyway.
             dirs=()
             for p in "$root"/*/; do [[ $p != *[[:cntrl:]]* ]] && dirs+=("$p"); done
             ((${#dirs[@]})) && stat -f '%m%t%N' "${dirs[@]}" 2>/dev/null
           done | sort -rn)
  where=""
  for root in "${ROOTS[@]}"; do pretty "$root"; where="${where:+$where, }$PRETTY"; done
  if ((count == 0)); then TOAST="${WARN}No folders in ${where}${RST} ${MUT}— set PROJECT_ROOTS in the config${RST}"; return 1; fi
  pick_list "Browse" "$count folders in $where, newest first" "launch" 1 || return 1
  PICKED=${PL_VAL[PL_PICK]}
}

new_project() {  # → PICKED
  local root=${ROOTS[0]} name dir
  if ((${#ROOTS[@]} > 1)); then
    PL_LABEL=(); PL_INFO=(); PL_START=0
    for root in "${ROOTS[@]}"; do pretty "$root"; PL_LABEL+=("$PRETTY"); PL_INFO+=(""); done
    pick_list "New project" "where should it live?" "choose" 0 || return 1
    root=${ROOTS[PL_PICK]}
  fi
  pretty "$root"
  prompt_screen "New project" "Creates a folder in $PRETTY and starts a chat in it. Empty line = back."
  read -e -r -p "  name $RL_ARROW " name
  name=${name#"${name%%[! ]*}"}; name=${name%"${name##*[! ]}"}
  if [ -z "$name" ]; then ui_enter; return 1; fi
  case $name in */*|.|..) TOAST="${BAD}A project name can't contain “/”${RST}"; ui_enter; return 1 ;; esac
  dir="$root/$name"
  if [ -e "$dir" ]; then
    printf '\n  %s%s/%s%s already exists.\n' "$TXT" "$PRETTY" "$name" "$RST"
    if ask_yn "Open it?" y; then PICKED=$dir; return 0; fi
    ui_enter; return 1
  fi
  if ! mkdir -p "$dir"; then TOAST="${BAD}Couldn't create $dir${RST}"; ui_enter; return 1; fi
  if [ -n "$HAS_GIT" ] && ask_yn "Start a git repository in it?" y; then git -C "$dir" init -q; fi
  PICKED=$dir
}

pick_model() {
  local path=$1 i cur=0 id info
  if [ -z "$path" ]; then TOAST="Choose a project first"; return 1; fi
  # Which models can be used depends on the folder's harness, so the list is read for that one.
  if [ "${2:-}" != cached ]; then resolve_tool "$path"; TOOL=$WANT; ENGINE=$WANT_ENGINE; check_server; fi
  if ((SERVER_UP == 0)); then TOAST="${WARN}$STATUS_TEXT${RST}"; return 1; fi
  resolve_model "$path"
  PL_LABEL=(); PL_INFO=()
  for ((i=0; i<${#MODEL_IDS[@]}; i++)); do
    id=${MODEL_IDS[i]}; info=${MODEL_INFOS[i]}
    if ((i == MODEL_INDEX)); then info="✓  $info"; cur=$i; fi
    PL_LABEL+=("$id"); PL_INFO+=("$info")
  done
  dname "$path"; PL_START=$cur
  pick_list "Model" "for $DNAME" "use" 0 || return 1
  if [ "${MODEL_OK[PL_PICK]}" != 1 ]; then TOAST="${WARN}${MODEL_ISSUE:-${MODEL_INFOS[PL_PICK]}}${RST}"; return 1; fi
  MODEL=${MODEL_IDS[PL_PICK]}
  if ! "$HELPER" --assign "$path" "$MODEL" 2>/dev/null; then TOAST="Cannot save project model"; return 1; fi
  SAVED_PATHS=("$path" "${SAVED_PATHS[@]}"); SAVED_IDS=("$MODEL" "${SAVED_IDS[@]}")
  model_info
  TOAST="${GOOD}✓${RST} Saved for $DNAME"
}

# The harness for one folder. The engine's launcher says which ones it finds. One that is not installed
# is listed with how it is installed, and cannot be chosen.
pick_tool() {  # PATH
  local path=$1 name disp state i=0 cur=0
  local -a ok=()
  if [ -z "$path" ]; then TOAST="Choose a project first"; return 1; fi
  resolve_tool "$path"
  ENGINE=$WANT_ENGINE; set_runner
  TOAST="${MUT}Asking ${ENGINE_NAME} which harnesses are installed…${RST}"; draw_menu; TOAST=""
  PL_LABEL=(); PL_INFO=(); PL_VAL=()
  while IFS='|' read -r name disp state; do
    [ -n "$name" ] || continue
    case $name in claude_desktop|codex_app|dsh) continue ;; esac   # desktop apps, not a chat in a folder
    tool_info "$name"
    PL_LABEL+=("$disp"); PL_VAL+=("$name")
    if [ "$state" = installed ]; then
      ok+=(1)
      if [ "$name" = "$WANT" ]; then PL_INFO+=("$name  ✓ current"); cur=$i; else PL_INFO+=("$name"); fi
    elif [[ $state == "unavailable: "* ]]; then
      # The app's helper names a harness it cannot set up for the engine, and says why.
      ok+=(2); PL_INFO+=("not available · ${state#unavailable: }")
    else
      ok+=(0); PL_INFO+=("not installed${TI_HINT:+ · $TI_HINT}")
    fi
    i=$((i+1))
  # On oMLX, omlx-cli lists the harnesses it has an integration for, and the app's helper those it starts itself.
  done < <({ "${RUNNER[@]}" launch list; [ "$ENGINE" != omlx ] || "$HELPER" --run omlx launch list; } 2>/dev/null |
           sed -n -E 's/^ +([a-z][a-z0-9_]*) +(.*) \((installed|not installed|unavailable: [^()]*)\)$/\1|\2|\3/p')
  if ((i == 0)); then TOAST="${WARN}${ENGINE_NAME} listed no harnesses${RST}"; return 1; fi
  dname "$path"; PL_START=$cur
  pick_list "Harness" "for $DNAME · what starts in the folder on ${ENGINE_NAME}" "use" 0 || return 1
  name=${PL_VAL[PL_PICK]}
  if [ "${ok[PL_PICK]}" = 2 ]; then
    TOAST="${WARN}${PL_INFO[PL_PICK]#not available · }${RST}"
    return 1
  fi
  if [ "${ok[PL_PICK]}" != 1 ]; then
    tool_info "$name"
    TOAST="${WARN}${PL_LABEL[PL_PICK]} is not installed.${RST}${TI_HINT:+ ${MUT}Install: ${TXT}${TI_HINT}${RST}}"
    return 1
  fi
  if ! "$HELPER" --harness "$path" "$name" 2>/dev/null; then TOAST="Cannot save the project's harness"; return 1; fi
  USES_PATHS=("$path" "${USES_PATHS[@]}"); USES_IDS=("$name" "${USES_IDS[@]}")
  DCACHE=(); DCACHE_P=()
  TOAST="${GOOD}✓${RST} ${MUT}${PL_LABEL[PL_PICK]} for ${TXT}${DNAME}${RST}"
}

show_help() {
  term_size; FRAME=""; FLINES=0
  local roomy=0
  ((ROWS >= 30)) && roomy=1   # in a standard 24-row window the keys come first and the extras go
  ((roomy)) && header_compact
  hk() { pad "$1" 13; emit "    ${KEYC}${PADDED}${RST}${MUT}$2${RST}"; }
  emit "  ${BOLD}${WHITE}Keys${RST}"
  hk "⏎  1–9"   "start in the selected / numbered folder  (or click a row twice)"
  hk "c"        "continue there, as the harness's own --continue does"
  hk "r"        "resume: choose one of the older conversations"
  hk "s"        "plain shell in that folder — type exit to come back here"
  hk "o  e"     "show in Finder · open in your editor"
  hk "n"        "pick a folder in Finder"
  hk "p"        "type a path — or drag a folder from Finder onto this window"
  hk "b"        "browse your project folders (type to filter)"
  hk "+"        "new project folder, optionally with git init"
  hk "f  x  u"  "pin to the top · remove from the list · undo"
  hk "m  t"     "model · harness for this project"
  hk ",  g"      "default interface · open the quick window now"
  hk "q"        "quit"
  emit ""
  emit "  ${BOLD}${WHITE}Files${RST}"
  pretty "$CONFIG_FILE"
  if ((17 + ${#PRETTY} + 40 <= COLS)); then hk "settings" "$PRETTY  (theme, project folders, window size…)"
  else hk "settings" "$PRETTY"; fi
  pretty "$RECENTS_FILE"; hk "history"  "$PRETTY"
  emit ""
  emit "  ${BOLD}${WHITE}From a shell${RST}"
  hk "<folder>" "Shellstar.command ~/Sites/my-app   starts right away"
  hk "--last"   "Shellstar.command --last          reopens the newest folder"
  if ((roomy)); then
    emit ""
    emit "  ${FAINT}Tip: to close the window when you quit, set “When the shell exits” in${RST}"
    emit "  ${FAINT}Terminal › Settings › Profiles › Shell.${RST}"
  fi
  ((FLINES + 1 < ROWS)) && emit ""
  emit "  ${FAINT}press any key${RST}"
  flush
  read_key
}

# ════════════════════════════════════════════════════════════════════════════
#  Sessions
# ════════════════════════════════════════════════════════════════════════════

launch_card() {  # DIR MODE NOTE [SESSION]
  local m mode=$2 modeword name path fits=1 extra
  term_size; FRAME=""; FLINES=0
  dname "$1"; pretty "$1"; name=$DNAME; path=$PRETTY
  m="${MODEL} · ${MODEL_DETAIL}"
  case $mode in
    continue) modeword="continuing the last chat" ;;
    resume)   if [ -n "${4:-}" ]; then modeword="resuming the selected chat"; else modeword="choose a chat to resume"; fi ;;
    *)        modeword="new chat" ;;
  esac
  if ((EMBEDDED)); then
    # In the app's window the card is the top of the chat. The window says whose it is, and it is as
    # narrow as it was made: the path gives way first, then the model gets a line of its own.
    emit ""
    trunc_end "$name" $(( COLS - 5 )); name=$TRUNC
    trunc_mid "$path" $(( COLS - 8 - ${#name} )); path=$TRUNC
    (( ${#RUN_NAME} + ${#m} + ${#modeword} + 15 <= COLS )) || fits=0
  else
    emit "  ${ACC}❯${RST}${BOLD}* Shellstar${RST}"
    emit ""
  fi
  emit "  ${ACC}❯${RST} ${BOLD}${WHITE}${name}${RST}${path:+   ${DIM2}${path}${RST}}"
  if ((fits)); then emit "    ${MUT}${RUN_NAME}  ${FAINT}·${MUT}  ${m}  ${FAINT}·${MUT}  ${modeword}${RST}"
  else
    trunc_end "${RUN_NAME}  ·  ${modeword}" $(( COLS - 5 )); emit "    ${MUT}${TRUNC}${RST}"
    trunc_end "$m" $(( COLS - 5 )); emit "    ${MUT}${TRUNC}${RST}"
  fi
  # The folder's own launch options, so that a chat that starts unlike the others says why.
  if (( ${#PRE_WORDS[@]} + ${#POST_WORDS[@]} )); then
    extra="${PRE_WORDS[*]}"; extra="${extra:+$extra }${POST_WORDS[*]}"
    trunc_end "with ${extra}" $(( COLS - 5 )); emit "    ${MUT}${TRUNC}${RST}"
  fi
  [ -n "$3" ] && emit "    ${WARN}$3${RST}"
  rule $(( COLS - 5 )); emit "  ${FAINT}${RULE}${RST}"
  # In Terminal the card has the window to itself. In the app's window what is above it stays: the
  # question about oMLX, or an earlier chat.
  if ((EMBEDDED)); then printf '%s\n' "${FRAME%$'\n'}"; else printf '%s%s\n' "$E[H$E[2J" "${FRAME%$'\n'}"; fi
}

# The recent list follows what was really used. A launch counts when the tool ended normally or
# stayed up for MIN_SESSION seconds, however it ended: Ctrl+C, an error, a closed window. One that
# ends sooner with an error never started — oMLX refused it, or the tool is not installed — and
# leaves the list as it was. Time is the only thing that tells the two apart: oMLX replaces itself
# with the tool, so both report through one exit status. Its checks give up after 3 + 5 seconds.
record_run() {  # EXITCODE, for the launch noted in RUN_DIR
  local dir=$RUN_DIR
  [ -n "$dir" ] || return 0
  RUN_DIR=""
  (( $1 == 0 || SECONDS - RUN_T0 >= MIN_SESSION )) || return 0
  "$HELPER" --record "$dir" "$RUN_STAMP" "$MAX_RECENTS"
}

start_session() {  # DIR [new|continue|resume] [validated window selection] [session id to resume]
  local dir=$1 mode=${2:-new} note="" kept="" rc t0 preferred=${3:-} session=${4:-}
  local -a args words
  if [ ! -d "$dir" ] || [[ $dir != /* || $dir == *[[:cntrl:]]* ]]; then TOAST="Can't open that folder"; return 1; fi
  # The model list is read for the harness that will run: the app's word, else the folder's own.
  resolve_tool "$dir"; ENGINE=$WANT_ENGINE
  if [ -n "$NATIVE_TOOL" ]; then TOOL=$NATIVE_TOOL; else TOOL=$WANT; fi
  ui_leave
  check_server
  # The window may have chosen another harness for the folder since the menu last looked, or another
  # engine. Which engine a folder has is known only now, from what the helper has just said. Only that
  # one has to be there: the folder's chats run as well while the engine of new projects is off.
  resolve_tool "$dir"
  [ -z "$NATIVE_TOOL" ] || WANT=$NATIVE_TOOL
  if [ "$WANT_ENGINE" != "$ENGINE" ] || [ "$WANT" != "$TOOL" ]; then TOOL=$WANT; ENGINE=$WANT_ENGINE; check_server; fi
  if ! ensure_server checked; then
    any_key "to go back"
    return 1
  fi
  tool_info "$TOOL"; RUN_NAME=$TI_NAME; RUN_CONT=$TI_CONT; RUN_RES=$TI_RES; RUN_OPEN=$TI_OPEN
  resolve_model "$dir"
  if [ -n "$preferred" ]; then MODEL=$preferred; model_info; fi
  if ((CAN_USE == 0)); then
    if ((EMBEDDED)); then
      # The app starts a chat only with a model it has just seen as available, so this one went away
      # in between. The window is where another is chosen: a picker here would save a choice that the
      # window, with this chat open under the old name, does not show.
      printf '\n  %s%s is unavailable%s   %s\n' "$WARN" "${MODEL:-The model}" "$RST" \
        "${MODEL_ISSUE:-Choose another model for this project, then start the chat again.}"
      return 1
    fi
    ui_enter
    if ! pick_model "$dir" cached; then ui_leave; return 1; fi
    ui_leave
  fi
  # Block Internet is a sandbox that only the app's window starts chats in: here a chat has the whole internet, and
  # starts only if that is all right. The app hands over none that is to be blocked.
  if ((ASKS_BLOCK && !EMBEDDED)); then
    printf '\n  %sBlock Internet in New Chats is on, and it holds only for chats in the Shellstar window.%s\n' "$WARN" "$RST"
    ask_yn "Start this chat here, with the whole internet?" n || return 1
  elif ((!EMBEDDED)); then
    if [ "$mode" = new ]; then kept=$("$HELPER" --offline "$dir" 2>/dev/null) || kept=""
    else kept=$("$HELPER" --offline "$TOOL" "$session" "$dir" 2>/dev/null) || kept=""; fi
    case $kept:$mode in
      # A project may have it so for its own new chats, or have sites blocked for them.
      offline:new)
        printf '\n  %sThis project keeps its new chats off the internet or off some sites, and that holds only for chats in the Shellstar window.%s\n' "$WARN" "$RST"
        ask_yn "Start this chat here, with the whole internet?" n || return 1 ;;
      # So does an earlier chat that ran with it, whatever Settings says of new ones.
      offline:*)
        printf '\n  %sBlock Internet is on for this chat, and it holds only for chats in the Shellstar window.%s\n' "$WARN" "$RST"
        ask_yn "Go on with it here, with the whole internet?" n || return 1 ;;
      # The Keychain has it from another build, or from another program. macOS would ask at every start whether it may be read, so nobody has it ask.
      unread:*)
        printf '\n  %sShellstar can’t read in the Keychain which chats you keep off the internet, as another copy of it or another program wrote that. This one has the whole internet.%s\n' "$WARN" "$RST" ;;
    esac
  fi
  # Here every chat goes to its project's engine. Where that is another computer, or the cloud, an earlier chat that has not been
  # there takes its whole conversation along.
  if ((!EMBEDDED)) && [ "$mode" != new ]; then
    away=$("$HELPER" --away "$TOOL" "$session" "$dir" "$ENGINE" "$MODEL" 2>/dev/null) || away=""
    if [ -n "$away" ]; then
      printf '\n  %s%s is not this Mac, and as far as Shellstar knows this chat has not run there.%s\n' "$WARN" "$away" "$RST"
      ask_yn "Go on there? The whole conversation goes along." n || return 1
      "$HELPER" --went "$TOOL" "$session" "$dir" "$ENGINE" "$MODEL" "$away" 2>/dev/null || true
    fi
  fi
  # So is Keep to This Folder. The helper knows it of the folder's repository, as the window does.
  # An earlier chat may have it of its own.
  if ((!EMBEDDED)) && [ "$(if [ "$mode" = new ]; then "$HELPER" --kept "$dir"; else "$HELPER" --kept "$dir" "$TOOL" "$session"; fi 2>/dev/null)" = kept ]; then
    printf '\n  %sKeep to This Folder is on for this chat, and it holds only for chats in the Shellstar window.%s\n' "$WARN" "$RST"
    ask_yn "Start this chat here, where it can change whatever you can?" n || return 1
  fi
  while :; do
    note=$SEARCH_LACKS
    ((ASKS_QUIET && !EMBEDDED)) && note="Skip Statistics and Updates is only for chats in the Shellstar window. This one starts without it."
    # A harness that has no such way begins a new chat, and says so.
    if [ "$mode" = continue ] && [ -z "$RUN_CONT" ]; then note="${note:+$note }$RUN_NAME cannot continue a chat from here. This is a new one."; mode=new; fi
    [ "$mode" = resume ] || session=""
    # One chat is opened by its id, in the harness's own words for that. Without an id, resume opens the harness's own list.
    if [ "$mode" = resume ] && [ -n "$session" ] && [ -z "$RUN_OPEN" ]; then note="${note:+$note }$RUN_NAME cannot open one earlier chat from here. This is a new chat."; mode=new; session=""; fi
    if [ "$mode" = resume ] && [ -z "$session" ] && [ -z "$RUN_RES" ]; then note="${note:+$note }$RUN_NAME has no list of earlier chats to open from here. This is a new chat."; mode=new; fi
    dname "$dir"; ((EMBEDDED)) || set_title "❯ $DNAME"   # the chat's row in the app names the folder already
    launch_words "$dir" "$TOOL"
    launch_card "$dir" "$mode" "${note:-$MODELS_NOTE}" "$session"
    MODELS_NOTE=""
    args=(launch "$TOOL" --model "$MODEL")
    ((${#PRE_WORDS[@]})) && args+=("${PRE_WORDS[@]}")
    # Claude Code keeps room for a reply of its own default size, which a small context window does not
    # have, and then refuses with "Prompt is too long". oMLX sets no limit, so a reply here may take a
    # quarter of the window, at most 32,000 tokens, unless the person set one. The helper does the same
    # on the other engines.
    RUN_OUT=""
    if [ "$ENGINE" = omlx ] && [ "$TOOL" = claude ] && [ -z "${CLAUDE_CODE_MAX_OUTPUT_TOKENS:-}" ] && ((MODEL_INDEX >= 0)) \
       && [[ ${MODEL_LIMITS[MODEL_INDEX]} =~ ^[0-9]+$ ]]; then
      RUN_OUT=$(( MODEL_LIMITS[MODEL_INDEX] / 4 )); ((RUN_OUT > 32000)) && RUN_OUT=32000; ((RUN_OUT < 1024)) && RUN_OUT=1024
    fi
    RUN_AT=""
    if [ "$ENGINE" = omlx ] && [ "$TOOL" = vibe ] && ((MODEL_INDEX >= 0)); then RUN_AT=$(vibe_at "${MODEL_LIMITS[MODEL_INDEX]}"); fi
    RUN_AGENTS=""
    if [ "$ENGINE" = omlx ] && [ "$TOOL" = claude ] && [ -z "${CLAUDE_CODE_WORKFLOW_MAX_CONCURRENT_AGENTS:-}" ]; then RUN_AGENTS=$(agents_at_once); fi
    # What follows "--" goes to the harness as it is: first the launcher's own words for going on
    # with a conversation, then the app's for the browser, its hooks, Quiet and the Chat view's mode, then the folder's.
    words=()
    case $mode in
      continue) read -r -a words <<< "$RUN_CONT" ;;
      resume)   if [ -z "$session" ]; then read -r -a words <<< "$RUN_RES"
                else
                  # The id stands after the words that open one chat, or in the last of them when it ends in "=".
                  read -r -a words <<< "$RUN_OPEN"
                  if ((${#words[@]})) && [[ ${words[${#words[@]}-1]} == *= ]]; then words[${#words[@]}-1]+=$session; else words+=("$session"); fi
                fi ;;
    esac
    # An ACP agent, or Pi in its RPC mode, on pipes gets of the folder's words only those it takes.
    ((${#PIPE_WORDS[@]})) && acp_folder_words "$TOOL"
    acp_asks "$TOOL"
    if [ "$TOOL" = codex ] && ((!PIPED && (NET_BLOCKED || ${#STAND_WRAP[@]}))) && codex_shares "$dir"; then words+=(--no-daemon); fi
    SHARES_UNSAID=0
    if [ "$TOOL" = opencode ] && ((!PIPED)); then
      opencode_shares "$dir"
      # Version 2's screen has no --agent either: a chat that moves there goes on with the conversation's own.
      case $? in 0) words+=(--standalone); MOVE_WORDS=() ;; 2) ((NET_BLOCKED || ${#STAND_WRAP[@]})) && SHARES_UNSAID=1 ;; esac
    fi
    if [ "$TOOL" = opencode ] && [ "${PIPE_WORDS[0]:-}" = acp ] && [ -n "$HARNESS_PORT" ] && opencode_port "$dir"; then
      words+=(--port "$HARNESS_PORT")
    fi
    ((${#BROWSER_WORDS[@]})) && words+=("${BROWSER_WORDS[@]}")
    ((${#HOOK_WORDS[@]})) && words+=("${HOOK_WORDS[@]}")
    ((${#QUIET_WORDS[@]})) && words+=("${QUIET_WORDS[@]}")
    ((${#INSTRUCTION_WORDS[@]})) && words+=("${INSTRUCTION_WORDS[@]}")
    ((${#MOVE_WORDS[@]})) && words+=("${MOVE_WORDS[@]}")
    ((${#POST_WORDS[@]})) && words+=("${POST_WORDS[@]}")
    # Last, and only once: a chat started again from the menu here is another conversation.
    ((${#FIRST_WORDS[@]})) && [ "$mode" = new ] && words+=("${FIRST_WORDS[@]}")
    FIRST_WORDS=()
    # A chat on pipes: the harness's words for that go first, since Codex's app-server is a command of its own.
    if ((${#PIPE_WORDS[@]})); then
      if ((${#words[@]})); then words=("${PIPE_WORDS[@]}" "${words[@]}"); else words=("${PIPE_WORDS[@]}"); fi
    fi
    ((${#words[@]})) && args+=(-- "${words[@]}")
    session=""  # Resuming again from the end-of-session menu opens the harness's own list.
    set_launcher "$TOOL"
    RUN_STAMP=$(date +%s); RUN_T0=$SECONDS; t0=$RUN_T0; RUN_DIR=$dir
    ((EMBEDDED)) && embedded_chat "$dir" "${args[@]}"   # ends the script with the tool
    stand_in "$TOOL" || { TOAST="Could not prepare the start. Nothing was started."; return 1; }
    # Ctrl+C and Ctrl+\ belong to the tool. The launcher stays, and shows its menu when the tool is gone.
    trap ':' INT QUIT
    ( cd "$dir" && { [ -z "$RUN_OUT" ] || export CLAUDE_CODE_MAX_OUTPUT_TOKENS=$RUN_OUT; } &&
      { [ -z "$RUN_AT" ] || export VIBE_AUTO_COMPACT_THRESHOLD=$RUN_AT; } &&
      { [ -z "$RUN_AGENTS" ] || export CLAUDE_CODE_WORKFLOW_MAX_CONCURRENT_AGENTS=$RUN_AGENTS; } && network_proxy &&
      engine_only && clear_of_project "$dir" && exec "${LAUNCHER[@]}" "${args[@]}" )
    rc=$?
    drop_stand_in
    trap on_int INT; trap 'exit 131' QUIT
    set_title "$APP_TITLE"
    record_run "$rc" || printf '  Could not save history.\n'
    AGAIN=""
    after_session "$dir" "$rc" $(( SECONDS - t0 ))
    [ -n "$AGAIN" ] || break
    mode=$AGAIN
    if ! ensure_server; then
      any_key "to go back"
      return 1
    fi
    model_info
    if ((CAN_USE == 0)); then TOAST="Model unavailable. Press M to choose another."; return 1; fi
  done
}

# A chat in the app's window ends with the tool. The tool's exit status is the script's, 128 + the
# signal's number when a signal ended it, and the app shows what can be done next.
#
# The app ends a chat by closing its terminal, which sends HUP to this script alone, and by sending
# TERM to the process group. bash acts on a signal only when it is not waiting for a command in the
# foreground, so here the tool runs beside the script, and `wait`, which a signal does end, watches it.
# A command started that way gets no keyboard, and has Ctrl+C and Ctrl+\ switched off for good.
# `<&0` gives the keyboard back. The switches only another program can undo, and zsh is on every
# Mac: it puts both back, enters the folder and becomes the tool. What the tool finds is what it
# finds in Terminal, but for `_`, which zsh sets to the command as most shells do.
#
# With Block Internet the tool starts under its sandbox, zsh and all. A chat that is to be kept off the internet and
# cannot be is not started without it: it says so and ends as one that could not start.
#
# A chat on pipes gets the pipes the app gave the script, which main put aside as 3 and 4, and nothing else of them.
embedded_chat() {  # DIR ARGS… — does not return
  local rc
  if ((NET_UNFENCED)); then
    printf '\n  %sBlock Internet is on, and this Mac has no sandbox-exec to keep the chat off the internet. Nothing was started.%s\n' "$WARN" "$RST"
    exit 78
  fi
  if ((FENCE_FAILED)); then
    printf '\n  %sThis chat could not be kept to its folder. Nothing was started.%s\n' "$WARN" "$RST"
    exit 78
  fi
  if ((SHARES_UNSAID)); then
    printf '\n  %sOpenCode did not say which version it is. Version 2 may run commands outside this chat’s sandbox. Nothing was started.%s\n' "$WARN" "$RST"
    exit 78
  fi
  if ! stand_in "$TOOL"; then
    printf '\n  %sThe chat could not be set up as it is to start. Nothing was started.%s\n' "$WARN" "$RST"
    exit 78
  fi
  trap '' INT QUIT   # the tool's, and not a reason to stop waiting for it
  TOOL_RUNS=1
  if ((PIPED)); then embedded_tool "$@" <&3 >&4 3<&- 4>&- &
  else embedded_tool "$@" <&0 &
  fi
  wait $! 2>/dev/null   # bash would report a tool that a signal ended as an error in this file
  rc=$?
  TOOL_RUNS=0
  record_run "$rc" || printf '  Could not save history.\n'
  exit "$rc"
}

# From how many tokens on Mistral Vibe compacts a conversation by itself, for a window of this size: a quarter of it stays free, or 60,000 tokens
# where that is less, as the app's recipe has it on the other engines (Recipe.vibeCompacts). oMLX tells Vibe the window alone, and Vibe would compact
# at 256,000 at most, and at half of a small window. Nothing where the window isn't known, is too small for Vibe, or the person has a figure of their own.
vibe_at() {  # WINDOW
  [ -z "${VIBE_AUTO_COMPACT_THRESHOLD:-}" ] && [[ $1 =~ ^[0-9]+$ ]] && (($1 >= 13334)) || return 0
  local at=$(($1 - ($1 + 3) / 4)); (($1 - 60000 > at)) && at=$(($1 - 60000)); printf '%s' "$at"
}

# How many agents of a Claude Code workflow work at once on this Mac's engine, by its memory: the helper's steps for the
# other engines (EngineRun.agents).
agents_at_once() {
  local memory; memory=$(( $(sysctl -n hw.memsize 2>/dev/null || echo 0) / 1073741824 ))
  if ((memory <= 32)); then echo 1; elif ((memory <= 64)); then echo 2; else echo 4; fi
}

# Runs beside the script, in a subshell of its own, and becomes the tool.
embedded_tool() {  # DIR ARGS…
  [ -z "$RUN_OUT" ] || export CLAUDE_CODE_MAX_OUTPUT_TOKENS=$RUN_OUT
  [ -z "${RUN_AT:-}" ] || export VIBE_AUTO_COMPACT_THRESHOLD=$RUN_AT
  [ -z "${RUN_AGENTS:-}" ] || export CLAUDE_CODE_WORKFLOW_MAX_CONCURRENT_AGENTS=$RUN_AGENTS
  # The engine runs outside the chat's sandbox, and would send a cloud model's prompts out all the same. The helper refuses
  # such a model when it is told, and tells the harness nothing of it. oMLX has none.
  if ((NET_BLOCKED)) && ! runs_omlx; then export SHELLSTAR_FENCED=1; fi
  network_proxy
  engine_only
  clear_of_project "$1"
  exec "${NET_FENCE[@]}" /bin/zsh -fc 'trap - INT QUIT; cd "$1" && shift && exec "$@"' zsh "$1" "${LAUNCHER[@]}" "${@:2}"
}

# A chat in the Chat view gets the folder's own words for the harness (Launch Options) only where they mean there what
# they mean in its terminal. Goose's and OpenCode's agents and Codex's app-server are commands of their own with a few
# options, and Mistral Vibe's and Hermes Agent's agents take none. Claude Code, Copilot CLI, Qwen Code, Oh My Pi and Pi
# are their terminal programs, which take all but two kinds. The words that would make them something else: a prompt, a
# conversation to go on with, another mode, and for Pi its help, version, list of models or export. And those that have
# tools run without asking, whatever the composer says: what may run is the Chat view's to ask, in the mode shown there.
# Rules for a tool of the person's choice, as Claude Code's --allowedTools, stay.
#
# A word that does not begin with "-" goes with the option before it; Claude Code's options may take many. The words left
# out go to the app on standard error after "shellstar-left-out:", for the Chat view to say (AcpEngine.leftOutMark).
# "NAME=" in a list takes a value. Goose's agent has no word for the folder's instructions either (its terminal's
# --system): they go in GOOSE_MOIM_MESSAGE_TEXT, which its Top Of Mind extension gives the model with every message,
# after any text of the person's there.
acp_folder_words() {  # TOOL → POST_WORDS, INSTRUCTION_WORDS, GOOSE_MOIM_MESSAGE_TEXT
  ((PIPED)) || return 0
  if [ "$1" = goose ] && ((${#INSTRUCTION_WORDS[@]})); then
    local said="" each
    for each in "${INSTRUCTION_WORDS[@]}"; do [[ $each == --system=* ]] && said+=${said:+$'\n\n'}${each#--system=}; done
    INSTRUCTION_WORDS=()
    [ -n "$said" ] && export GOOSE_MOIM_MESSAGE_TEXT="${GOOSE_MOIM_MESSAGE_TEXT:+$GOOSE_MOIM_MESSAGE_TEXT$'\n\n'}$said"
  fi
  ((${#POST_WORDS[@]})) || return 0
  local only="" never="" word name fate takes i=0 n=${#POST_WORDS[@]}
  local kept=() left=() many=0
  case $1 in
    claude)      many=1
                 never=" --dangerously-skip-permissions --permission-mode= --permission-prompt-tool= -c --continue -r= --resume= --session-id= --input-format= --output-format= " ;;
    codex)       only=" -c= --config= --enable= --disable= " ;;
    goose)       only=" --with-builtin= --enable-scheduler " ;;
    opencode)    only=" --pure --print-logs --log-level= " ;;
    vibe|hermes) only=" " ;;
    copilot)     never=" -p= --prompt= -i= --interactive= --resume= --continue --acp --stdio --output-format= --yolo --allow-all --allow-all-tools --allow-all-paths --allow-all-urls --autopilot --mode= " ;;
    qwen)        never=" -p= --prompt= -i= --prompt-interactive= -c --continue -r= --resume= --acp --experimental-acp -o= --output-format= --input-format= -y --yolo --approval-mode= " ;;
    omp)         never=" --mode= -p --print -r= --resume= -c --continue --session= --approval-mode= --yolo --auto-approve " ;;
    pi)          never=" --mode= -p --print -r --resume -c --continue --session= --session-id= --fork= --no-session --export= --list-models -h --help -v --version " ;;
    *) return 0 ;;
  esac
  while ((i < n)); do
    word=${POST_WORDS[i]}; i=$((i + 1))
    if [[ $word != -* ]]; then if ((many)); then kept+=("$word"); else left+=("$word"); fi; continue; fi
    name=${word%%=*}
    case "${only:-$never}" in
      *" $name= "*) fate=listed; takes=1 ;;
      *" $name "*)  fate=listed; takes=0 ;;
      *)            fate=other; takes=1 ;;
    esac
    # Listed in "only" it stays, listed in "never" it goes; any other option the other way round.
    if [ -n "$only" ]; then [ $fate = listed ] && fate=keep || fate=leave
    else [ $fate = listed ] && fate=leave || fate=keep; fi
    if [ $fate = keep ]; then kept+=("$word"); else left+=("$word"); fi
    if ((takes)) && [[ $word != *=* ]] && ((i < n)) && [[ ${POST_WORDS[i]} != -* ]]; then
      if [ $fate = keep ]; then kept+=("${POST_WORDS[i]}"); else left+=("${POST_WORDS[i]}"); fi
      i=$((i + 1))
    fi
  done
  if ((${#kept[@]})); then POST_WORDS=("${kept[@]}"); else POST_WORDS=(); fi
  ((${#left[@]})) && printf 'shellstar-left-out: %s\n' "${left[*]}" >&2
  return 0
}

# The Chat view's modes are the app's to keep. A variable from the person's shell files, or from where Shellstar was
# opened, that has an ACP agent run its tools without asking whatever mode the chat puts it in goes for the chat:
# Copilot CLI's COPILOT_ALLOW_ALL and Hermes Agent's HERMES_YOLO_MODE approve every tool, and Mistral Vibe's
# bypass_tool_permissions, set false here, also wins over its config files. Never Ask is each agent's own mode.
acp_asks() {  # TOOL
  ((PIPED)) || return 0
  case $1 in
    copilot) unset COPILOT_ALLOW_ALL ;;
    hermes) unset HERMES_YOLO_MODE ;;
    vibe) export VIBE_BYPASS_TOOL_PERMISSIONS=false ;;
  esac
  return 0
}

# omlx-cli starts the harness, and nothing else: whether LAUNCHER ends in it, alone or after the helper's --asks.
runs_omlx() { [ "$ENGINE" = omlx ] && [ "${LAUNCHER[${#LAUNCHER[@]}-1]}" = "$OMLX_CLI" ]; }

# The entries of a list such as PATH that are whole paths. An empty entry, "." or "bin" is the folder a program happens
# to be in. With DIR those in it are left out as well.
whole_paths() {  # LIST [DIR]
  local IFS=: entry kept=""
  set -f
  for entry in $1; do
    [[ $entry == /* ]] || continue
    [ -z "${2:-}" ] || [[ $entry/ != "${2%/}"/* ]] || continue
    kept+=${kept:+:}$entry
  done
  set +f
  printf '%s' "$kept"
}

# omlx-cli is a shell script that ends in "python3 -m omlx.cli", and it starts in the project, as the harness it becomes
# has to. Python then takes modules from the project first: an omlx, a json.py or an argparse.py there would run before
# the harness asks whether to trust the folder, and an honest one would break the chat. PYTHONSAFEPATH keeps the folder
# out. PYTHONPATH and PATH may name it as well, with an entry that is not a whole path: omlx-cli gets those without.
# The harness gets the person's own back from its stand-in (oMLX itself takes PYTHONPATH from every harness).
# The app's helper takes whole paths alone from the PATH by itself, and gets the stand-in in front when there is one.
clear_of_project() {  # DIR — in the subshell that becomes omlx-cli or the helper
  local kept
  if ! runs_omlx; then [ -z "$STAND_IN" ] || export PATH="$STAND_IN:$PATH"; return 0; fi
  kept=$(whole_paths "$PATH")
  export PYTHONSAFEPATH=1 PATH="${STAND_IN:+$STAND_IN:}${kept:-/usr/bin:/bin:/usr/sbin:/sbin}"
  [ -n "${PYTHONPATH:-}" ] || return 0
  kept=$(whole_paths "$PYTHONPATH" "$1")
  if [ -n "$kept" ]; then export PYTHONPATH=$kept; else unset PYTHONPATH; fi
}

# The harness's stand-in: a folder with a program of the harness's name, first on the PATH of whoever starts the harness
# by that name: omlx-cli, the app's helper on another engine, or `ollama launch` after it. It puts back what
# clear_of_project changed, takes its own folder off the PATH, so that nothing the harness runs meets it, and becomes the
# harness's program, in the same process.
#
# To start the harness under or with something, fill these before stand_in is called. Any engine then has a stand-in, and
# without them only oMLX has one. A word may hold anything but a NUL byte.
#   STAND_WRAP  the command the harness runs under, which must end by becoming the words after it, for example
#               (/usr/bin/sandbox-exec -f FILE /bin/zsh -fc '…; exec "$@"' zsh). Only the harness is under it: omlx-cli and
#               the helper, which write the harness's settings in the home folder, are not. It runs each time the harness
#               is called, for its version too, so it should be quick, and write to standard error alone: standard output
#               may be the chat's pipe. Status 78 says that nothing was started.
#   STAND_SETS  the harness's own variables, as NAME=value, after all that omlx-cli or the helper gave it; a NAME alone is
#               taken away. STAND_WRAP gets them too. omlx-cli and the helper do not.
# With NET_FENCE set the harness is in a sandbox already, and a second one fails: a profile in STAND_WRAP has to block the
# internet itself then, with NET_FENCE empty and NET_BLOCKED left at 1.
#
# stand_in returns 1 when the harness is to have one of these and cannot. Nothing may be started then. The folder is called
# shellstar-start.*, for a profile to shut, and is there from before the tool runs until it is over or the script ends
# (drop_stand_in). A file for the harness's start may be put in it once stand_in has made it.
#
# The stand-in also starts what omlx-cli has no word for: on oMLX, Mistral Vibe and Hermes Agent are their terminal
# programs, `vibe` and `hermes chat --tui`, and the app's Chat view speaks with their ACP agents. A chat on pipes asks for
# those with the word "acp" (the app's AcpHarness.words), which omlx-cli gives the program last, with what it set up for the
# terminal program (Vibe's variables, Hermes Agent's config.yaml). Called any other way, as for its version, the stand-in is
# the program itself. The helper starts Vibe's agent by its own name, so that one has a stand-in as well. Vibe's other program,
# which ends what was left at work before the agent opens a conversation again, is asked for with "app-server" (VibeLeft.words).
stand_in() {  # TOOL → STAND_IN
  local dir safe lines asked=0
  STAND_IN=""
  ((${#STAND_WRAP[@]} + ${#STAND_SETS[@]})) && asked=1
  runs_omlx || ((asked)) || return 0
  safe=$(whole_paths "$PATH")
  # omlx-cli also finds Claude Code where its own installer once put it, off the PATH. A harness that is not there has no
  # stand-in, and who starts it says so. One that is to run under something says it itself, so that none is found elsewhere.
  ((asked)) || [ -n "$(PATH=$safe type -P "$1")" ] || { [ "$1" = claude ] && [ -x "$HOME/.claude/local/claude" ]; } || return 0
  dir=$(mktemp -d "${TMPDIR:-/tmp}/shellstar-start.XXXXXX") || return $asked
  STAND_IN=$dir
  lines=('#!/bin/zsh -f' 'here=${0:h}; name=${0:t}; path=(${path:#$here}); program=$(whence -p $name)')
  [ "$1" != claude ] || lines+=('program=${program:-$HOME/.claude/local/claude}')
  lines+=('[[ -x $program ]] || { print -ru2 -- "$name is not installed."; exit 127 }' 'run=("$program" "$@")')
  if ((PIPED)) && { [ "${PIPE_WORDS[0]:-}" = acp ] || [ "$1 ${PIPE_WORDS[0]:-}" = "vibe app-server" ]; }; then
    case $1 in
      vibe) lines+=('[[ $name != vibe || ${@[-1]:-} != (acp|app-server) ]] || run=("$(whence -p vibe-${@[-1]} || echo vibe-${@[-1]})")') ;;
      hermes) lines+=('[[ ${@[-1]:-} != acp ]] || run=("$program" acp)') ;;
    esac
  fi
  lines+=('PATH=$(<$here/.path)'
          'if [[ -e $here/.safepath ]]; then export PYTHONSAFEPATH=$(<$here/.safepath); else unset PYTHONSAFEPATH; fi')
  if ((${#STAND_SETS[@]})); then
    lines+=('sets=("${(@0)$(<$here/.sets)}") && (($#sets > 1)) || exit 78'
            'for one in "${(@)sets[1,-2]}"; do if [[ $one == *=* ]]; then export "$one"; else unset "$one"; fi; done')
  fi
  if ((${#STAND_WRAP[@]})); then
    lines+=('wrap=("${(@0)$(<$here/.wrap)}") && (($#wrap > 1)) || exit 78' 'exec "${(@)wrap[1,-2]}" "${run[@]}"')
  else
    lines+=('exec -a ${run[1]:t} "${run[@]}"')
  fi
  if ! { printf '%s' "$PATH" > "$dir/.path" &&
         { [ -z "${PYTHONSAFEPATH+set}" ] || printf '%s' "$PYTHONSAFEPATH" > "$dir/.safepath"; } &&
         { ((${#STAND_SETS[@]} == 0)) || printf '%s\0' "${STAND_SETS[@]}" > "$dir/.sets"; } &&
         { ((${#STAND_WRAP[@]} == 0)) || printf '%s\0' "${STAND_WRAP[@]}" > "$dir/.wrap"; } &&
         printf '%s\n' "${lines[@]}" > "$dir/$1" && chmod 700 "$dir/$1" &&
         { [ "$1" != vibe ] || { cp -p "$dir/$1" "$dir/vibe-acp" && cp -p "$dir/$1" "$dir/vibe-app-server"; }; }; }; then
    drop_stand_in
    return $asked
  fi
}
drop_stand_in() {
  [[ $STAND_IN == */shellstar-start.* ]] && rm -rf -- "$STAND_IN"
  STAND_IN=""
}

# The tool gets the signal the script got, and a second and a half to finish. The app, which closes a chat, sends SIGTERM
# after the first second and ends everything after the second one: the tool has time for both signals, and the script to
# clear up before that. Then the tool is killed: the script does not wait for one that will not go, or leave it behind.
# The looks get rarer, as on a busy Mac each costs time of its own.
stop_tool() {  # SIGNAL
  local pid=$! n
  ((TOOL_RUNS)) && [ -n "$pid" ] || return 0
  trap ':' HUP TERM   # the app may send both: the first one decides
  exec 2>/dev/null    # bash would report the tool's end as an error in this file
  kill -s "$1" "$pid"
  for n in .1 .1 .1 .1 .1 .25 .25 .25 .25; do kill -0 "$pid" || return 0; sleep $n; done
  kill -s KILL "$pid"
}

after_session() {  # DIR EXITCODE SECONDS
  local dir=$1 rc=$2 head n
  fmt_dur "$3"; dname "$dir"; term_size
  head="session ended · $DUR · $DNAME"
  n=$(( COLS - 10 - ${#head} )); ((n < 3)) && n=3; rule "$n"
  printf '\n  %s──%s %s❯%s %s%s%s %s%s%s\n' "$FAINT" "$RST" "$ACC" "$RST" "$MUT" "$head" "$RST" "$FAINT" "$RULE" "$RST"
  ((rc != 0)) && printf '  %s%s exited with code %s%s\n' "$WARN" "$RUN_NAME" "$rc" "$RST"
  local -a keys=("⏎|back to launcher" "a|again")
  [ -n "$RUN_CONT" ] && keys+=("c|continue chat")
  [ -n "$RUN_RES" ] && keys+=("r|resume")
  build_keys "${keys[@]}" "s|shell here" "o|finder" "e|editor" "q|quit"
  for ((n=0; n<${#KEYLINES[@]}; n++)); do printf '  %s\n' "${KEYLINES[n]}"; done
  while :; do
    read_key
    case $KEY in
      ENTER|ESC|LEFT|b|B) return 0 ;;
      a|A) AGAIN=new; return ;;
      c|C) if [ -n "$RUN_CONT" ]; then AGAIN=continue; return; fi ;;
      r|R) if [ -n "$RUN_RES" ]; then AGAIN=resume; return; fi ;;
      s|S) open_shell "$dir"; return 0 ;;
      o|O) open "$dir" ;;
      e|E) open_editor "$dir"; strip_ansi "$TOAST"; printf '  %s\n' "$STRIPPED"; TOAST="" ;;
      q|Q) quit ;;
    esac
  done
}

open_shell() {  # DIR
  local dir=$1
  ui_leave
  dname "$dir"; pretty "$dir"
  set_title "$DNAME — shell"
  printf '\n  %s❯%s Shell in %s%s%s — type %sexit%s to go back to the launcher.\n\n' \
    "$ACC" "$RST" "$BOLD" "$PRETTY" "$RST" "$KEYC" "$RST"
  trap ':' INT QUIT
  ( cd "$dir" && exec "${SHELL:-/bin/zsh}" -l )
  trap on_int INT; trap 'exit 131' QUIT
  set_title "$APP_TITLE"
}

# Back to the quick window. Without -n: the app quits when it hands a launch to Terminal, but it may
# have been opened again since, and then `open` brings that copy forward instead of starting a second.
open_app() { open "$APP_DIR" --args --window; }

back_to_menu() {  # [PATH to select]
  build_items
  [ -n "${1:-}" ] && select_path "$1"
  check_server
  ui_enter
}

# ════════════════════════════════════════════════════════════════════════════
#  Main loop
# ════════════════════════════════════════════════════════════════════════════

menu_loop() {  # [PATH to select first]
  local dirty=1 polls=0 lastsize="" p i
  build_items
  [ -n "${1:-}" ] && select_path "$1"
  ui_enter
  term_size; lastsize="$COLS:$ROWS"
  if ((FIRST_DRAW)); then
    FIRST_DRAW=0
    printf '%s' "$E[H$E[2J"
    if [ "$ANIMATE" = 1 ] && [ -z "${NO_COLOR:-}" ] && ((COLS >= 100 && ROWS >= 36)); then animate_banner; fi
  fi
  while :; do
    ((dirty)) && draw_menu
    dirty=1
    read_key 2
    [ "$KEY" != TIMEOUT ] && [ "$KEY" != MOUSE ] && TOAST=""
    p=""; ((IT_N)) && p=${IT_P[SEL]}
    case $KEY in
      TIMEOUT)
        dirty=0
        term_size
        if [ "$lastsize" != "$COLS:$ROWS" ]; then lastsize="$COLS:$ROWS"; DCACHE=(); DCACHE_P=(); dirty=1; fi
        polls=$((polls+1))
        if ((polls % 3 == 0)); then
          check_server; dirty=1
        fi ;;
      UP|k)   if ((SEL > 0)); then SEL=$((SEL-1)); elif ((IT_N)); then SEL=$((IT_N-1)); fi ;;
      DOWN|j) if ((SEL < IT_N-1)); then SEL=$((SEL+1)); else SEL=0; fi ;;
      HOME|PGUP) SEL=0 ;;
      END|PGDN)  ((IT_N)) && SEL=$((IT_N-1)) ;;
      MOUSE)
        dirty=0
        if [ "$MEV" = M ]; then
          case $MB in
            64) ((SEL > 0)) && SEL=$((SEL-1)); dirty=1 ;;
            65) ((SEL < IT_N-1)) && SEL=$((SEL+1)); dirty=1 ;;
            0)  i=${ROWMAP[MY]}
                if [ -n "$i" ]; then
                  if ((i == SEL)); then start_session "$p" new; back_to_menu "$p"
                  else SEL=$i; fi
                  dirty=1
                fi ;;
          esac
        fi ;;
      ENTER|RIGHT|l)
        if ((IT_N)); then start_session "$p" new; back_to_menu "$p"
        else TOAST="${MUT}Nothing here yet — ${KEYC}n${MUT} picks a folder in Finder, ${KEYC}b${MUT} browses your projects${RST}"; fi ;;
      [1-9])
        if ((KEY <= IT_N)); then SEL=$((KEY-1)); p=${IT_P[SEL]}; start_session "$p" new; back_to_menu "$p"; fi ;;
      c|C) if ((IT_N)); then
             if [ -n "$SEL_CONT" ]; then start_session "$p" continue; back_to_menu "$p"
             else TOAST="${MUT}${SEL_NAME} cannot continue a chat from here${RST}"; fi
           fi ;;
      r|R) if ((IT_N)); then
             if [ -n "$SEL_RES" ]; then start_session "$p" resume; back_to_menu "$p"
             else TOAST="${MUT}${SEL_NAME} has no list of earlier chats to open from here${RST}"; fi
           fi ;;
      s|S) ((IT_N)) && [ -d "$p" ] && { open_shell "$p"; back_to_menu "$p"; } ;;
      o|O) if ((IT_N)) && [ -d "$p" ]; then open "$p"; dname "$p"; TOAST="${MUT}Showing ${TXT}${DNAME}${MUT} in Finder${RST}"; fi ;;
      e|E) ((IT_N)) && [ -d "$p" ] && open_editor "$p" ;;
      f|F|'*') toggle_pin ;;
      x|X|DEL|BACKSPACE) remove_item ;;
      u|U) undo_remove ;;
      n|N)
        TOAST="${MUT}Finder is asking for a folder…${RST}"; draw_menu; TOAST=""
        if pick_finder; then start_session "$PICKED" new; back_to_menu "$PICKED"; fi ;;
      p|P|/)
        if prompt_path; then start_session "$CLEANED" new; back_to_menu "$CLEANED"; fi ;;
      b|B)
        if browse; then start_session "$PICKED" new; back_to_menu "$PICKED"; fi ;;
      +|=|a|A)
        if new_project; then start_session "$PICKED" new; back_to_menu "$PICKED"; fi ;;
      m|M) pick_model "$p" ;;
      ,) set_interface ;;
      g|G) if open_app; then quit; else TOAST="Could not open window"; fi ;;
      t|T) pick_tool "$p" ;;
      '?'|h|H) show_help ;;
      q|Q|ESC) quit ;;
      *) dirty=0 ;;
    esac
  done
}

usage() { sed -n '3,15p' "$0" | sed -E 's/^# ?//'; }

fatal() {
  ui_leave
  printf '\n  %s✗%s %s\n  %s%s%s\n' "$BAD" "$RST" "$1" "$MUT" "$2" "$RST"
  any_key "to close"
  ((EMBEDDED)) && exit 78
  exit 1
}

resize_window() {
  ((EMBEDDED)) && return 0   # the app's window is the app's to size
  [ -n "$WINDOW_SIZE" ] || return 0
  case ${TERM_PROGRAM:-} in Apple_Terminal|iTerm.app) ;; *) return 0 ;; esac
  local c=${WINDOW_SIZE%x*} r=${WINDOW_SIZE#*x}
  case "$c$r" in ''|*[!0-9]*) return 0 ;; esac
  term_size
  if ((COLS < c || ROWS < r)); then
    ((COLS > c)) && c=$COLS
    ((ROWS > r)) && r=$ROWS
    printf '%s[8;%d;%dt' "$E" "$r" "$c"
    sleep 0.1
  fi
}

# The app's hand-off: --native <new|continue|resume> <folder> <model> <harness> [session]. It is checked whole,
# before anything else happens, and what does not fit is refused rather than guessed at.
# With SHELLSTAR_EMBEDDED=1 in the environment the chat runs in the app's own window instead of Terminal:
# nothing is resized or reopened, the script ends with the tool and with the tool's exit status, and
# when nothing can be started it says why and ends with status 78 (a tool's own failure is never
# mistaken for that), without waiting for a key. There SHELLSTAR_BROWSER_WORDS, one word a line, tells the
# harness of the chat's browser (see browser_words), and SHELLSTAR_HOOK_WORDS of its hooks (see hook_words);
# SHELLSTAR_FENCE keeps it to its folder (see fence), SHELLSTAR_BLOCK_PROFILE off the internet (see net_fence),
# SHELLSTAR_QUIET_WORDS quiets it (see quiet_words), SHELLSTAR_INSTRUCTION_WORDS gives it the project's instructions (see
# instruction_words), and SHELLSTAR_MOVE_WORDS starts it as it was in the Chat view (see move_words).
# With SHELLSTAR_EMBEDDED=pipes the chat is all that, and the app speaks with the harness over pipes rather than a
# terminal: the script reads nothing from them and writes what it says itself to standard error, and the harness starts
# with SHELLSTAR_PIPE_WORDS (see pipe_words) and gets the pipes.
check_native() {
  (( $# == 5 || $# == 6 )) || return 1
  case $2 in new|resume|continue) ;; *) return 1 ;; esac
  # An absolute folder. A model name that cannot be read as an option. Nothing unprintable.
  [[ $3 == /* && $3 != *[[:cntrl:]]* && $4 != -* && $4 != *[[:cntrl:]]* ]] || return 1
  # The harness by oMLX's name for it, which is letters, digits and underscores. Not a desktop app.
  [[ $5 =~ ^[a-z][a-z0-9_]*$ ]] || return 1
  case $5 in claude_desktop|codex_app|dsh) return 1 ;; esac
  # The app may name one chat. Only a conversation's id is passed on, in the form the harness gives
  # its ids, and only to a harness whose ids the app can know (see Harness.names(session:)).
  if (( $# == 6 )); then
    [ "$2" = resume ] || return 1
    case $5 in
      claude|codex|pi|omp|qwen|vibe|copilot) [[ $6 =~ ^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$ ]] || return 1 ;;
      opencode) [[ $6 =~ ^ses_[0-9A-Za-z]{4,60}$ ]] || return 1 ;;
      # Hermes Agent 1.0 names a conversation local-<hex>, in its terminal and over ACP alike; earlier ones by the time.
      hermes) [[ $6 =~ ^[0-9]{8}_[0-9]{6}_[0-9a-f]{4,32}$ || $6 =~ ^local-[0-9a-f]{16,64}$ ]] || return 1 ;;
      goose) [[ $6 =~ ^[0-9]{8}_[0-9]{1,6}$ ]] || return 1 ;;
      *) return 1 ;;
    esac
  fi
}

main() {
  case "${1:-}" in
    -h|--help) usage; exit 0 ;;
    -v|--version) echo "$APP_TITLE launcher $VERSION"; exit 0 ;;
    --native)
      check_native "$@" || { echo "Shellstar.command: --native arguments refused" >&2; exit 2; }
      # The app's word to this script. The tool, and what the tool starts, has no use for it.
      case ${SHELLSTAR_EMBEDDED:-} in
        1) EMBEDDED=1; unset SHELLSTAR_EMBEDDED ;;
        # The pipes are put aside for the tool: the script's own input is nothing, and its output goes with its errors.
        # What the script runs before the tool inherits them, and is over before the tool starts.
        pipes) EMBEDDED=1; PIPED=1; unset SHELLSTAR_EMBEDDED; exec 3<&0 4>&1 </dev/null >&2; pipes_ready ;;
      esac ;;
  esac
  browser_words
  hook_words
  fence
  net_fence
  ((${#STAND_WRAP[@]})) && NET_FENCE=()
  quiet_words
  instruction_words
  move_words
  harness_port
  first_words "${2:-}"
  pipe_words
  browser_opener
  browser_path
  network_words
  search_path
  if ((!PIPED)) && { [ ! -t 0 ] || [ ! -t 1 ]; }; then echo "Run this in a terminal (double-click it in Finder)." >&2; exit 1; fi

  # From here on every way out, signals included, puts the terminal back as it was.
  STTY_SAVED=$(stty -g 2>/dev/null)
  trap cleanup EXIT
  trap 'stop_tool HUP; exit 129' HUP
  trap 'exit 131' QUIT   # bash 3.2 skips the EXIT trap when Ctrl+\ kills it
  trap 'stop_tool TERM; exit 143' TERM
  local original_mask=$(umask)
  umask 077
  init_config
  umask "$original_mask"
  if [ ! -x "$HELPER" ]; then
    printf 'Missing launcher helper. Run ./build-app.sh in the source folder.\n' >&2
    ((EMBEDDED)) && exit 78
    exit 1
  fi
  setup_theme; build_banner; setup_greeting
  ((EMBEDDED)) && embedded_theme
  xcode-select -p >/dev/null 2>&1 && command -v git >/dev/null 2>&1 && HAS_GIT=1
  trap on_int INT
  ((EMBEDDED)) || set_title "$APP_TITLE"   # in the app's window the title is the chat's, see cleanup
  resize_window

  # Without oMLX the menu has nothing to show, unless new projects run on another engine. A chat that the app
  # starts may be one of a folder on another engine: it says so itself when it needs oMLX (see ensure_server).
  [ "${1:-}" = --native ] || [ "$DEFAULT_ENGINE" != omlx ] || [ -x "$OMLX_CLI" ] || fatal "oMLX's command-line tool isn't at $OMLX_CLI" \
    "Install oMLX in /Applications, or point OMLX_CLI in $CONFIG_FILE at it."
  set_runner
  local target=""
  if [ "${1:-}" = --native ]; then
    NATIVE_TOOL=$5
    case ${SHELLSTAR_CHAT_ENGINE:-} in omlx|ollama|splash|endpoint) NATIVE_ENGINE=$SHELLSTAR_CHAT_ENGINE ;; esac
    unset SHELLSTAR_CHAT_ENGINE
    if ! start_session "$3" "$2" "$4" "${6:-}" && [ -n "$TOAST" ]; then
      # Nothing was started and nothing said why yet. Say it before the window goes back to the app.
      printf '\n  %s%s%s\n' "$WARN" "$TOAST" "$RST"; any_key "to go back"
      TOAST=""
    fi
    # A chat that ran in the app's window has ended the script already. This one never started.
    ((EMBEDDED)) && exit 78
    if open_app; then exit 0; fi
  elif [ -n "${1:-}" ]; then
    case $1 in
      -l|--last) load_recents; target=${REC_P[0]:-} ;;
      # The shell has already unquoted it, so first as written. If that is no folder, as it would be
      # typed or dragged in: another program may pass "~/x" or a file:// URL untouched.
      *) abs_dir "$1"; [ -d "$CLEANED" ] || clean_path "$1"; target=$CLEANED ;;
    esac
    if [ -n "$target" ] && [ -d "$target" ]; then start_session "$target" new
    else target=""; TOAST="${BAD}Couldn't open project${RST}"; fi
  fi
  check_server
  menu_loop "$target"
}

main "$@"
