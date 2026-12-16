"""What a command runs with: the settings, the database (opened when first asked for) and where it prints."""

from __future__ import annotations

import os
import sqlite3
import sys
from typing import Mapping, Optional, TextIO

from .. import db
from ..config import Config

ENV_DB = "STOCKROOM_DB"


class Context:
    def __init__(self, config: Config, *, db_path: Optional[str] = None, out: Optional[TextIO] = None,
                 err: Optional[TextIO] = None, environ: Optional[Mapping[str, str]] = None):
        self.config = config
        self.environ = os.environ if environ is None else environ
        self.db_path = db_path or self.environ.get(ENV_DB) or config["store.path"]
        self.out = out if out is not None else sys.stdout
        self.err = err if err is not None else sys.stderr
        self._conn: Optional[sqlite3.Connection] = None

    def db(self, *, create: bool = False) -> sqlite3.Connection:
        if self._conn is None:
            self._conn = db.connect(self.db_path, create=create, timeout=self.config["store.timeout"])
        return self._conn

    def close(self) -> None:
        if self._conn is not None:
            self._conn.close()
            self._conn = None

    @property
    def decimals(self) -> int:
        return self.config["display.decimals"]

    def say(self, text: str) -> None:
        print(text, file=self.out)

    def warn(self, text: str) -> None:
        print("stock: " + text, file=self.err)
