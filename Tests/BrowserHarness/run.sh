#!/bin/bash
# The browser in each harness, in a virtual machine: a table of every situation (Tests/BrowserLiveTests.swift).
#
#   Tests/BrowserHarness/run.sh --stage FOLDER [APP]      on the Mac that built: the app, the checks and these scripts into FOLDER
#   FOLDER/run.sh HARNESS…                                in the virtual machine: a table for each (all of them without a name)
#   FOLDER/run.sh --down                                  stops what it started there, and takes its folder away
#
# LIVE_VIEWS=chat or terminal, LIVE_ONLY=killed,blocked (rows; also circle, for the same click seven times and what is said of it; with LIVE_WATCH=true also ports, for what is shut on this Mac, and sites, for its own names and a site let through, with LIVE_NAME=a name of /etc/hosts), LIVE_LIMIT=170 (seconds for one harness), LIVE_BODIES=1 (keeps
# every request), LIVE_WIRE=1 (no window, a made-up page: all harnesses in a minute), LIVE_SHELL='export …' (a line
# more in the person's shell file, such as a proxy), LIVE_WATCH=true (the chats go through the app's own proxy, as at first), LIVE_TAP=1 (what the app and an ACP
# agent say to each other, with the times, in tap/logs, and what the agent's program does when it falls silent), LIVE_RECORD=1 (with LIVE_WIRE, an ACP agent's
# messages in logs/HARNESS.wire.jsonl, as Tests/Fixtures/acp has them). The harnesses have to be installed; the model is canned (canned.js). Everything is in ~/shellstar-check/br-harness:
# a home of its own, so no harness reads or writes the account's. Never run it on a Mac with chats of one's own.
set -uo pipefail
S=$(cd "$(dirname "$0")" && pwd)
if [ "${1:-}" = --stage ]; then
  root=$(cd "$S/../.." && pwd); to=$2; app=${3:-$(ls -d "$root"/build/Shellstar-*.app | tail -1)}
  mkdir -p "$to"; rm -rf "$to/Shellstar.app"; ditto "$app" "$to/Shellstar.app"; cp "$root/build/SwiftTests" "$S/run.sh" "$S/canned.js" "$S/front.js" "$S/omlx.sh" "$S/tap.py" "$to/"
  echo "In the virtual machine: $to/run.sh"; exit
fi
R=$HOME/shellstar-check/br-harness; H=$R/home; PORT=${LIVE_PORT:-18590}; L=si.shellstar.check.br-harness; REAL=$HOME; ME=gui/$(id -u)
PROGRAMS=$REAL/.local/bin:$REAL/.npm-global/bin:/usr/bin:/bin:/usr/sbin:/sbin
# The background programs a harness left (Oh My Pi's daemon, Hermes Agent's gateway): only those whose home is this check's own.
left() { ps -axEww -o pid=,command= | while read -r p rest; do case " $rest " in *" HOME=$H "*) case " $rest" in *run.sh*|*SwiftTests*|*canned.js*|*front.js*|*omlx*) ;; *) kill "$p" 2>/dev/null && echo "stopped $p ${rest%% HOME=*}" | cut -c1-100 >&2 ;; esac ;; esac; done; }
if [ "${1:-}" = --down ]; then
  for l in $L $L-run $L-front $L-omlx; do launchctl bootout $ME/$l 2>/dev/null; done
  # Hermes Agent's gateway is a launchd job too: only those that launchd was given from this check's own home.
  for l in $(launchctl list | awk '$3 ~ /^com\.nousresearch\.hermes\./ {print $3}'); do
    launchctl print $ME/$l 2>/dev/null | grep -q "path = $H/" && launchctl bootout $ME/$l 2>/dev/null
  done
  # Vibe makes the files of its plugins read-only.
  left; [ ! -d "$R" ] || chmod -R u+w "$R"; rm -rf "$R"; exit
fi
mkdir -p $R/{logs,project,run,bodies,chats} $H/.config/shellstar $H/.hermes; chmod 700 $H/.config/shellstar
# The newest build and scripts from the folder this is in.
rsync -a --delete "$S/Shellstar.app/" $R/Shellstar.app/; for f in SwiftTests canned.js front.js; do cmp -s "$S/$f" $R/$f || cp "$S/$f" $R/$f; done
echo "export PATH=$PROGRAMS" > $H/.zprofile; cp $H/.zprofile $H/.zshrc; [ -z "${LIVE_SHELL:-}" ] || echo "$LIVE_SHELL" >> $H/.zshrc
rm -rf $R/tap; [ -z "${LIVE_TAP:-}" ] || { mkdir -p $R/tap/logs; for p in opencode copilot qwen goose omp hermes; do cp "$S/tap.py" $R/tap/$p; done; chmod +x $R/tap/*; PROGRAMS=$R/tap:$PROGRAMS; echo "export PATH=$PROGRAMS" >> $H/.zshrc; }
[ -f $H/.claude.json ] || echo '{"hasCompletedOnboarding":true,"theme":"light","numStartups":3,"projects":{"'$R/project'":{"hasTrustDialogAccepted":true}}}' > $H/.claude.json
C=$H/.config/shellstar
echo '{"url":"http://127.0.0.1:'$PORT'","wires":["messages","responses","chat"]}' > $C/endpoint
echo '{"watch":'${LIVE_WATCH:-false}',"keepHistory":false}' > $C/network.json; echo off > $C/harness-updates; echo off > $C/app-updates
job() { # LABEL words…: a launchd job of this check's own
  local l=$1; shift
  /usr/bin/python3 -I -c 'import plistlib,sys; plistlib.dump({"Label":sys.argv[2],"ProgramArguments":sys.argv[4:],"RunAtLoad":True,"StandardErrorPath":sys.argv[3],"StandardOutPath":sys.argv[3],"EnvironmentVariables":dict(x.split("=",1) for x in sys.argv[1].split(";") if x)}, open(sys.argv[3]+".plist","wb"))' "${JOBENV:-}" $l $R/run/$l "$@"
  launchctl bootout $ME/$l 2>/dev/null; sleep .2; launchctl bootstrap $ME $R/run/$l.plist
}
: > $R/run/canned.log; rm -f $R/bodies/*
JOBENV="${LIVE_BODIES:+BODIES=$R/bodies}" job $L $(PATH=$PROGRAMS command -v node) $R/canned.js $PORT $R/run/canned.log
for i in {1..40}; do nc -z 127.0.0.1 $PORT 2>/dev/null && break; sleep .1; done
[ $# -gt 0 ] || set -- claude codex opencode copilot vibe pi omp qwen goose hermes openclaw
for h in "$@"; do
  # A project of its own for each run, and nothing kept of what was allowed for good in the last one: Claude Code keeps
  # that in the project, Goose, Qwen Code and Copilot CLI in their own settings.
  rm -f $H/.config/goose/permission*.yaml $H/.qwen/settings.json $H/.copilot/permissions-config.json
  ( rm -rf $R/project; mkdir -p $R/project; cd $R/project && { [ -d .git ] || { git init -q; echo '# Shop' > README.md; git add -A; git -c user.name=Test -c user.email=t@example.invalid commit -qm first; }; } )
  left 2>/dev/null
  # Vibe's terminal offers an update before anything else, and Return would take it.
  [ $h != vibe ] || { mkdir -p $H/.vibe; rm -f $H/.vibe/cache.toml; touch $H/.vibe/config.toml; grep -q '^enable_update_checks' $H/.vibe/config.toml || { echo 'enable_update_checks = false'; cat $H/.vibe/config.toml; } > $R/run/vibe.toml && [ -s $R/run/vibe.toml ] && cp $R/run/vibe.toml $H/.vibe/config.toml; }
  case $h in hermes|openclaw) kind=omlx; . "$S/omlx.sh" ;; *) kind=endpoint ;; esac
  echo $kind > $C/engine
  /usr/bin/python3 -I - $C $R/project $h $kind <<'P'
import json,sys,time
c,p,h,k=sys.argv[1:]
for n,v in (('project-harnesses.json',h),('project-engines.json',k),('project-models-endpoint.json','demo-model'),('project-models.json','demo-model')): json.dump({p:v},open(f'{c}/{n}','w'))
open(f'{c}/recent-folders','w').write(f'{int(time.time())}\t{p}\n')
P
  : > $R/run/canned.log; : > $R/logs/$h.log; rm -f $R/run/rc $R/logs/$h.wire.jsonl
  # As a job of the signed-in account's own session: a program started over VMPal's tools or ssh has no window server.
  { echo '#!/bin/bash'; printf '%q ' /usr/bin/env -i HOME=$H CFFIXED_USER_HOME=$H USER=$USER LOGNAME=$USER TMPDIR=$TMPDIR SHELL=/bin/zsh LANG=en_US.UTF-8 PATH=$PROGRAMS SHELLSTAR_CONFIG_DIR=$C SHELLSTAR_CHATS_DIR=$R/chats SHELLSTAR_TEST_ONLY=$([ -n "${LIVE_WIRE:-}" ] && echo browser-wire || echo browser-live) \
      SHELLSTAR_HELPER=$R/Shellstar.app/Contents/MacOS/Launcher SHELLSTAR_LIVE_HARNESS=$h SHELLSTAR_LIVE_PROJECT=$R/project SHELLSTAR_LIVE_APP=$R/Shellstar.app SHELLSTAR_LIVE_LOG=$R/run/canned.log \
      SHELLSTAR_LIVE_PORT=$PORT ${LIVE_VIEWS:+SHELLSTAR_LIVE_VIEWS=$LIVE_VIEWS} ${LIVE_ONLY:+SHELLSTAR_LIVE_ONLY=$LIVE_ONLY} ${LIVE_LIMIT:+SHELLSTAR_LIVE_LIMIT=$LIVE_LIMIT} \
      ${LIVE_WATCH:+SHELLSTAR_LIVE_WATCH=$LIVE_WATCH} ${LIVE_NAME:+SHELLSTAR_LIVE_NAME=$LIVE_NAME} ${LIVE_RECORD:+SHELLSTAR_LIVE_RECORD=$R/logs/$h.wire.jsonl} ${LIVE_PATIENCE:+SHELLSTAR_LIVE_PATIENCE=$LIVE_PATIENCE} $R/SwiftTests; echo "< /dev/null > $R/logs/$h.log 2>&1"; echo "echo \$? > $R/run/rc"; } > $R/run/live.sh
  job $L-run /bin/bash $R/run/live.sh
  shown=0; for ((i = 0; i < 2 * ${LIVE_LIMIT:-170} + 40; i++)); do
    lines=$(grep -ac '^LIVE' $R/logs/$h.log); ((lines > shown)) && grep -a '^LIVE' $R/logs/$h.log | sed -n "$((shown + 1)),${lines}p" | cut -c1-${W:-520}; shown=$lines
    [ -f $R/run/rc ] && [ $lines = $(grep -ac '^LIVE' $R/logs/$h.log) ] && break; sleep .5
  done
  launchctl bootout $ME/$L-run 2>/dev/null; rc=$(cat $R/run/rc 2>/dev/null || echo 99); cp $R/run/canned.log $R/logs/$h.model.jsonl
  [ $rc -le 1 ] || { echo "LIVE $h ended with $rc"; grep -av '^LIVE' $R/logs/$h.log | tail -5 | cut -c1-300; }
done
