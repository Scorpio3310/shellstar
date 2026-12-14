"""Writes the log of the py-log-triage task: a nightly import that stopped at the first record with a Z on its time.

The log is the task: about 3,000 lines of routine work with the cause among them. It is made, not recorded, and the
same every time (a fixed seed), so that the file in the suite can be made again and compared:

    python3 Benchmark/tools/make-log-triage-log.py Benchmark/Suites/core/py-log-triage

The traceback's line numbers are read from the task's own importer, so that they point where the code is.
"""
import os
import random
import sys
from datetime import datetime, timedelta

task = sys.argv[1]
repo = os.path.join(task, "repo")


def line_of(path, text):
    with open(os.path.join(repo, path), encoding="utf-8") as handle:
        for number, line in enumerate(handle, start=1):
            if text in line:
                return number
    raise SystemExit("%s has no line with %r" % (path, text))


run_line = line_of("importer/run.py", "records.append(parse_record(line))")
parse_line = line_of("importer/parse.py", 'when = parse_timestamp(raw["ts"])')
strptime_line = line_of("importer/parse.py", "return datetime.strptime(")

rng = random.Random(20260314)
clock = datetime(2026, 3, 14, 0, 0, 0, 1000)
lines = []


def log(level, name, message, step_ms=None):
    global clock
    clock += timedelta(milliseconds=step_ms if step_ms is not None else rng.randint(2, 40))
    stamp = clock.strftime("%Y-%m-%d %H:%M:%S") + ",%03d" % (clock.microsecond // 1000)
    lines.append("%s %s %s: %s" % (stamp, level, name, message))


def event_time(record_id):
    """When a core-db record happened: the evening before, in id order, as core-db writes it (UTC, no suffix)."""
    moment = datetime(2026, 3, 13, 18, 0, 0) + timedelta(seconds=record_id * 0.48)
    return moment.strftime("%Y-%m-%dT%H:%M:%S")


KINDS = ["sale", "sale", "sale", "refund", "fee", "payout"]
TOTAL = 61000
STOP = 48213          # the first eu-gateway record
BATCH = 500

log("INFO", "importer.run", "nightly import started: export events-2026-03-13.jsonl, %s lines" % format(TOTAL, ","), 0)
log("INFO", "importer.run", "importer 4.2.1 on python 3.9.6, ledger db ledger-prod-2")
log("INFO", "importer.run", "sources in this export: core-db (UTC, written without a suffix), "
                            "eu-gateway (UTC, written with a Z suffix since 2026-03-13), "
                            "apac-gateway (local time, written with its UTC offset such as +09:00)")
log("INFO", "importer.run", "export order: core-db, then eu-gateway, then apac-gateway")
log("DEBUG", "importer.store", "connected to ledger-prod-2 in 84 ms")
log("DEBUG", "importer.dedupe", "loaded 1,204,377 known ids")

batches = (STOP - 1) // BATCH + 1
for batch in range(1, batches + 1):
    first = (batch - 1) * BATCH + 1
    last = min(batch * BATCH, TOTAL)
    log("DEBUG", "importer.run", "batch %d: lines %d-%d" % (batch, first, last))
    for record_id in sorted(rng.sample(range(first, min(last, STOP - 1) + 1), 17)):
        kind = rng.choice(KINDS)
        amount = rng.randint(100, 25000)
        log("DEBUG", "importer.parse", "record %d core-db %s %s %d" % (record_id, event_time(record_id), kind, amount))
    if batch == batches:
        break
    for read in (100, 200, 300, 400):
        log("DEBUG", "importer.run", "batch %d: %d of %d read" % (batch, read, BATCH))
    duplicates = rng.random() < 0.25
    if duplicates:
        log("DEBUG", "importer.dedupe", "batch %d: skipped duplicate id %d" % (batch, rng.randint(first, last)))
    if rng.random() < 0.08:
        log("WARNING", "importer.store", "batch %d: slow write (%s ms)" % (batch, format(rng.randint(1000, 2600), ",")))
    if rng.random() < 0.05:
        log("WARNING", "importer.validate", "record %d from core-db: amount of 0, kept" % rng.randint(first, last))
    log("DEBUG", "importer.validate", "batch %d: %d records checked, 0 problems" % (batch, BATCH))
    log("DEBUG", "importer.store", "batch %d: wrote %d rows in %d ms" % (batch, BATCH - int(duplicates), rng.randint(180, 900)))
    log("INFO", "importer.run", "batch %d: imported %d records (core-db %d)" % (batch, BATCH - int(duplicates), BATCH - int(duplicates)))

bad = '{"id": %d, "source": "eu-gateway", "ts": "2026-03-13T23:58:41Z", "kind": "refund", "amount": 1250}' % STOP
traceback = [
    "Traceback (most recent call last):",
    '  File "/opt/importer/importer/run.py", line %d, in import_lines' % run_line,
    "    records.append(parse_record(line))",
    '  File "/opt/importer/importer/parse.py", line %d, in parse_record' % parse_line,
    '    when = parse_timestamp(raw["ts"])',
    '  File "/opt/importer/importer/parse.py", line %d, in parse_timestamp' % strptime_line,
    '    return datetime.strptime(text, "%Y-%m-%dT%H:%M:%S")',
    '  File "/usr/lib/python3.9/_strptime.py", line 568, in _strptime_datetime',
    "    tt, fraction, gmtoff_fraction = _strptime(data_string, format)",
    '  File "/usr/lib/python3.9/_strptime.py", line 352, in _strptime',
    '    raise ValueError("unconverted data remains: %s" %',
    "ValueError: unconverted data remains: Z",
]
for attempt in (1, 2, 3):
    log("ERROR", "importer.run", "batch %d: record %d from eu-gateway could not be read" % (batches, STOP))
    lines.extend(traceback)
    log("DEBUG", "importer.run", "the line was: " + bad, 1)
    if attempt < 3:
        log("WARNING", "importer.run", "batch %d: retrying (attempt %d of 3)" % (batches, attempt + 1), 2000)
imported = STOP - 1
log("CRITICAL", "importer.run", "import stopped at batch %d after %s records; %s records were not imported"
    % (batches, format(imported, ","), format(TOTAL - imported, ",")))
log("INFO", "importer.store", "rolled back batch %d" % batches)

# What runs after a failed import: the temporary chunks go, and a partial report is written. Routine, and long.
for batch in range(1, batches + 1):
    log("INFO", "importer.cleanup", "removed /var/tmp/importer/chunk-%04d.part" % batch, rng.randint(1, 6))
    log("DEBUG", "importer.cleanup", "chunk-%04d.part was %s bytes" % (batch, format(rng.randint(180000, 260000), ",")), 1)
for hour in range(24):
    for kind in ("sale", "refund", "fee", "payout"):
        log("INFO", "importer.report", "partial total %02d:00 %s %s" % (hour, kind, format(rng.randint(0, 900000), ",")), 1)
for check in range(1, 270):
    log("DEBUG", "importer.store", "consistency check %d of 269: ok" % check, rng.randint(1, 9))
log("INFO", "importer.report", "partial report written to /var/reports/import-2026-03-14-partial.txt")
log("INFO", "importer.run", "exit status 1")

os.makedirs(os.path.join(repo, "logs"), exist_ok=True)
with open(os.path.join(repo, "logs", "import-2026-03-14.log"), "w", encoding="utf-8") as handle:
    handle.write("\n".join(lines) + "\n")
print("%d lines" % len(lines))
