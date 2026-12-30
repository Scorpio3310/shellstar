#!/usr/bin/python3
"""A stand-in for Splash's installer (install/models.py of 1.9.3): `prepare --json-progress`, `component` and `remove`, with the lines of JSON
that they print, and without a request to anybody. What it has fetched it writes into `list.txt`, which the other stand-in lists, and links in
`models`. `installer.json` beside `install` says how it goes: "wait", the seconds between two lines; "error", the event it ends with.
"""
import json, os, signal, sys, time

root = os.path.dirname(os.path.dirname(os.path.abspath(sys.argv[0])))
words = sys.argv[1:]


def named(flag):
    return words[words.index(flag) + 1] if flag in words else None


def say(**event):
    print(json.dumps(event), flush=True)


with open(os.path.join(root, "calls.txt"), "a") as calls:
    calls.write("models " + " ".join(words) + "\n")
try:
    behave = json.load(open(os.path.join(root, "installer.json")))
except OSError:
    behave = {}
signal.signal(signal.SIGINT, lambda *_: os._exit(130))
listed = os.path.join(root, "list.txt")
part = os.path.join(root, "part.txt")
model = named("--model") or named("--repo")


def lines():
    try:
        return open(listed).read().splitlines()
    except OSError:
        return []


if "remove" in words:
    if "error" in behave:
        say(event="error", **behave["error"])
        raise SystemExit(1)
    left = [line + "\n" for line in lines() if not line.startswith(model + " ")]
    with open(listed, "w") as file:
        file.writelines(left)
    os.makedirs(os.path.join(root, "models", str(time.time_ns())))
    say(event="removed", bytes=20320000000)
    raise SystemExit(0)

total = 20_000_000_000
try:
    done = int(open(part).read())
except (OSError, ValueError):
    done = 0
print("Splash prepares the model", flush=True)
while done < total:
    done += 5_000_000_000
    say(event="download", repo=model, done=done, total=total)
    with open(part, "w") as file:
        file.write(str(done))
    if "error" in behave and done >= 10_000_000_000:
        say(event="error", **behave["error"])
        raise SystemExit(1)
    time.sleep(behave.get("wait", 0.02))
os.remove(part)
if "component" in words:
    path = os.path.join(root, "draft")
    os.makedirs(path, exist_ok=True)
    say(event="component", kind="draft", repo=model, path=path)
    raise SystemExit(0)
say(event="download", repo="incoai/draft", done=2_000_000_000, total=2_000_000_000)
with open(listed, "a") as file:
    file.write(model + "  20.32 GB  0f6074d4fb75\n")
os.makedirs(os.path.join(root, "models", str(time.time_ns())))
say(event="prepared", outcome="installed")
