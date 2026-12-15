"""stockroom: inventory for a small warehouse team, as a command (`stock`) and a library.

The library is organised in layers, each using only those below it:

- ``util``: decimals, dates, the clock, text helpers;
- ``config``: the settings schema and the INI loader;
- ``db``: the SQLite connection and its migrations;
- ``model`` and ``repo``: the records and the queries that read and write them;
- ``services``: receiving, shipping, moving, adjusting and counting stock, lots, costing, reordering, purchase
  orders, price lists, transfers between warehouses;
- ``importer``: CSV imports; ``reports``: the reports and how they are printed; ``exporting``: CSV exports;
  ``labels``: labels as text or ZPL;
- ``cli``: the `stock` command.
"""

from __future__ import annotations

from . import _vendor  # noqa: F401  (puts vendor/ on the import path before anything imports tabletext)

__version__ = "1.8.0"
