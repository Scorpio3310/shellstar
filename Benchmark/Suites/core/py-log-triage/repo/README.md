# importer

The nightly import of the event export into the ledger. Each line of an export is a JSON object with `id`, `source`, `ts`, `kind` and `amount`. The ledger keeps every time in UTC.

Run: `python3 -m importer.run export.jsonl`. Tests: `python3 -m unittest discover -s tests`.
