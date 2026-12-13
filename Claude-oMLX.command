#!/bin/bash
#
#  Claude × oMLX — project launcher
#
#  Double-click to pick a project folder and start Claude Code (on oMLX's
#  local models) inside it. Remembers recent and pinned folders, and drops
#  you into a shell in that folder whenever you want one.
#
#  Usage
#    Claude-oMLX.command              open the launcher
#    Claude-oMLX.command <folder>     launch straight into <folder>
#    Claude-oMLX.command --last       reopen the most recent folder
#    Claude-oMLX.command --help       show this help
#
#  Settings: ~/.config/omlx-claude-launcher/config   (press ? in the launcher)
#  Uses macOS bash 3.2 and the shared Launcher executable from build-app.sh.

shopt -s extglob

VERSION="0.1"
APP_TITLE="Claude × oMLX"

# ── paths ───────────────────────────────────────────────────────────────────
CONFIG_DIR="${OCL_CONFIG_DIR:-$HOME/.config/omlx-claude-launcher}"
CONFIG_FILE="$CONFIG_DIR/config"
RECENTS_FILE="$CONFIG_DIR/recent-folders"
PINS_FILE="$CONFIG_DIR/pinned-folders"
HERE="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="$(cd "$HERE/../.." && pwd)"
if [ ! -x "$APP_DIR/Contents/MacOS/Launcher" ]; then APP_DIR="$HERE/build/Claude-oMLX-$VERSION.app"; fi
HELPER="$APP_DIR/Contents/MacOS/Launcher"
LEGACY_MODEL=""
SAVED_PATHS=(); SAVED_IDS=()
SERVER_STATE="checking"; STATUS_TEXT="Checking oMLX"
CLAUDE_PROJECTS="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects"

# ── defaults (the config file overrides these) ──────────────────────────────
OMLX_CLI="/Applications/oMLX.app/Contents/MacOS/omlx-cli"
TOOL="claude"
MODEL=""
PROJECT_ROOTS=""
MAX_RECENTS=15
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
SERVER_UP=0; HAS_GIT=""
LAST_RM_P=""; LAST_RM_T=0; LAST_RM_I=0
FIRST_DRAW=1

BANNER=(
" ██████╗██╗      █████╗ ██╗   ██╗██████╗ ███████╗"
"██╔════╝██║     ██╔══██╗██║   ██║██╔══██╗██╔════╝"
"██║     ██║     ███████║██║   ██║██║  ██║█████╗  "
"██║     ██║     ██╔══██║██║   ██║██║  ██║██╔══╝  "
"╚██████╗███████╗██║  ██║╚██████╔╝██████╔╝███████╗"
" ╚═════╝╚══════╝╚═╝  ╚═╝ ╚═════╝ ╚═════╝ ╚══════╝"
)

# ════════════════════════════════════════════════════════════════════════════
#  Config
# ════════════════════════════════════════════════════════════════════════════

write_default_config() {
  local roots="" d
  for d in "$HOME/Sites" "$HOME/Projects" "$HOME/Developer" "$HOME/Code" "$HOME/Documents/Projekti"; do
    [ -d "$d" ] && roots="${roots:+$roots:}\$HOME${d#"$HOME"}"
  done
  [ -z "$roots" ] && roots='$HOME'
  cat > "$CONFIG_FILE" <<EOF
# ${APP_TITLE} launcher — settings
# Legacy config. M saves a separate choice for each folder in project-models.json.

# oMLX's command-line tool
OMLX_CLI="/Applications/oMLX.app/Contents/MacOS/omlx-cli"

# What to start: claude, codex, opencode, …  (see: omlx-cli launch list)
TOOL="claude"

# Fallback model for folders with no saved choice. Empty = ask on first use.
MODEL=""

# Where "browse" (b) looks and "new project" (+) creates folders. Separate several with ':'.
PROJECT_ROOTS="$roots"

# How many recent folders to remember (pinned ones don't count)
MAX_RECENTS=15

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
}

init_config() {
  mkdir -p "$CONFIG_DIR"
  [ -f "$CONFIG_FILE" ] || write_default_config
  # The v2 configuration is user-owned Bash. Only source it from the launcher config directory.
  # shellcheck source=/dev/null
  . "$CONFIG_FILE"
  LEGACY_MODEL=$MODEL
  if [ -z "${OMLX_BASE_PATH:-}" ] && [ -r "$HOME/Library/Application Support/oMLX/base-path" ]; then
    IFS= read -r OMLX_BASE_PATH < "$HOME/Library/Application Support/oMLX/base-path" || :
    if [ -n "$OMLX_BASE_PATH" ]; then export OMLX_BASE_PATH; fi
  fi
  [ -n "${OCL_OMLX_CLI:-}" ] && OMLX_CLI=$OCL_OMLX_CLI
  [ -n "$PROJECT_ROOTS" ] || PROJECT_ROOTS=$HOME
  case $MAX_RECENTS in ''|*[!0-9]*) MAX_RECENTS=15 ;; esac
  ROOTS=()
  local r
  local IFS=':'
  for r in $PROJECT_ROOTS; do
    case $r in "~") r=$HOME ;; "~/"*) r="$HOME/${r#\~/}" ;; esac
    r=${r%/}
    [ -n "$r" ] && ROOTS+=("$r")
  done
  [ ${#ROOTS[@]} -gt 0 ] || ROOTS=("$HOME")
}

set_config() {  # KEY VALUE
  local key=$1 val=$2 tmp
  val=${val//\\/\\\\}; val=${val//\"/\\\"}; val=${val//\$/\\\$}; val=${val//\`/\\\`}
  if grep -q "^$key=" "$CONFIG_FILE" 2>/dev/null; then
    tmp=$(mktemp "$CONFIG_DIR/config.XXXXXX") || return 1
    K="$key" L="$key=\"$val\"" awk 'index($0, ENVIRON["K"] "=") == 1 { print ENVIRON["L"]; next } { print }' \
      "$CONFIG_FILE" > "$tmp" && mv "$tmp" "$CONFIG_FILE"
  else
    printf '%s="%s"\n' "$key" "$val" >> "$CONFIG_FILE"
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
    [ "$p" != "/" ] && p=${p%/}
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
  while IFS= read -r l || [ -n "$l" ]; do [ -n "$l" ] && PIN_P+=("$l"); done < "$PINS_FILE"
}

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
  for ((i=0; i<${#REC_P[@]}; i++)); do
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
  "$HELPER" --edit toggle "$p" || { TOAST="Could not update pins"; return 1; }
  build_items; select_path "$p"
}

remove_item() {
  ((IT_N)) || return
  local p=${IT_P[SEL]}
  "$HELPER" --edit remove "$p" || { TOAST="Could not update history"; return 1; }
  LAST_RM_P=$p; LAST_RM_T=${IT_T[SEL]}; LAST_RM_I=-1
  ((IT_PIN[SEL])) && LAST_RM_I=$SEL
  TOAST="${MUT}Removed from history   ${KEYC}u${MUT} undo${RST}"
  build_items
}

undo_remove() {
  [ -n "$LAST_RM_P" ] || { TOAST="Nothing to undo"; return; }
  "$HELPER" --restore "$LAST_RM_P" "$LAST_RM_T" "$LAST_RM_I" || { TOAST="Could not restore project"; return 1; }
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
  if (( ${#1} <= $2 )); then TRUNC=$1
  elif (( $2 <= 1 )); then TRUNC=${1:0:$2}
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

chat_info() {  # PATH → CHATS (Claude Code conversations started there), CHAT_T (newest)
  local d="$CLAUDE_PROJECTS/${1//[^a-zA-Z0-9]/-}"
  CHATS=0; CHAT_T=0
  set -- "$d"/*.jsonl
  [ -e "$1" ] || return 0
  CHATS=$#
  CHAT_T=$(stat -f %m "$@" 2>/dev/null | sort -rn | head -1)
  case $CHAT_T in ''|*[!0-9]*) CHAT_T=0 ;; esac
}

clean_path() {  # whatever the user typed or dragged in → CLEANED (absolute) or ""
  local s=$1
  s=${s#"${s%%[! ]*}"}; s=${s%"${s##*[! ]}"}
  if [[ $s == \'*\' || $s == \"*\" ]]; then s=${s:1:${#s}-2}; fi
  [[ $s == *\\* ]] && s=$(printf '%s' "$s" | sed 's/\\\(.\)/\1/g')
  case $s in
    "~") s=$HOME ;;
    "~/"*) s="$HOME/${s#\~/}" ;;
    file://*) s=${s#file://}; s=${s//%20/ } ;;
    /*) ;;
    "") CLEANED=""; return ;;
    *) s="$HOME/$s" ;;
  esac
  [ -f "$s" ] && s=$(dirname "$s")
  [ "$s" != "/" ] && s=${s%/}
  if [ -d "$s" ]; then s=$(cd "$s" 2>/dev/null && pwd); fi
  CLEANED=$s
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
#  oMLX
# ════════════════════════════════════════════════════════════════════════════

check_server() {
  local data kind a b c d
  SAVED_PATHS=(); SAVED_IDS=()
  MODEL_IDS=(); MODEL_INFOS=(); MODEL_OK=(); MODEL_ALIASES=()
  SERVER_STATE="invalid"; STATUS_TEXT="Check launcher settings"; SERVER_UP=0
  data=$("$HELPER" --snapshot "$TOOL") || return 1
  while IFS=$'\t' read -r kind a b c d; do
    case $kind in
      status) SERVER_STATE=$a; STATUS_TEXT=$b ;;
      model) MODEL_IDS+=("$a"); MODEL_INFOS+=("$b"); MODEL_OK+=("$c"); MODEL_ALIASES+=("$d") ;;
      saved) SAVED_PATHS+=("$a"); SAVED_IDS+=("$b") ;;
    esac
  done <<< "$data"
  if [ "$SERVER_STATE" = ready ]; then SERVER_UP=1; fi
  return 0
}

resolve_model() {
  local p=$1 i
  MODEL=$LEGACY_MODEL
  for ((i=0; i<${#SAVED_PATHS[@]}; i++)); do
    if [ "${SAVED_PATHS[i]}" = "$p" ]; then MODEL=${SAVED_IDS[i]}; break; fi
  done
  model_info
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

ensure_server() {
  check_server
  ((SERVER_UP)) && return 0
  if [ "$SERVER_STATE" = offline ]; then
    printf '\n  %s○ oMLX is offline%s\n' "$WARN" "$RST"
    if ask_yn "Start it now?" y; then
      printf '  Starting oMLX…\n'
      "$OMLX_CLI" start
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
  if "$HELPER" --interface "$kind"; then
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
emit()  { FRAME+="$1$E[K"$'\n'; FLINES=$((FLINES+1)); }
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
  if ((SERVER_UP)); then right="${GOOD}●${RST} ${TXT}oMLX${RST}  ${MUT}·  ${TOOL}${RST}"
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
        2) side="      ${ACC2}${BOLD}× oMLX${RST}" ;;
        3) side="      ${MUT}project launcher${RST}" ;;
        4) side="      ${FAINT}v${VERSION}${RST}" ;;
      esac
    fi
    emit "  ${BANNER_C[i]}${side}"
  done
  emit ""
  subtitle_line "${ACC}✻${RST} ${TXT}${GREET}${RST}"
  emit ""
}

header_compact() {
  emit ""
  subtitle_line "${ACC}${BOLD}✻ CLAUDE${RST} ${ACC2}× oMLX${RST}"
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
  if [ "$TOOL" = claude ]; then keys+=("c|continue" "r|resume"); fi
  keys+=("m|model" "n|folder" "b|browse" ",|settings" "?|more" "q|quit")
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
    if [ -n "$HAS_GIT" ] && [ -e "$p/.git" ]; then
      br=$(git -C "$p" symbolic-ref --short -q HEAD 2>/dev/null) || br=$(git -C "$p" rev-parse --short HEAD 2>/dev/null)
      n=$(git -C "$p" status --porcelain 2>/dev/null | wc -l | tr -d ' ')
      s+="   ${FAINT}git${RST} ${ACC2}${br:-?}${RST}"
      if [ "${n:-0}" -gt 0 ] 2>/dev/null; then s+=" ${WARN}±${n}${RST}"; else s+=" ${GOOD}✓${RST}"; fi
    fi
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
  tput civis 2>/dev/null
  mouse_on
  UI_ON=1
}

ui_input() {  # still full-screen, but typing works normally
  mouse_off
  [ -n "$STTY_SAVED" ] && stty "$STTY_SAVED" 2>/dev/null
  tput cnorm 2>/dev/null
  UI_ON=0
}

ui_leave() {  # back to the normal terminal
  ui_input
  if ((IN_ALT)); then tput rmcup 2>/dev/null; IN_ALT=0; fi
}

cleanup() {
  ui_leave
  set_title ""
}

quit() {
  ui_leave
  printf '\n  %s✻%s See you, %s.\n\n' "$ACC" "$RST" "$FIRSTNAME"
  exit 0
}

on_int() { quit; }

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
              KEY=MOUSE ;;
            M)    # old X10 mouse: ESC [ M b x y (each byte + 32)
              IFS= read -rsn1 -t 1 k4; MB=$(( $(printf '%d' "'$k4") - 32 ))
              IFS= read -rsn1 -t 1 k4; MX=$(( $(printf '%d' "'$k4") - 32 ))
              IFS= read -rsn1 -t 1 k4; MY=$(( $(printf '%d' "'$k4") - 32 ))
              MEV=M; ((MB == 3)) && MEV=m
              KEY=MOUSE ;;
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

ask_yn() {  # QUESTION DEFAULT(y|n) → 0 for yes
  local hint="y/N"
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
    set chosen to choose folder with prompt "Pick a project folder for Claude" default location startDir
  on error number n
    if n is -128 then return ""
    set chosen to choose folder with prompt "Pick a project folder for Claude"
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
  local -a lines
  PL_LABEL=(); PL_INFO=(); PL_VAL=(); PL_START=0
  NOW=$(date +%s)
  # every non-hidden folder in the project roots, newest first
  while IFS= read -r line; do
    t=${line%%$'\t'*}; p=${line#*$'\t'}; p=${p%/}
    dname "$p"; ago "$t"; pretty "${p%/*}"
    PL_LABEL+=("$DNAME"); PL_VAL+=("$p")
    if ((${#ROOTS[@]} > 1)); then PL_INFO+=("$AGO  ·  $PRETTY"); else PL_INFO+=("$AGO"); fi
    count=$((count+1))
  done < <(for root in "${ROOTS[@]}"; do [ -d "$root" ] && stat -f '%m%t%N' "$root"/*/ 2>/dev/null; done | sort -rn)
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
  prompt_screen "New project" "Creates a folder in $PRETTY and opens Claude in it. Empty line = back."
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
  if [ "${2:-}" != cached ]; then check_server; fi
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
  if [ "${MODEL_OK[PL_PICK]}" != 1 ]; then TOAST="${WARN}${MODEL_INFOS[PL_PICK]}${RST}"; return 1; fi
  MODEL=${MODEL_IDS[PL_PICK]}
  if ! "$HELPER" --assign "$path" "$MODEL"; then TOAST="Cannot save project model"; return 1; fi
  SAVED_PATHS=("$path" "${SAVED_PATHS[@]}"); SAVED_IDS=("$MODEL" "${SAVED_IDS[@]}")
  model_info
  TOAST="${GOOD}✓${RST} Saved for $DNAME"
}

pick_tool() {
  local name disp i=0 cur=0
  TOAST="${MUT}Asking oMLX which tools are installed…${RST}"; draw_menu; TOAST=""
  PL_LABEL=(); PL_INFO=(); PL_VAL=()
  while IFS='|' read -r name disp; do
    [ -n "$name" ] || continue
    case $name in claude_desktop|codex_app) continue ;; esac   # desktop apps, not per-folder tools
    PL_LABEL+=("$disp"); PL_VAL+=("$name")
    if [ "$name" = "$TOOL" ]; then PL_INFO+=("$name  ✓ current"); cur=$i; else PL_INFO+=("$name"); fi
    i=$((i+1))
  done < <("$OMLX_CLI" launch list 2>/dev/null | sed -n -E 's/^ *([a-z_]+) +(.*) \(installed\)$/\1|\2/p')
  if ((i == 0)); then TOAST="${WARN}oMLX reported no installed tools${RST}"; return 1; fi
  PL_START=$cur
  pick_list "Tool" "what oMLX starts in the folder · install codex or opencode and they show up here" "use" 0 || return 1
  TOOL=${PL_VAL[PL_PICK]}
  set_config TOOL "$TOOL"
  check_server
  TOAST="${GOOD}✓${RST} ${MUT}Tool: ${TXT}${PL_LABEL[PL_PICK]}${RST}"
}

show_help() {
  term_size; FRAME=""; FLINES=0
  header_compact
  hk() { pad "$1" 13; emit "    ${KEYC}${PADDED}${RST}${MUT}$2${RST}"; }
  emit "  ${BOLD}${WHITE}Keys${RST}"
  hk "⏎  1–9"   "start in the selected / numbered folder  (or click a row twice)"
  hk "c"        "continue the last conversation in that folder"
  hk "r"        "resume: choose one of the older conversations"
  hk "s"        "plain shell in that folder — type exit to come back here"
  hk "o  e"     "show in Finder · open in your editor"
  hk "n"        "pick a folder in Finder"
  hk "p"        "type a path — or drag a folder from Finder onto this window"
  hk "b"        "browse your project folders (type to filter)"
  hk "+"        "new project folder, optionally with git init"
  hk "f  x  u"  "pin to the top · remove from the list · undo"
  hk "m  t"     "model for this project · tool for all projects"
  hk ",  g"      "default interface · open the quick window now"
  hk "q"        "quit"
  emit ""
  emit "  ${BOLD}${WHITE}Files${RST}"
  pretty "$CONFIG_FILE";  hk "settings" "$PRETTY  (theme, project folders, window size…)"
  pretty "$RECENTS_FILE"; hk "history"  "$PRETTY"
  emit ""
  emit "  ${BOLD}${WHITE}From a shell${RST}"
  hk "<folder>" "Claude-oMLX.command ~/Sites/my-app   starts right away"
  hk "--last"   "Claude-oMLX.command --last          reopens the newest folder"
  emit ""
  emit "  ${FAINT}Tip: to close the window when you quit, set Terminal › Settings › Profiles › Shell › When the shell exits.${RST}"
  emit ""
  emit "  ${FAINT}press any key${RST}"
  flush
  read_key
}

# ════════════════════════════════════════════════════════════════════════════
#  Sessions
# ════════════════════════════════════════════════════════════════════════════

launch_card() {  # DIR MODE NOTE [SESSION]
  local i m mode=$2 modeword
  term_size; FRAME=""; FLINES=0
  emit "  ${ACC}✻${RST} ${BOLD}Claude × oMLX${RST}"
  emit ""
  dname "$1"; pretty "$1"
  emit "  ${ACC}✻${RST} ${BOLD}${WHITE}${DNAME}${RST}   ${DIM2}${PRETTY}${RST}"
  m="${MODEL} · ${MODEL_DETAIL}"
  case $mode in
    continue) modeword="continuing the last chat" ;;
    resume)   if [ -n "${4:-}" ]; then modeword="resuming the selected chat"; else modeword="choose a chat to resume"; fi ;;
    *)        modeword="new chat" ;;
  esac
  emit "    ${MUT}${TOOL}  ${FAINT}·${MUT}  ${m}  ${FAINT}·${MUT}  ${modeword}${RST}"
  [ -n "$3" ] && emit "    ${WARN}$3${RST}"
  rule $(( COLS - 5 )); emit "  ${FAINT}${RULE}${RST}"
  printf '%s%s\n' "$E[H$E[2J" "${FRAME%$'\n'}"
}

start_session() {  # DIR [new|continue|resume] [validated window selection] [session id to resume]
  local dir=$1 mode=${2:-new} note="" rc t0 stamp preferred=${3:-} session=${4:-}
  local -a args
  if [ ! -d "$dir" ] || [[ $dir == *[[:cntrl:]]* ]]; then TOAST="Can't open that folder"; return 1; fi
  ui_leave
  if ! ensure_server; then
    printf '\n  %spress any key to go back%s' "$FAINT" "$RST"; read_key
    return 1
  fi
  resolve_model "$dir"
  if [ -n "$preferred" ]; then MODEL=$preferred; model_info; fi
  if ((CAN_USE == 0)); then
    ui_enter
    if ! pick_model "$dir" cached; then ui_leave; return 1; fi
    ui_leave
  fi
  while :; do
    note=""
    if [ "$mode" != new ] && [ "$TOOL" != claude ]; then note="Continue and resume require Claude Code"; mode=new; fi
    dname "$dir"; set_title "✻ $DNAME"
    [ "$mode" = resume ] || session=""
    launch_card "$dir" "$mode" "$note" "$session"
    args=(launch "$TOOL" --model "$MODEL")
    case $mode in
      continue) args+=(-- --continue) ;;
      resume)   args+=(-- --resume); [ -n "$session" ] && args+=("$session") ;;
    esac
    session=""  # Resuming again from the end-of-session menu opens Claude Code's own list.
    stamp=$(date +%s); t0=$SECONDS
    trap ':' INT
    ( cd "$dir" && exec "$OMLX_CLI" "${args[@]}" )
    rc=$?
    trap on_int INT
    set_title "$APP_TITLE"
    if ((rc == 0)); then
      "$HELPER" --record "$dir" "$stamp" "$MAX_RECENTS" || printf '  Could not save history.\n'
    fi
    AGAIN=""
    after_session "$dir" "$rc" $(( SECONDS - t0 ))
    [ -n "$AGAIN" ] || break
    mode=$AGAIN
    ensure_server || return 1
    model_info
    if ((CAN_USE == 0)); then TOAST="Model unavailable. Press M to choose another."; return 1; fi
  done
}

after_session() {  # DIR EXITCODE SECONDS
  local dir=$1 rc=$2 head n
  fmt_dur "$3"; dname "$dir"; term_size
  head="session ended · $DUR · $DNAME"
  n=$(( COLS - 10 - ${#head} )); ((n < 3)) && n=3; rule "$n"
  printf '\n  %s──%s %s✻%s %s%s%s %s%s%s\n' "$FAINT" "$RST" "$ACC" "$RST" "$MUT" "$head" "$RST" "$FAINT" "$RULE" "$RST"
  ((rc != 0)) && printf '  %s%s exited with code %s%s\n' "$WARN" "$TOOL" "$rc" "$RST"
  build_keys "⏎|back to launcher" "a|again" "c|continue chat" "r|resume" "s|shell here" "o|finder" "e|editor" "q|quit"
  for ((n=0; n<${#KEYLINES[@]}; n++)); do printf '  %s\n' "${KEYLINES[n]}"; done
  while :; do
    read_key
    case $KEY in
      ENTER|ESC|LEFT|b|B) return 0 ;;
      a|A) AGAIN=new; return ;;
      c|C) AGAIN=continue; return ;;
      r|R) AGAIN=resume; return ;;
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
  printf '\n  %s✻%s Shell in %s%s%s — type %sexit%s to go back to the launcher.\n\n' \
    "$ACC" "$RST" "$BOLD" "$PRETTY" "$RST" "$KEYC" "$RST"
  trap ':' INT
  ( cd "$dir" && exec "${SHELL:-/bin/zsh}" -l )
  trap on_int INT
  set_title "$APP_TITLE"
}

back_to_menu() {  # [PATH to select]
  build_items
  [ -n "${1:-}" ] && select_path "$1"
  check_server
  ui_enter
}

# ════════════════════════════════════════════════════════════════════════════
#  Main loop
# ════════════════════════════════════════════════════════════════════════════

menu_loop() {
  local dirty=1 polls=0 lastsize="" p i
  build_items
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
      UP|k)   if ((SEL > 0)); then SEL=$((SEL-1)); else SEL=$((IT_N-1)); fi ;;
      DOWN|j) if ((SEL < IT_N-1)); then SEL=$((SEL+1)); else SEL=0; fi ;;
      HOME|PGUP) SEL=0 ;;
      END|PGDN)  SEL=$((IT_N-1)) ;;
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
      c|C) ((IT_N)) && { start_session "$p" continue; back_to_menu "$p"; } ;;
      r|R) ((IT_N)) && { start_session "$p" resume; back_to_menu "$p"; } ;;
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
      g|G) if open -n "$APP_DIR" --args --window; then quit; else TOAST="Could not open window"; fi ;;
      t|T) pick_tool ;;
      '?'|h|H) show_help ;;
      q|Q|ESC) quit ;;
      *) dirty=0 ;;
    esac
  done
}

usage() { sed -n '3,15p' "$0" | sed -E 's/^# ?//'; }

fatal() {
  ui_leave
  printf '\n  %s✗%s %s\n  %s%s%s\n\n  %spress any key to close%s' "$BAD" "$RST" "$1" "$MUT" "$2" "$RST" "$FAINT" "$RST"
  read_key
  exit 1
}

resize_window() {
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

main() {
  case "${1:-}" in
    -h|--help) usage; exit 0 ;;
    -v|--version) echo "$APP_TITLE launcher $VERSION"; exit 0 ;;
  esac
  if [ ! -t 0 ] || [ ! -t 1 ]; then echo "Run this in a terminal (double-click it in Finder)." >&2; exit 1; fi

  local original_mask=$(umask)
  umask 077
  init_config
  umask "$original_mask"
  if [ ! -x "$HELPER" ]; then
    printf 'Missing launcher helper. Run ./build-app.sh in the source folder.\n' >&2
    exit 1
  fi
  setup_theme; build_banner; setup_greeting
  xcode-select -p >/dev/null 2>&1 && command -v git >/dev/null 2>&1 && HAS_GIT=1
  STTY_SAVED=$(stty -g 2>/dev/null)
  trap cleanup EXIT
  trap on_int INT
  trap 'exit 129' HUP
  trap 'exit 143' TERM
  set_title "$APP_TITLE"
  resize_window

  [ -x "$OMLX_CLI" ] || fatal "oMLX's command-line tool isn't at $OMLX_CLI" \
    "Install oMLX in /Applications, or point OMLX_CLI in $CONFIG_FILE at it."
  if [ "${1:-}" = --native ] && (( $# == 4 || $# == 5 )); then
    case $2 in new|resume|continue) ;; *) exit 2 ;; esac
    # The quick window may name one chat. Only a session id is passed on to Claude Code.
    if (( $# == 5 )); then
      [ "$2" = resume ] && [[ $5 =~ ^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$ ]] || exit 2
    fi
    start_session "$3" "$2" "$4" "${5:-}"
    if open -n "$APP_DIR" --args --window; then exit 0; fi
  elif [ -n "${1:-}" ]; then
    local target=""
    case $1 in
      -l|--last) load_recents; target=${REC_P[0]:-} ;;
      /*) if [ -d "$1" ]; then target=$1; else clean_path "$1"; target=$CLEANED; fi ;;
      *) clean_path "$1"; target=$CLEANED ;;
    esac
    if [ -n "$target" ] && [ -d "$target" ]; then start_session "$target" new; SEL=0
    else TOAST="${BAD}Couldn't open project${RST}"; fi
  fi
  check_server
  menu_loop
}

main "$@"
