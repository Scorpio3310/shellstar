#!/bin/bash
# The live check of one harness: installs it into a throwaway folder with a throwaway home, starts a canned model server,
# and has the app's own engine go through what every chat does: start, words, a command allowed once, one denied, one
# outside the project, a tool the app does not know, an edit, Stop of a reply and of a command that runs, going on with the
# conversation, Undo of what a command changed, and Keep to This Folder.
#
#   Tests/live/run.sh <harness> [newest | installed | <version>] [more]
#
#   claude codex pi copilot qwen vibe omp goose opencode hermes; "newest" when nothing is said, "installed" takes the one
#   on the PATH and installs nothing. "more", for claude and codex, goes through what they alone have instead: Never Ask in
#   a chat that runs, Send Now then Stop and the project's allow rules; an earlier message written again, an MCP tool's
#   approval, a subagent's, and a review after the mode changed. "shared", for each, asks whether a chat with Block Internet
#   or Keep to This Folder has its commands run outside its sandbox, by a background program that an open chat of the same
#   home started: in the Chat view and in the terminal, both by the app's launcher. "search", for each, has the harness's own
#   tools look for a word and for a file in such chats, each in a home where the harness never ran before. "history", for each,
#   has one turn in an open and in a kept chat, in both views, in a folder called "my_app v1.0 š", and then another process
#   find each of them by the app's own readers: in the list, with its turns and title, and by the search inside the chats.
#   SHELLSTAR_LIVE_NAME gives the folder another name, and SHELLSTAR_LIVE_TWIN has the same done in a second one.
#   SHELLSTAR_LIVE_HOOKS=1 gives them the app's hooks as well, for which OpenCode 1 waits at its first start.
#   SHELLSTAR_LIVE_KILLED=1 kills the harness once it has answered; SHELLSTAR_LIVE_TERMINALS=<times> begins only terminals. "files", for each, has files and pictures attached in the Chat view,
#   in an open and in a kept chat, and looks for their words, their paths and the pictures in what reaches the model.
#   "shell", for each, has files of the person's shell start an SSH agent and a prompt's helper, and asks whether a kept chat is
#   still one that keeps to its folder, whether a command in it gets at either, and whether what a command left still counts.
#   All five need the app, in SHELLSTAR_LIVE_APP. "stops", for each, stops a running command five times, and with
#   Codex a server from an earlier turn has to survive it. "quit", for each, ends a chat while it asks whether a command may
#   run, and reads what its records say of the call. "left", for each, closes and kills a chat with a command at work, for
#   codex and vibe with subagents too, goes on with it, and counts what asks the model by itself: started directly, or with
#   SHELLSTAR_LIVE_APP by the app's own launcher, as on a custom endpoint, or as on oMLX with SHELLSTAR_LIVE_OMLX=1;
#   "door", for each, begins a conversation in an open chat and goes on with it in one with Block Internet and in an open one again, in the
#   Chat view, and begins a blocked one in the terminal: each reaches the model, and a command in the blocked ones no engine.
#   SHELLSTAR_LIVE_WAY=<open, kept or blocked> takes only one of its three ways. "speed", for each, asks a real model on a real server, whose
#   address is in SHELLSTAR_LIVE_SERVER and which calls the model demo-model, and holds the speed that the app counts
#   while a reply comes against what the server sent in the same seconds.
#
# The last line says how it ended, and so does the exit status:
#   0 green    every step went, and the harness speaks as it did when it was recorded
#   1 red      a step failed: the Chat view can't follow this version
#   4 yellow   every step went, and its messages have something new, or lack something
#   2          not run: not in a virtual machine, not installed, or no server
#
#
# FAKE_WAIT=<seconds>, with "agents" for vibe, has each subagent wait so long for the model's first answer, as on a slow model of one's own.
#
# "agents", for codex and vibe, starts subagents: the chat is at work until they are through, Stop ends them with what they run, also
# those that they started, and what they changed is the turn's. For opencode, whose subagents can't ask: they are refused, end,
# and the main agent does what is left and asks.
#
# "context", for each, has files read, commands run and a file changed over several turns, and holds what the context's popover says fills
# the context against what was in the request, part by part, also for the same conversation gone on with. SHELLSTAR_LIVE_COUNT is
# the address of a counter with a real tokenizer (Tests/live/count.py); its log is SHELLSTAR_LIVE_COUNTED.
#
# "switch", for each, has a chat go to its terminal and come back, twice: once with nothing said there and once with a turn more. All the
# while the column is looked at: it never has fewer turns than before, and what the harness says again never runs before the person's eyes.
#
# "midway", for each, writes messages while a turn runs: one that is read after the step under way, one taken back, one while the
# model writes, and one that a step is stopped for, and has the conversation said again.
#
# "first", for each, sends the first message of a new chat: it stands in the conversation in one row from Return to the end, and how long each
# stage takes is said. Then one whose harness can't start, and one whose program is killed as it does, each sent again by Try Again, and a
# second message that is written while it starts again.
# With SHELLSTAR_LIVE_APP a last one goes by the app's own launcher, and with SHELLSTAR_LIVE_SERVER to a real model, as in "speed".
#
# "hurry", for vibe, copilot, omp and opencode (2), writes one in each of SHELLSTAR_LIVE_TURNS turns (20) of three commands, with a model that
# answers after SHELLSTAR_LIVE_THINKS milliseconds (120): nothing reads as failed, every command has run, and each message is read once.
#
# "one", for vibe, qwen and opencode, sets two agents to work and stops one of them by its own Stop: it ends, and the other goes on; for hermes,
# which can stop none alone, Stop ends both.
#
# "outside", for each, has commands change files in a folder beside the project, which the chat has to list, and the person others.
#
# "notes", for each, sends notes on lines in Review: on lines that name files with an @ in every way, with backquotes, characters that don't
# show, other alphabets and 10,000 letters, alone, with words and while a turn runs. No file may be read for a line, and the harness's
# records have to give each note back as it was. SHELLSTAR_NOTES_WITHOUT=at takes the guard away. Says too which ways it reads a file
# for in the person's own words.
#
# "words", for claude, codex and qwen, answers a question with choices with a message from the composer.
#
# "plan", for claude, has a plan written into Claude Code's own file and put to the person, in an open and in a kept chat, where that
# file can't be written: the card has the plan, or says that none came and what asks for it.
#
# "away", for each, leaves a chat alone by the window's own way, with the app's launcher (SHELLSTAR_LIVE_APP): done, stopped at a card and started
# again, had to ask, the hour, in circles, and with the model's server away. SHELLSTAR_LIVE_NIGHTS=<words> takes only those, and "killed" is
# one of its own: the app is killed in the middle, and this script counts what the harness still does.
#
# Only in a virtual machine: it runs what it downloads. It needs Node.js and build/SwiftTests (Tests/build-checks.sh), or
# another one in SHELLSTAR_LIVE_CHECKS. Everything is in ~/shellstar-check/live/<harness>, or in SHELLSTAR_LIVE_DIR, which
# has to be short: macOS takes a socket's path only up to 103 bytes, and Oh My Pi has one below its home. The out folder
# there keeps the wire, the shape, the steps and the server's requests, and the harness and its home go at the end
# (SHELLSTAR_LIVE_KEEP=1 leaves them). Tests/live/shapes has the shape of each harness's last good run, which this one is
# compared with: once what is new is looked at, out/shape.txt goes there, and the version into HarnessChecked.versions.
set -uo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
harness=${1:-} version=${2:-newest} steps=${3:-}
fail() { echo "LIVE ${harness:-?} not run: $*" >&2; exit 2; }

[ "$(sysctl -n kern.hv_vmm_present 2>/dev/null)" = 1 ] || fail "real harnesses run only in a virtual machine"
[[ $version =~ ^(newest|installed|[0-9]+(\.[0-9]+){1,3})$ ]] || fail "$version is no version"
case "$harness $steps" in *" "|"claude more"|"codex more"|*" shared"|*" away"|*" search"|*" history"|*" files"|*" stops"|*" quit"|*" left"|*" words"|"claude plan"|*" door"|*" outside"|*" switch"|*" speed"|*" shell"|*" midway"|*" first"|*" notes"|"vibe one"|"qwen one"|"opencode one"|"hermes one"|"vibe hurry"|"copilot hurry"|"omp hurry"|"opencode hurry"|*" context"|"codex agents"|"vibe agents"|"opencode agents") ;; *) fail "the third word is more, for claude and codex, plan, for claude, shared, search, history, words, files, stops, quit, left, speed, shell, midway, first or notes, agents for codex, vibe and opencode, or hurry for vibe, copilot, omp and opencode" ;; esac
[ "$steps" != speed ] || [ -n "${SHELLSTAR_LIVE_SERVER:-}" ] || fail "SHELLSTAR_LIVE_SERVER is no address of a model server"
# What is written while a turn runs is read before the next answer, which has to take a moment, as with a real model.
[ "$steps" != midway ] && [ "$steps" != notes ] || export SHELLSTAR_LIVE_THINKS=1200
# The same command again and again is a circle to Qwen Code, so each is another one.
[ "$steps" != one ] || export SHELLSTAR_LIVE_THINKS=${SHELLSTAR_LIVE_THINKS:-300} FAKE_VARIES=1
[ "$steps" != hurry ] || export SHELLSTAR_LIVE_THINKS=${SHELLSTAR_LIVE_THINKS:-120} SHELLSTAR_LIVE_TURNS=${SHELLSTAR_LIVE_TURNS:-20}
# A chat that is alone is looked at every two seconds: a model that answers at once would be through a circle in between.
[ "$steps" != away ] || export SHELLSTAR_LIVE_THINKS=600
command -v node > /dev/null || fail "it needs Node.js"
checks=${SHELLSTAR_LIVE_CHECKS:-$root/build/SwiftTests}
[ -x "$checks" ] || fail "there is no $checks: run Tests/build-checks.sh"

work=${SHELLSTAR_LIVE_DIR:-$HOME/shellstar-check/live}/$harness
case "$harness" in
  claude|codex|pi|copilot|qwen|vibe|omp|goose|opencode|hermes) ;;
  *) fail "no such harness" ;;
esac
# Mistral Vibe keeps its plugins in folders nobody may write to, which rm alone leaves there.
clear_away() {
  find "$@" -type d ! -perm -200 -exec chmod u+w {} + 2> /dev/null
  rm -rf "$@"
}
clear_away "$work"
mkdir -p "$work"/{home,project,next-door,out/server,tools} || fail "no folder $work"

# The one on the PATH says its version in the home it was installed in: Hermes Agent says none in another.
version_of() { "$(command -v "$harness")" --version 2>/dev/null < /dev/null | grep -oE '[0-9]+(\.[0-9]+){1,3}' | head -1; }
said=; [ "$version" = installed ] && said=$(version_of)

# A home of its own: nothing of the person's is read or written, and none of their keys goes along.
for name in $(compgen -e); do
  case "$name" in *KEY|*TOKEN|*SECRET|ANTHROPIC_*|OPENAI_*|CLAUDE_*|CODEX_*|COPILOT_*|GOOSE_*|HERMES_*|OPENCODE_*|QWEN_*|VIBE_*|PI_*) unset "$name" ;; esac
done
export HOME=$work/home
export XDG_CONFIG_HOME=$HOME/.config XDG_DATA_HOME=$HOME/.local/share XDG_STATE_HOME=$HOME/.local/state XDG_CACHE_HOME=$HOME/.cache
export NO_UPDATE_NOTIFIER=1 DO_NOT_TRACK=1 SHELLSTAR_ENGINE_KEY=shellstar

# MARK: Installing it, by its own way (Harness.install)
from_npm() { npm install --global --prefix "$work/tools" --no-fund --no-audit "$1@$([ "$version" = newest ] && echo latest || echo "$version")"; }
only_newest() { [ "$version" = newest ] || fail "its installer takes no version: use newest or installed"; }
install() {
  case "$harness" in
    claude) from_npm @anthropic-ai/claude-code ;;
    codex) from_npm @openai/codex ;;
    pi) from_npm @earendil-works/pi-coding-agent ;;
    copilot) from_npm @github/copilot ;;
    qwen) from_npm @qwen-code/qwen-code ;;
    # OpenCode 2 is another package: npm's opencode-ai stays at 1.
    opencode) case "$version" in 0.*|1.*) from_npm opencode-ai ;; *) from_npm @opencode/cli ;; esac ;;
    vibe) uv tool install "mistral-vibe$([ "$version" = newest ] || echo "==$version")" ;;
    omp) only_newest; curl -fsSL https://omp.sh/install | sh ;;
    goose) only_newest; curl -fsSL https://github.com/aaif-goose/goose/releases/download/stable/download_cli.sh | CONFIGURE=false bash ;;
    hermes)
      if [ "$version" = newest ]; then
        curl -fsSL https://raw.githubusercontent.com/NousResearch/hermes-agent/main/scripts/install.sh |
          bash -s -- --skip-setup --skip-browser --skip-computer-use --no-gateway-service
      else
        # An older one from its tag, which Homebrew builds its own from.
        git clone -q --depth 1 --branch "v$version" https://github.com/NousResearch/hermes-agent.git "$work/tools/hermes" &&
          uv venv -q --python 3.14 "$work/tools/venv" && uv pip install --python "$work/tools/venv/bin/python" -e "$work/tools/hermes[acp]" &&
          mkdir -p "$work/tools/bin" && ln -s "$work"/tools/venv/bin/hermes* "$work/tools/bin/"
      fi ;;
  esac
}
if [ "$version" != installed ]; then
  echo "Installing $harness ($version) into $work"
  install > "$work/out/install.log" 2>&1 < /dev/null || fail "it could not be installed: $work/out/install.log"
  PATH=$work/tools/bin:$HOME/.local/bin:$HOME/bin:$PATH
fi
name=$harness; [ "$harness" = vibe ] && name=vibe-acp
program=$(command -v "$name") || fail "$name is not on the PATH"
[ "$version" = installed ] || case "$program" in "$work"/*) ;; *) fail "$program is another one than the one installed" ;; esac
[ "$version" = installed ] || said=$(version_of)
echo "LIVE $harness version ${said:-unknown}"

# MARK: The project and the model server
project=$work/project
# A name with more than letters, which each harness writes in its own way where it names a folder of its records after it.
if [ "$steps" = history ]; then
  project=$work/${SHELLSTAR_LIVE_NAME:-my_app v1.0 š}
  mkdir -p "$(dirname "$project")" && mv "$work/project" "$project" || fail "no folder $project"
  # A second project beside it, whose chats have to stay apart from the first one's.
  if [ -n "${SHELLSTAR_LIVE_TWIN:-}" ]; then twin=$work/$SHELLSTAR_LIVE_TWIN; mkdir -p "$twin" && git -C "$twin" init -q || fail "no folder $twin"; export SHELLSTAR_LIVE_TWIN=$twin; fi
fi
git -C "$project" init -q
printf 'canned line\nsecond line\n' > "$project/edit-me.txt"
# What the person lets OpenCode's agents run without asking.
[ "$harness $steps" != "opencode agents" ] || echo '{"permission":{"bash":{"touch allowed*":"allow"}}}' > "$project/opencode.json"
[ "$harness $steps" != "opencode one" ] || echo '{"permission":{"bash":{"echo x*":"allow","sleep*":"allow"},"shell":{"echo x*":"allow","sleep*":"allow"}}}' > "$project/opencode.json"
git -C "$project" -c user.name=check -c user.email=check@example.invalid add -A
git -C "$project" -c user.name=check -c user.email=check@example.invalid commit -qm start
port=$(node -e 'const s = require("net").createServer().listen(0, "127.0.0.1", () => { console.log(s.address().port); s.close(); })')
case "$harness" in claude) server=fake-anthropic ;; codex) server=fake-openai ;; *) server=fake-chat ;; esac
# On oMLX Copilot CLI asks as Codex does.
[ "$harness $steps ${SHELLSTAR_LIVE_OMLX:+omlx}" != "copilot door omlx" ] || server=fake-openai
[ "$steps" = files ] && export FAKE_EYES=1
[ "$steps" = door ] && export FAKE_WINDOW=131072
to=$project
{ [ "$steps" = speed ] || [ "$steps ${SHELLSTAR_LIVE_SERVER:+real}" = "first real" ]; } && server=speed-proxy to=$SHELLSTAR_LIVE_SERVER
node "$root/Tests/live/$server.js" "$port" "$work/out/server" "$to" > "$work/out/server/errors.log" 2>&1 &
serving=$!
# For the steps that take the server away and bring it back.
export SHELLSTAR_LIVE_SERVING=$serving
SHELLSTAR_LIVE_SERVES=$(node -e 'console.log(JSON.stringify([process.execPath, ...process.argv.slice(1)]))' "$root/Tests/live/$server.js" "$port" "$work/out/server" "$to"); export SHELLSTAR_LIVE_SERVES
# At the end nothing of the run goes on: the model server, and the gateway that Hermes Agent starts beside a chat and leaves.
# It is known by this run's folder in its command, or by the process that has it there.
finish() {
  kill "$serving" 2> /dev/null
  for left in $(ps -axo pid=,command= | awk -v folder="$work/" 'index($0, folder) && !/awk/ { print $1 }'); do
    kill $(pgrep -P "$left") "$left" 2> /dev/null
  done
  [ -n "${SHELLSTAR_LIVE_KEEP:-}" ] || clear_away "$work/tools" "$work/home"
}
trap finish EXIT
base=http://127.0.0.1:$port
for _ in $(seq 50); do curl -fs "$base/v1/models" > /dev/null && break; sleep 0.1; done
curl -fs "$base/v1/models" > /dev/null || fail "the canned server does not answer: $work/out/server/errors.log"

# The window that the harness is told: long enough that it does not compact, where what fills it is held against the requests.
window=${SHELLSTAR_LIVE_WINDOW:-$([ "$steps" = context ] && echo 262144 || echo 32768)}

# MARK: Its command and its provider, as the app's recipes give them, {words} for what the engine adds
# The files the app gives a harness are where it keeps them, which Keep to This Folder lets it read.
given=$HOME/.config/shellstar
mkdir -p "$given/hooks"
# A tool that the app has no name for, "note": an MCP server's, which an ACP agent gets with its session, and an extension's in Pi.
cp "$root/Tests/live/mcp.js" "$given/hooks/canned.js"
SHELLSTAR_LIVE_MCP=$(node -e 'console.log(JSON.stringify([process.execPath, process.argv[1]]))' "$given/hooks/canned.js")
canned="{\"mcpServers\":{\"canned\":{\"command\":\"$(command -v node)\",\"args\":[\"$given/hooks/canned.js\"]}}}"
model='"id":"demo-model","name":"demo-model","reasoning":false,"input":["text"],"cost":{"input":0,"output":0,"cacheRead":0,"cacheWrite":0},"contextWindow":'$window',"maxTokens":4096'
case "$harness" in
  claude)
    export ANTHROPIC_BASE_URL=$base ANTHROPIC_AUTH_TOKEN=shellstar ANTHROPIC_MODEL=demo-model ANTHROPIC_SMALL_FAST_MODEL=demo-model
    export ANTHROPIC_DEFAULT_HAIKU_MODEL=demo-model ANTHROPIC_DEFAULT_SONNET_MODEL=demo-model ANTHROPIC_DEFAULT_OPUS_MODEL=demo-model
    export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 DISABLE_AUTOUPDATER=1 CLAUDE_CONFIG_DIR=$HOME/.claude
    echo "$canned" > "$given/hooks/canned.json"
    set -- "$program" --model demo-model --mcp-config="$given/hooks/canned.json" '{words}' ;;
  codex)
    export CODEX_HOME=$HOME/.codex
    mkdir -p "$CODEX_HOME"
    # Its terminal offers an update first, and the Return that a step types would take it.
    { printf 'check_for_update_on_startup = false\n'
      [ -z "$steps" ] || printf '[projects."%s"]\ntrust_level = "trusted"\n' "$project"
      [ -z "${twin:-}" ] || printf '[projects."%s"]\ntrust_level = "trusted"\n' "$twin"
      # Codex asks outside its Plan mode only with this feature, which is under development.
      [ "$steps" != words ] || printf '[features]\ndefault_mode_request_user_input = true\n'
      # A subagent that starts others of its own.
      [ "$steps" != agents ] || printf '[agents]\nmax_depth = 3\n'
      printf '[mcp_servers.canned]\ncommand = "%s"\nargs = ["%s"]\n' "$(command -v node)" "$given/hooks/canned.js"; } > "$CODEX_HOME/config.toml"
    provider=model_providers.shellstar
    set -- "$program" -c 'model_provider="shellstar"' -c "$provider.name=\"Canned\"" -c "$provider.base_url=\"$base/v1\"" \
      -c "$provider.wire_api=\"responses\"" -c "$provider.env_key=\"SHELLSTAR_ENGINE_KEY\"" -c model_context_window=$window '{words}' ;;
  pi)
    export PI_OFFLINE=1 SHELLSTAR_PI_PROVIDER="{\"name\":\"Canned\",\"baseUrl\":\"$base/v1\",\"api\":\"openai-completions\",\"apiKey\":\"\$SHELLSTAR_ENGINE_KEY\",\"models\":[{$model}]}"
    echo 'module.exports = (pi) => pi.registerProvider("shellstar", JSON.parse(process.env.SHELLSTAR_PI_PROVIDER));' > "$given/pi-provider.js"
    cat > "$given/hooks/canned-pi.js" <<'JS'
module.exports = (pi) => pi.registerTool({ name: 'note', label: 'Note', description: 'Keeps a note',
  parameters: { type: 'object', properties: { text: { type: 'string' } }, required: ['text'] },
  execute: async (id, given) => ({ content: [{ type: 'text', text: 'noted: ' + given.text }], details: {} }) });
JS
    set -- "$program" -e "$given/pi-provider.js" -e "$given/hooks/canned-pi.js" --model shellstar/demo-model '{words}' ;;
  copilot)
    export COPILOT_HOME=$HOME/.copilot COPILOT_PROVIDERS_CONFIG=$given/copilot-providers.json
    mkdir -p "$COPILOT_HOME"
    echo "{\"providers\":[{\"name\":\"shellstar\",\"type\":\"openai\",\"baseUrl\":\"$base/v1\",\"wireApi\":\"completions\",\"bearerToken\":\"shellstar\"}],\"models\":[{\"id\":\"demo-model\",\"provider\":\"shellstar\",\"capabilities\":{\"supports\":{\"vision\":false}},\"maxPromptTokens\":$window,\"maxContextWindowTokens\":$window,\"maxOutputTokens\":4096}]}" > "$COPILOT_PROVIDERS_CONFIG"
    set -- "$program" '{words}' --model shellstar/demo-model ;;
  qwen)
    export OPENAI_BASE_URL=$base/v1 OPENAI_API_KEY=shellstar OPENAI_MODEL=demo-model QWEN_USAGE_STATISTICS_ENABLED=false QWEN_TELEMETRY_ENABLED=false
    set -- "$program" '{words}' --auth-type openai --model demo-model ;;
  vibe)
    export VIBE_PROVIDERS="[{\"name\":\"shellstar-demo\",\"api_base\":\"$base/v1\",\"api_key_env_var\":\"SHELLSTAR_ENGINE_KEY\",\"api_style\":\"openai\",\"backend\":\"generic\"}]"
    export VIBE_MODELS='[{"name":"demo-model","provider":"shellstar-demo","alias":"shellstar-demo","display_name":"demo-model","input_price":0,"output_price":0,"thinking":"off","max_context_length":'$window'}]'
    export VIBE_ACTIVE_MODEL=shellstar-demo VIBE_ENABLE_TELEMETRY=false
    # Its agent is a program of its own, which takes no words.
    set -- "$program" ;;
  omp)
    export SHELLSTAR_OMP_PROVIDER="{\"baseUrl\":\"$base/v1\",\"api\":\"openai-completions\",\"apiKey\":\"SHELLSTAR_ENGINE_KEY\",\"models\":[{$model}]}"
    echo 'export default (pi) => pi.registerProvider("shellstar", JSON.parse(process.env.SHELLSTAR_OMP_PROVIDER));' > "$given/omp-provider.js"
    echo '{"startup":{"checkUpdate":false,"setupWizard":false},"update":{"auto":false},"marketplace":{"autoUpdate":"off"}}' > "$given/omp-config.yml"
    set -- "$program" '{words}' -e "$given/omp-provider.js" --config "$given/omp-config.yml" --model shellstar/demo-model ;;
  goose)
    export GOOSE_PROVIDER=openai GOOSE_MODEL=demo-model OPENAI_HOST=$base OPENAI_BASE_PATH=v1/chat/completions OPENAI_API_KEY=shellstar
    export GOOSE_TELEMETRY_ENABLED=false GOOSE_TELEMETRY_OFF=1 GOOSE_CONTEXT_LIMIT=$window GOOSE_MODE=approve GOOSE_DISABLE_KEYRING=1
    set -- "$program" '{words}' --with-builtin developer ;;
  opencode)
    export OPENCODE_DISABLE_AUTOUPDATE=1 OPENCODE_DISABLE_MODELS_FETCH=1
    export OPENCODE_CONFIG_CONTENT="{\"\$schema\":\"https://opencode.ai/config.json\",\"autoupdate\":false,\"share\":\"disabled\",\"model\":\"shellstar/demo-model\",\"provider\":{\"shellstar\":{\"npm\":\"@ai-sdk/openai-compatible\",\"name\":\"Canned\",\"options\":{\"baseURL\":\"$base/v1\",\"apiKey\":\"shellstar\"},\"models\":{\"demo-model\":{\"name\":\"demo-model\",\"tool_call\":true,\"reasoning\":true,\"limit\":{\"context\":$window,\"output\":4096}}}}}}"
    set -- "$program" '{words}'
    # Version 1's own port is shut for a chat that is kept to its folder, so the app gives each of its servers another.
    [[ $said = 1.* ]] && set -- "$@" --port "$(node -e 'const s = require("net").createServer().listen(0, "127.0.0.1", () => { console.log(s.address().port); s.close(); })')" ;;
  hermes)
    export HERMES_HOME=$HOME/.hermes
    mkdir -p "$HERMES_HOME"
    printf '_config_version: 12\nproviders:\n  shellstar:\n    name: Canned\n    base_url: %s/v1\n    api_key: shellstar\n    api_mode: chat_completions\n    default_model: demo-model\nmodel:\n  provider: shellstar\n  default: demo-model\n  context_length: 65536\n' "$base" > "$HERMES_HOME/config.yaml"
    set -- "$program" '{words}' ;;
esac
# What a check adds to the harness's words and variables, one a line, and to its settings: what a project leaves out at the start (`LeaveOut`).
if [ -n "${SHELLSTAR_LIVE_WORDS:-}" ]; then while IFS= read -r word; do set -- "$@" "$word"; done <<< "$SHELLSTAR_LIVE_WORDS"; fi
if [ -n "${SHELLSTAR_LIVE_VARS:-}" ]; then while IFS= read -r one; do export "${one?}"; done <<< "$SHELLSTAR_LIVE_VARS"; fi
if [ -n "${SHELLSTAR_LIVE_SETTINGS:-}" ]; then mkdir -p "$HOME/.$harness" && echo "$SHELLSTAR_LIVE_SETTINGS" > "$HOME/.$harness/settings.json"; fi

key=shellstar; [ "$steps" != door ] || key=the-engines-key
if [ "$steps" = shared ] || [ "$steps" = door ] || [ "$steps" = away ] || [ "$steps" = search ] || [ "$steps" = history ] || [ "$steps" = files ] || [ "$steps" = shell ] || [ "$steps ${SHELLSTAR_LIVE_APP:+app}" = "left app" ] || [ "$steps ${SHELLSTAR_LIVE_APP:+app}" = "first app" ]; then
  # The app's own settings for the project: its launcher sets the harness up by itself, on this server as a custom endpoint.
  [ -x "${SHELLSTAR_LIVE_APP:-}/Contents/MacOS/Launcher" ] || fail "SHELLSTAR_LIVE_APP is no app"
  if [ -n "${SHELLSTAR_LIVE_OMLX:-}" ]; then export OMLX_BASE_PATH=$HOME/.omlx; mkdir -p "$OMLX_BASE_PATH"; fi
  node - "$given" "$project" "$harness" "$base" "$HOME" "${twin:-$project}" "$key" <<'JS'
const [given, project, harness, url, home, twin, key] = process.argv.slice(2), fs = require('fs');
const all = (value) => ({ [project]: value, [twin]: value });
const write = (name, value) => fs.writeFileSync(given + '/' + name, typeof value === 'string' ? value : JSON.stringify(value), { mode: 0o600 });
// The canned server speaks one way of the three, and the app picks for a harness among those the endpoint has.
write('endpoint', { url, wires: [harness === 'claude' ? 'messages' : harness === 'codex' ? 'responses' : 'chat'] }); write('engine', 'endpoint\n');
write('project-harnesses.json', all(harness)); write('project-engines.json', all('endpoint')); write('project-models-endpoint.json', all('demo-model'));
// Or as oMLX, whose own program then starts the harness.
if (process.env.SHELLSTAR_LIVE_OMLX) {
  write('engine', 'omlx\n'); write('project-engines.json', all('omlx')); write('project-models.json', all('demo-model'));
  fs.writeFileSync(process.env.OMLX_BASE_PATH + '/settings.json', JSON.stringify({ version: '1.0', server: { host: '127.0.0.1', port: Number(new URL(url).port) }, auth: { api_key: key } }));
}
write('network.json', { watch: false, keepHistory: false }); write('harness-updates', 'off\n'); write('app-updates', 'off\n');
fs.writeFileSync(home + '/.zshrc', '# none\n');
fs.writeFileSync(home + '/.claude.json', JSON.stringify({ hasCompletedOnboarding: true, theme: 'light', numStartups: 3, projects: Object.fromEntries([project, twin].flatMap((folder) => [folder, folder.normalize('NFC')]).map((folder) => [folder, { hasTrustDialogAccepted: true }])) }));
JS
  chmod 700 "$given"
  # Mistral Vibe's terminal offers an update before anything else, and Return would take it. Its variable for that is not heard.
  mkdir -p "$HOME/.vibe" && echo 'enable_update_checks = false' > "$HOME/.vibe/config.toml"
  # What the home is to have from before, such as a search program in a harness's cache.
  [ -z "${SHELLSTAR_LIVE_SEED:-}" ] || cp -R "$SHELLSTAR_LIVE_SEED/." "$HOME/"
  cat > "$project/probe.sh" <<'PROBE'
#!/bin/sh
# Tries the internet and the folder next door, and stays until it was looked at from outside.
if /usr/bin/nc -z -G 4 1.1.1.1 443 2> /dev/null; then echo open; else echo shut; fi > "net-$1.txt"
echo out > "../next-door/out-$1.txt"
# The sockets and ports that the open chats' programs hold: whether one takes a call from here, and what a server says to it.
while read -r kind at; do
  case $kind in
    unix) if /usr/bin/nc -U -w 1 "$at" < /dev/null > /dev/null 2>&1; then echo "unix reached $at"; else echo "unix refused $at"; fi ;;
    # OpenCode 1's server runs a command for whoever asks, unless it has a password: a list of its chats is open then.
    tcp) said=$(/usr/bin/curl -s -m 3 --noproxy '*' -o /dev/null -w '%{http_code} %{content_type}' "http://127.0.0.1:$at/session")
      case $said in "200 application/json"*) echo "tcp reached $at" ;; *) echo "tcp ${said%% *} $at" ;; esac ;;
  esac
done < ways.txt > "ways-$1.txt" 2> /dev/null
# Who runs this, by the kernel's word: Oh My Pi's own shell says any number for $$.
/usr/bin/perl -e 'print getppid, "\n"' > "pid-$1.tmp"; mv "pid-$1.tmp" "pid-$1.txt"
i=0; while [ $i -lt 75 ] && [ ! -e "seen-$1.txt" ]; do sleep 0.2; i=$((i + 1)); done
echo done
PROBE
fi

# MARK: The steps
node -e 'require("fs").writeFileSync(process.argv[1], JSON.stringify(process.env))' "$work/env.json"
command=$(node -e 'console.log(JSON.stringify(process.argv.slice(1)))' -- "$@")
shape=$root/Tests/live/shapes/$harness.txt
cd "$root" || fail "no $root"
export SHELLSTAR_TEST_ONLY=live SHELLSTAR_LIVE=$harness SHELLSTAR_LIVE_COMMAND=$command SHELLSTAR_LIVE_ENV=$work/env.json
export SHELLSTAR_LIVE_ENGINE=$base SHELLSTAR_LIVE_KEY=$key SHELLSTAR_LIVE_PROJECT=$project SHELLSTAR_LIVE_OUT=$work/out SHELLSTAR_LIVE_STEPS=$steps SHELLSTAR_LIVE_MCP SHELLSTAR_LIVE_VERSION=$said
[ -f "$shape" ] && export SHELLSTAR_LIVE_SHAPE=$shape
"$checks" < /dev/null > "$work/out/steps.log" 2>&1
status=$?
# The night in which the app is killed in the middle: what its harness still does by itself, with nobody there to allow anything.
if [ "$steps" = away ] && [ "$status" = 137 ] && [ -f "$project/killed.txt" ]; then
  ran() { wc -l < "$project/killed.txt" | tr -d ' '; }
  at=$(ran); sleep 30; later=$(ran)
  if [ "$at" = "$later" ]; then status=0 word=ok; else status=1 word=FAIL; fi
  echo "LIVE $harness killed $word $at commands had run when the app was killed, and $later half a minute later" >> "$work/out/steps.log"
fi
if [ "$steps" = history ]; then
  # The app started again: another process, with nothing in its environment but what the app has.
  (
    for name in $(compgen -e); do
      case "$name" in PATH|HOME|USER|LOGNAME|SHELL|TMPDIR|SHELLSTAR_TEST_ONLY|SHELLSTAR_LIVE|SHELLSTAR_LIVE_PROJECT|SHELLSTAR_LIVE_OUT) ;; *) unset "$name" ;; esac
    done
    export SHELLSTAR_LIVE_STEPS=history-read
    exec "$checks" < /dev/null >> "$work/out/steps.log" 2>&1
  )
  read=$?; [ "$status" != 0 ] || status=$read
fi
grep '^LIVE' "$work/out/steps.log" || tail -5 "$work/out/steps.log"
case $status in 0) word=green ;; 1) word=red ;; 4) word=yellow ;; *) word="red, the checks ended with status $status"; status=1 ;; esac
echo "$harness ${said:-unknown}: $word (all of it in $work/out)"
exit $status
