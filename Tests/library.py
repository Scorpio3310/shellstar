"""What the checks leave in the person's ~/Library: nothing that a run adds to.

macOS keeps some things of a program there by its name, outside whatever home or folder a check gives it: settings,
WebKit's stores, caches. Each program of the checks may have its own of these, which are the same ones at every run.
Anything else of ours that a run adds stays there for good, and so there is one more after each run.

    /usr/bin/python3 -B Tests/library.py list > <file>     before the run: what of ours is there
    /usr/bin/python3 -B Tests/library.py check <file>      after it: fails when there is more

Only names are read. Another copy of the checks may run on the same Mac from other sources: a name that is made up with
a UUID, and whose beginning is nowhere in these sources, is told and not held against this run.
"""
import re
import sys
import time
from pathlib import Path

LIBRARY = Path.home() / "Library"
FOLDERS = ["Preferences", "WebKit", "Caches", "HTTPStorages", "Application Support", "Logs", "LaunchAgents"]
# The one program of the checks, under the name of each of its groups too (see link_checks in Tests/parallel.py).
OWN = re.compile(r"SwiftTests(-\w+)?(\.plist.*|\.binarycookies)?")
# The installed app's, which may be running beside the checks.
APP = "io.github.scorpio3310.shellstar"


def names(folder):
    try:
        return [entry.name for entry in folder.iterdir()]
    except OSError:
        return []


def made_here(entry):
    """Whether these sources can have made it: the words before a UUID stand in them as they are."""
    name = entry.rsplit("/", 1)[1]
    words = re.split(r"[0-9A-Fa-f]{8}-(?:[0-9A-Fa-f]{4}-){3}[0-9A-Fa-f]{12}", name)[0]
    if words in ("", name):
        return True
    root = Path(__file__).resolve().parents[1]
    return any(words in file.read_text(encoding="utf-8", errors="replace")
               for folder in ("Tests", "Sources", "Hook", "Helper") for file in (root / folder).glob("*") if file.is_file())


def ours():
    found = set()
    for folder in FOLDERS:
        for name in names(LIBRARY / folder):
            if OWN.fullmatch(name):
                # A web page's store on the disk: the checks' pages keep theirs in memory.
                stores = "%s/%s/WebsiteDataStore" % (folder, name)
                found.update(stores + "/" + store for store in names(LIBRARY / stores))
            elif re.match("shellstar|swifttests", name, re.IGNORECASE) or ("shellstar" in name.lower() and not name.startswith(APP)):
                found.add(folder + "/" + name)
    return found


def main():
    if sys.argv[1:] == ["list"]:
        print("\n".join(sorted(ours())))
    elif len(sys.argv) == 3 and sys.argv[1] == "check":
        before = set(Path(sys.argv[2]).read_text(encoding="utf-8").splitlines())
        # macOS writes settings down a moment after a program has set them.
        time.sleep(3)
        added = sorted(ours() - before)
        new = [entry for entry in added if made_here(entry)]
        if len(new) < len(added):
            print("      (Another copy of the checks left something in ~/Library meanwhile: "
                  + ", ".join(entry for entry in added if entry not in new) + ")")
        if new:
            print("FAILED: The run left this in ~/Library, where it stays: " + ", ".join(new)
                  + ". (Unless another copy of the checks, from older sources, ran meanwhile.)")
            sys.exit(1)
        print("PASS  The run left nothing new in ~/Library")
    else:
        sys.exit(__doc__)


main()
