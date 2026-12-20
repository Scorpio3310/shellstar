"""Reading and writing transfers between warehouses and their lines."""

from __future__ import annotations

import sqlite3
from typing import Optional

from ..errors import NotFound
from ..model import Transfer, TransferLine

COLUMNS = "number, source, target, status, created_at, sent_at, received_at, note"


def _lines(conn: sqlite3.Connection, number: str) -> list[TransferLine]:
    rows = conn.execute("SELECT sku, bin, qty, received FROM transfer_lines WHERE number = ? ORDER BY rowid",
                        (number,))
    return [TransferLine(row["sku"], row["bin"], row["qty"], row["received"]) for row in rows]


def _transfer(conn: sqlite3.Connection, row: sqlite3.Row) -> Transfer:
    return Transfer(number=row["number"], source=row["source"], target=row["target"], status=row["status"],
                    created_at=row["created_at"], sent_at=row["sent_at"], received_at=row["received_at"],
                    note=row["note"], lines=_lines(conn, row["number"]))


def find(conn: sqlite3.Connection, number: str) -> Optional[Transfer]:
    row = conn.execute("SELECT %s FROM transfers WHERE number = ?" % COLUMNS, (number,)).fetchone()
    return _transfer(conn, row) if row else None


def get(conn: sqlite3.Connection, number: str) -> Transfer:
    found = find(conn, number)
    if found is None:
        raise NotFound("transfer", number)
    return found


def next_number(conn: sqlite3.Connection, year: int) -> str:
    """TR-<year>-<n>, numbered as purchase orders are."""
    prefix = "TR-%d-" % year
    row = conn.execute("SELECT max(number) FROM transfers WHERE number LIKE ?", (prefix + "%",)).fetchone()
    last = int(row[0][len(prefix):]) if row[0] else 0
    return "%s%04d" % (prefix, last + 1)


def insert(conn: sqlite3.Connection, transfer: Transfer) -> None:
    conn.execute("INSERT INTO transfers (%s) VALUES (?, ?, ?, ?, ?, ?, ?, ?)" % COLUMNS,
                 (transfer.number, transfer.source, transfer.target, transfer.status, transfer.created_at,
                  transfer.sent_at, transfer.received_at, transfer.note))


def update(conn: sqlite3.Connection, transfer: Transfer) -> None:
    conn.execute("UPDATE transfers SET status = ?, sent_at = ?, received_at = ?, note = ? WHERE number = ?",
                 (transfer.status, transfer.sent_at, transfer.received_at, transfer.note, transfer.number))


def save_line(conn: sqlite3.Connection, number: str, line: TransferLine) -> None:
    conn.execute(
        "INSERT INTO transfer_lines (number, sku, bin, qty, received) VALUES (?, ?, ?, ?, ?) "
        "ON CONFLICT (number, sku) DO UPDATE SET bin = excluded.bin, qty = excluded.qty, received = excluded.received",
        (number, line.sku, line.bin, line.qty, line.received))


def delete_line(conn: sqlite3.Connection, number: str, sku: str) -> bool:
    return conn.execute("DELETE FROM transfer_lines WHERE number = ? AND sku = ?", (number, sku)).rowcount > 0


def listing(conn: sqlite3.Connection, *, statuses: tuple = (), warehouse: Optional[str] = None) -> list[Transfer]:
    """Transfers by number; ``warehouse`` keeps those from or to it."""
    clauses, values = [], []
    if statuses:
        clauses.append("status IN (%s)" % ",".join("?" * len(statuses)))
        values.extend(statuses)
    if warehouse is not None:
        clauses.append("(source = ? OR target = ?)")
        values.extend([warehouse, warehouse])
    where = (" WHERE " + " AND ".join(clauses)) if clauses else ""
    rows = conn.execute("SELECT %s FROM transfers%s ORDER BY number" % (COLUMNS, where), values).fetchall()
    return [_transfer(conn, row) for row in rows]
