Last night's import of the event export stopped partway. The log of that run is `logs/import-2026-03-14.log`; it is long, and most of it is routine.

Find out from the log why the import stopped. Then fix the importer so that records like the one that stopped it are imported, and so are the records of every source that the log says the export holds. Times are kept in UTC, as naive datetimes, as `importer/parse.py` says. Lines that are not valid records must still raise `ValueError`.

Do not change the log. Run the tests with `python3 -m unittest discover -s tests`.
