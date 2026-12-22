# Sourced by run.sh, for Hermes Agent and OpenClaw, which only oMLX's launcher sets up: an oMLX of this check's own, with its own
# settings and a copy of a small model under the canned model's name, behind front.js.
O=$H/.omlx; CLI=/Applications/oMLX.app/Contents/MacOS/omlx-cli; FRONT=$((PORT + 5)); OWN=$((PORT + 4))
SMALL=${LIVE_MODEL:-$REAL/.omlx/models/Qwen3-4B-Instruct-2507-4bit}
if ! nc -z 127.0.0.1 $OWN 2>/dev/null; then
  mkdir -p $O $R/models; [ -d $R/models/demo-model ] || cp -cR "$SMALL" $R/models/demo-model
  job $L-omlx /usr/bin/env HOME=$H $CLI serve --base-path $O --model-dir $R/models --port $OWN --api-key live-test --headless
  job $L-front $(PATH=$PROGRAMS command -v node) $R/front.js $FRONT $PORT $OWN
  for i in {1..80}; do nc -z 127.0.0.1 $OWN 2>/dev/null && nc -z 127.0.0.1 $FRONT 2>/dev/null && break; sleep .5; done; sleep 1
fi
# What omlx-cli and the app read of oMLX: the front's port, and the key made up above.
/usr/bin/python3 -I - $O/settings.json $FRONT <<'P'
import json,os,sys
p,port=sys.argv[1:]; d=json.load(open(p)) if os.path.exists(p) else {}
d.setdefault("server",{}).update(host="127.0.0.1",port=int(port)); d.setdefault("auth",{})["api_key"]="live-test"; json.dump(d,open(p,"w"))
P
chmod 600 $O/settings.json
