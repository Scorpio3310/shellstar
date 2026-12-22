#!/bin/bash
# Which harness takes a first message as it starts (Harness.first), in a virtual machine: each in a terminal of its own, with
# a home of its own and a canned model, and four messages: a plain one, one that begins with a dash and has quotes, a second
# line and a "$HOME", one that begins with "@", and one with a slash in it. A line says whether the model got it, whether
# word for word, and whether the harness stays open.
#
#   Tests/FirstMessage/first.sh --stage FOLDER [APP]    on the Mac that built: the app and these scripts into FOLDER
#   FOLDER/first.sh HARNESS…                            in the virtual machine, as the app's helper starts them
#   VIA=omlx FOLDER/first.sh HARNESS…                   as oMLX's own launcher starts them, with an oMLX of this check's own
#   FOLDER/first.sh --down                              takes its folder there away
#
# Everything is in ~/shellstar-check/first: no harness reads or writes the account's home. Never run it on a Mac with chats of
# one's own.
S=$(cd "$(dirname "$0")" && pwd)
if [ "${1:-}" = --stage ]; then
  root=$(cd "$S/../.." && pwd); to=$2; app=${3:-$(ls -d "$root"/build/Shellstar-*.app | tail -1)}
  mkdir -p "$to" && ditto -c -k --keepParent "$app" "$to/app.zip" && cp "$S"/first.* "$S"/../BrowserHarness/{canned.js,front.js,omlx.sh} "$to/"
  echo "In the virtual machine: $to/first.sh"; exit
fi
R=$HOME/shellstar-check/first; H=$R/home; PORT=18610; REAL=$HOME; L=si.shellstar.check.first; ME=gui/$(id -u)
# Its own jobs, and what a harness left running in the background, as Hermes Agent's runtime: only a job whose file is in here.
stop() {
  local l; for l in $L-omlx $L-front $(launchctl list | awk '{print $3}' | grep -iE 'hermes|openclaw'); do
    launchctl print $ME/$l 2>/dev/null | grep -qF "path = $R/" && launchctl bootout $ME/$l 2>/dev/null
  done
}
[ "${1:-}" = --down ] && { stop; chmod -R u+w "$R" 2>/dev/null; rm -rf "$R"; exit; }
mkdir -p $R/{logs,project,run} $H/.config/shellstar $H/.vibe $H/.hermes; chmod 700 $H/.config/shellstar
[ -d $R/Shellstar.app ] || { ditto -x -k "$S/app.zip" $R/ && mv $R/Shellstar-*.app $R/Shellstar.app; }
PROGRAMS=$REAL/.local/bin:$REAL/.npm-global/bin:/usr/bin:/bin:/usr/sbin:/sbin
echo "export PATH=$PROGRAMS" > $H/.zprofile; cp $H/.zprofile $H/.zshrc
echo '{"hasCompletedOnboarding":true,"theme":"light","numStartups":3,"projects":{"'$R/project'":{"hasTrustDialogAccepted":true}}}' > $H/.claude.json
echo 'enable_update_checks = false' > $H/.vibe/config.toml
echo '{"url":"http://127.0.0.1:'$PORT'","wires":["messages","responses","chat"]}' > $H/.config/shellstar/endpoint; echo endpoint > $H/.config/shellstar/engine
( cd $R/project; [ -d .git ] || { git init -q; echo '# Shop' > README.md; git add -A; git -c user.name=Test -c user.email=t@example.invalid commit -qm first; } )
rm -rf $R/bodies; mkdir -p $R/bodies
BODIES=$R/bodies PATH=$PROGRAMS node "$S/canned.js" $PORT $R/logs/canned.log & canned=$!
trap 'kill $canned 2>/dev/null; stop' EXIT; sleep 1
if [ "${VIA:-}" = omlx ]; then
  job() { # LABEL words…: a launchd job of this check's own
    local l=$1; shift
    /usr/bin/python3 -I -c 'import plistlib,sys; plistlib.dump({"Label":sys.argv[1],"ProgramArguments":sys.argv[3:],"RunAtLoad":True,"StandardErrorPath":sys.argv[2],"StandardOutPath":sys.argv[2]}, open(sys.argv[2]+".plist","wb"))' $l $R/run/$l "$@"
    launchctl bootout $ME/$l 2>/dev/null; sleep .2; launchctl bootstrap $ME $R/run/$l.plist
  }
  cp "$S/front.js" $R/front.js; . "$S/omlx.sh"
fi
VIA=${VIA:-} /usr/bin/python3 -I "$S/first.py" $R $PROGRAMS "$@"
