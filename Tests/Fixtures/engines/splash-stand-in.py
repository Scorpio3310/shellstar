#!/usr/bin/python3
"""A stand-in for Splash's program: `list` and `serve` as Splash 1.9.3's sources have them, without a model.

Beside it lie `list.txt`, which `list` prints, `behave.json`, which says how a model's start goes, `calls.txt`, a line for each call, and
`runtime`, the folder of locks and records (install/launcher.py, `serve`; server/serve_record.py). A server holds its port's lock for as long
as it runs, writes its record in phases, answers what server/server.py answers, and ends with SIGINT, SIGTERM, or the process that
SPLASH_APP_PID names. `behave.json` has for a model any of: "load", the seconds until it is ready; "failure", the record's failure; "quit",
an exit status without a word; "late", the seconds that a login shell and Python take before there is a lock, and "lost", with which that shell
keeps a Ctrl+C to itself; "slow", the seconds that its engine takes to stop, while the server answers nobody and its record still says "ready"; "deaf", which ignores the end of that process; "most", the longest context window that fits; "status", what /status adds. So does `status.json`, at once.
A model that a request had load its weights again is a line in `woken.txt`.
"""
import fcntl, json, os, select, signal, sys, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

here = os.path.dirname(os.path.abspath(sys.argv[0]))
words = sys.argv[1:]


def named(flag):
    return words[words.index(flag) + 1] if flag in words else None


with open(os.path.join(here, "calls.txt"), "a") as calls:
    calls.write(" ".join(words) + "\n")
if words[:1] == ["list"]:
    try:
        print(open(os.path.join(here, "list.txt")).read(), end="")
    except OSError:
        print("No installed models.")
    raise SystemExit(0)
if words[:1] != ["serve"]:
    raise SystemExit(2)

model, port = named("--model"), int(named("--port") or 8000)
try:
    behave = json.load(open(os.path.join(here, "behave.json"))).get(model, {})
except OSError:
    behave = {}
if behave.get("lost"):
    signal.signal(signal.SIGINT, signal.SIG_IGN)
time.sleep(behave.get("late", 0))
runtime = os.path.join(here, "runtime")
os.makedirs(runtime, exist_ok=True)
lock = open(os.path.join(runtime, f"serve-{port}.lock"), "a+")
try:
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError:
    print("error: Splash is already serving", file=sys.stderr)
    raise SystemExit(1)
lock.seek(0)
lock.truncate()
json.dump({"pid": os.getpid(), "model": model, "port": port, "host": "127.0.0.1"}, lock)
lock.flush()


def record(phase, **more):
    path = os.path.join(runtime, f"serve-{port}.json")
    with open(path + ".new", "w") as file:
        json.dump({"pid": os.getpid(), "phase": phase, **more}, file, separators=(",", ":"))
    os.replace(path + ".new", path)


def ends(*_):
    if behave.get("slow") and "server" in globals():
        server.socket.close()
        time.sleep(behave["slow"])
    os._exit(0)


signal.signal(signal.SIGINT, ends)
signal.signal(signal.SIGTERM, ends)
app = os.environ.get("SPLASH_APP_PID")
if app and not behave.get("deaf"):

    def watch():
        queue = select.kqueue()
        event = select.kevent(int(app), filter=select.KQ_FILTER_PROC, flags=select.KQ_EV_ADD | select.KQ_EV_ONESHOT, fflags=select.KQ_NOTE_EXIT)
        try:
            queue.control([event], 1, None)
        except OSError:
            pass
        os._exit(0)

    threading.Thread(target=watch, daemon=True).start()

state = {"released": False, "restoring": False}
state.update(behave.get("status", {}))


class Answers(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def say(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path in ("/health", "/ready"):
            self.say(200, {"status": "ok"})
        elif self.path == "/v1/models":
            entry = {"id": model, "object": "model", "created": 0, "owned_by": "splash", "max_model_len": 131072, "context_length": 131072, "vision": True,
                     "input_modalities": ["text", "image"], "limits": {"images": 64}, "reasoning": {"thinks": True, "efforts": ["low", "high", "xhigh"], "default": "high", "off": True}}
            entry.update(behave.get("model", {}))
            self.say(200, {"object": "list", "data": [entry], "models": []})
        elif self.path == "/status":
            # What a check has it say from now on.
            try:
                state.update(json.load(open(os.path.join(here, "status.json"))))
            except (OSError, ValueError):
                pass
            self.say(200, {"active_requests": state.get("active", []), "weights": {"released": state["released"], "restoring": state["restoring"], "idle_release_seconds": 600},
                           "metrics": state.get("metrics", {}), "memory_actual": {"current_bytes": 0 if state["released"] else 21474836480, "peak_bytes": 22548578304}, "instance": {"pid": os.getpid(), "model": model, "port": port}})
        else:
            self.say(404, {"error": {"message": "not found", "code": "not_found"}})

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if self.path == "/v1/memory/release":
            if state.get("active"):
                return self.say(409, {"error": {"message": "the engine is serving requests", "code": "engine_busy"}})
            state["released"] = True
            self.say(200, {"released": True, "weights": {"released": True, "restoring": False}})
        elif self.path == "/v1/completions" and body != b"[]":
            state["released"] = False
            open(os.path.join(here, "woken.txt"), "a").write(model + "\n")
            self.say(200, {"choices": [{"text": "a"}]})
        elif self.path in ("/v1/messages", "/v1/responses", "/v1/chat/completions", "/v1/completions"):
            self.say(400, {"error": {"message": "the request body must be a JSON object", "code": "invalid_request_error"}})
        else:
            self.say(404, {"error": {"message": "not found", "code": "not_found"}})


record("starting")
if "quit" in behave:
    os._exit(behave["quit"])
time.sleep(behave.get("load", 0) / 3)
wanted = int(named("--max-context") or 0)
if "most" in behave and wanted > behave["most"]:
    record("failed", failure={"kind": "context_budget", "bound": "device_memory", "required_bytes": 0, "budget_bytes": 0, "plan_context_tokens": behave["most"], "message": "the context does not fit"})
    os._exit(1)
if wanted:
    behave["model"] = {**behave.get("model", {}), "max_model_len": wanted, "context_length": wanted}
if "failure" in behave:
    record("failed", failure=behave["failure"])
    os._exit(1)
server = ThreadingHTTPServer(("127.0.0.1", port), Answers, bind_and_activate=False)
server.allow_reuse_address = True
server.server_bind()
server.server_activate()
record("loading")
time.sleep(behave.get("load", 0) / 3)
record("warming", warmup={"steps_done": 1, "steps": 2})
time.sleep(behave.get("load", 0) / 3)
record("ready")
server.serve_forever()
