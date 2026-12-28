#!/bin/bash
# first-model.sh [--rows] [FILE]: before a release, by hand: whether every row of Sources/FirstModel.swift still holds. It asks Hugging Face
# and Ollama's registry for names, sizes and licences, downloads no model, and changes nothing. Tests/run.sh never starts it, as it asks the
# internet. A line for each thing, and 1 at the end when one is off. --rows only says which rows it reads, and asks
# nobody.
#
# What it can't tell: whether a row is still the right one. When the month there isn't this one, read the four rules over the table again for
# each row, then set the month by hand. What a Mac gets under a name of Ollama's is on the model's page there, beside its other sizes.
# FIRST_MODEL_HUB and FIRST_MODEL_REGISTRY name other servers, for the checks.
set -euo pipefail
cd "$(dirname "$0")/.."
exec /usr/bin/python3 -I - "$@" <<'PY'
import datetime, json, os, re, sys, urllib.error, urllib.request

words = sys.argv[1:]
listing = "--rows" in words
path = next((word for word in words if not word.startswith("--")), "Sources/FirstModel.swift")
hub = os.environ.get("FIRST_MODEL_HUB", "https://huggingface.co")
registry = os.environ.get("FIRST_MODEL_REGISTRY", "https://registry.ollama.ai")
source = open(path, encoding="utf-8").read()
licences = {"apache-2.0": "Apache 2.0", "mit": "MIT"}
texts = {"Apache 2.0": ("Apache License", "Version 2.0"), "MIT": ("MIT License",)}
off = 0


def say(good, line):
    global off
    off += not good
    print(("ok   " if good else "OFF  ") + line)


def ask(url):
    """The answer to a question for a few kilobytes: never more, so that no model can come by mistake."""
    with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "curl/8"}), timeout=30) as answer:
        data = answer.read(4_000_001)
    if len(data) > 4_000_000:
        raise ValueError("an answer of more than 4 MB")
    return data


def close(a, b):
    return abs(a - b) <= b * 0.02


rows = []
for line in source.splitlines():
    if not re.match(r'\s*FirstModel\(\d', line):
        continue
    text = r'"([^"]*)"'
    found = re.search(r'FirstModel\((\d+) \.\.< (\d+|\.max), ' + text + ', by: ' + text + r'(?:, ' + text + r')?, omlx: (?:FirstModel\.)?(?:Build|\.init)\(' + text
                      + r', ([\d.]+)\), ollama: (?:FirstModel\.)?(?:Build|\.init)\(' + text + r', ([\d.]+)(?:, mac: ' + text + r')?\)', line)
    if not found:
        say(False, "a row that this script can't read: " + line.strip()[:90])
        continue
    low, high, name, maker, licence, omlx, large, tag, small, mac = found.groups()
    rows.append(dict(low=low, high=high, name=name, maker=maker, licence=licence or "Apache 2.0", omlx=omlx, size=float(large), tag=tag, about=float(small), mac=mac))
if listing:
    for row in rows:
        print("\t".join([row["name"], row["omlx"], row["tag"]]))
    sys.exit(1 if off else 0)

for row in rows:
    print(f"\n{row['name']}, from {row['low']} GB")
    try:
        found = json.loads(ask(f"{hub}/api/models/{row['omlx']}?blobs=true"))
        size = sum(part.get("size") or 0 for part in found.get("siblings", [])) / 1e9
        say(close(row["size"], size), f"{row['omlx']}: {size:.1f} GB, {row['size']} here")
        chain = [found]
        base = (found.get("cardData") or {}).get("base_model")
        if base:
            chain.append(json.loads(ask(f"{hub}/api/models/{base if isinstance(base, str) else base[0]}")))
        for one in chain:
            licence = licences.get((one.get("cardData") or {}).get("license"), "another licence")
            say(licence == row["licence"], f"{one.get('id')}: {licence}, {row['licence']} here")
        say(not found.get("gated") and not found.get("private") and not found.get("disabled"), "downloads without a sign-in")
    except (urllib.error.URLError, ValueError, OSError) as fault:
        say(False, f"{row['omlx']}: {fault}")
    library, tag = row["tag"].split(":")
    try:
        json.loads(ask(f"{registry}/v2/library/{library}/manifests/{tag}"))
        say(True, f"{row['tag']} is in Ollama's library")
        layers = json.loads(ask(f"{registry}/v2/library/{library}/manifests/{row['mac'] or tag}"))["layers"]
        size = sum(layer["size"] for layer in layers) / 1e9
        say(close(row["about"], size), f"{library}:{row['mac'] or tag}, the build for a Mac: {size:.1f} GB, {row['about']} here")
        papers = [ask(f"{registry}/v2/library/{library}/blobs/{layer['digest']}").decode("utf-8", "replace") for layer in layers if layer["mediaType"].endswith(".license")]
        say(any(all(word in paper for word in texts[row["licence"]]) for paper in papers), f"its licence there is {row['licence']}")
    except (urllib.error.URLError, KeyError, ValueError, OSError) as fault:
        say(False, f"{row['tag']}: {fault}")

print()
month = re.search(r"static let month = \(year: (\d+), month: (\d+)\)", source)
today = datetime.date.today()
if month and (int(month[1]), int(month[2])) != (today.year, today.month):
    print(f"The table is of {month[1]}-{int(month[2]):02}: read the four rules again for each row, then set the month.")
print(f"{len(rows)} rows, " + (f"{off} off" if off else "all hold"))
sys.exit(1 if off else 0)
PY
