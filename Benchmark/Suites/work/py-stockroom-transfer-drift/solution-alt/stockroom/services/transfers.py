"""Transfers: sending stock from one warehouse to another.

- A draft names the sending and the receiving warehouse, and takes lines: an item, how many, and the bin of the
  sending warehouse it is taken from.
- Sending moves each line out of its bin into the receiving warehouse's transit bin (``TRANSIT``, made the first
  time it is needed), with the transfer's number as the movements' reference. Stock in transit counts as the
  receiving warehouse's, so reordering there sees it coming, and it stays in the valuation. Items that track lots
  are picked first expiry first out, passing over lots past their date: expired stock is not sent on.
- Receiving moves units from the transit bin into a bin of the receiving warehouse, the lots that were sent in
  the order they were sent. The transfer is ``partial`` until every line is in, then ``received``.
- A draft can be cancelled, and so can a transfer in transit: what it still has in transit goes back to the bins
  its lines were taken from, with the transfer's number as the movements' reference. What has arrived stays
  where it was received.
"""

from __future__ import annotations

import sqlite3
from collections import defaultdict
from typing import Any, Mapping, Optional

from ..db import transaction
from ..errors import ValidationError
from ..model import Location, Transfer, TransferLine
from ..repo import locations as location_repo
from ..repo import movements as movement_repo
from ..repo import transfers as transfer_repo
from ..util import clock, dates, text
from . import catalog, inventory, lots

TRANSIT = "TRANSIT"


def transit_bin(warehouse: str) -> Location:
    return Location(warehouse, TRANSIT)


def _in(warehouse: str, value: str, field: str) -> Location:
    """A bin of ``warehouse``, given as BIN or WAREHOUSE/BIN."""
    place = Location.parse(value, field) if "/" in value else Location(warehouse, text.code(value, "bin"))
    if place.warehouse != warehouse:
        raise ValidationError("%s is not in %s" % (place, warehouse), field)
    return place


def _number(number: str) -> str:
    return number.strip().upper()


def _draft(conn: sqlite3.Connection, number: str) -> Transfer:
    transfer = transfer_repo.get(conn, _number(number))
    if transfer.status != "draft":
        raise ValidationError("%s is %s; only drafts can change" % (transfer.number, transfer.status))
    return transfer


def create(conn: sqlite3.Connection, source: str, target: str, *, note: Optional[str] = None) -> Transfer:
    origin, destination = text.code(source, "warehouse"), text.code(target, "warehouse")
    if origin == destination:
        raise ValidationError("the warehouses must differ: %s" % origin, "to")
    with transaction(conn):
        location_repo.get_warehouse(conn, origin)
        location_repo.get_warehouse(conn, destination)
        now = clock.now()
        transfer = Transfer(number=transfer_repo.next_number(conn, now.year), source=origin, target=destination,
                            created_at=dates.stamp(now), note=" ".join((note or "").split()) or None)
        transfer_repo.insert(conn, transfer)
    return transfer


def add_line(conn: sqlite3.Connection, number: str, sku: str, qty: Any, from_bin: str) -> Transfer:
    """Adds an item to a draft, or changes the quantity and bin of a line it has."""
    count = inventory.quantity(qty)
    with transaction(conn):
        transfer = _draft(conn, number)
        item = catalog.require_active(conn, sku)
        place = catalog.require_location(conn, _in(transfer.source, from_bin, "from"))
        if place.bin == TRANSIT:
            raise ValidationError("stock in transit is received, not sent on", "from")
        transfer_repo.save_line(conn, transfer.number, TransferLine(item.sku, place.bin, count))
        return transfer_repo.get(conn, transfer.number)


def remove_line(conn: sqlite3.Connection, number: str, sku: str) -> Transfer:
    with transaction(conn):
        transfer = _draft(conn, number)
        if not transfer_repo.delete_line(conn, transfer.number, text.sku(sku)):
            raise ValidationError("%s has no line for %s" % (transfer.number, text.sku(sku)), "sku")
        return transfer_repo.get(conn, transfer.number)


def send(conn: sqlite3.Connection, number: str) -> Transfer:
    """Moves every line into the receiving warehouse's transit bin. All lines go, or none."""
    with transaction(conn):
        transfer = _draft(conn, number)
        if not transfer.lines:
            raise ValidationError("%s has no lines" % transfer.number)
        transit = transit_bin(transfer.target)
        if location_repo.find_bin(conn, transit) is None:
            catalog.add_bin(conn, str(transit), note="stock on its way here")
        for line in transfer.lines:
            lots.move(conn, line.sku, line.qty, Location(transfer.source, line.bin), transit,
                      reference=transfer.number, note="from %s" % transfer.source, expired=False)
        transfer.status = "sent"
        transfer.sent_at = dates.stamp(clock.now())
        transfer_repo.update(conn, transfer)
    return transfer


def in_transit(conn: sqlite3.Connection, transfer: Transfer, sku: str) -> list[tuple[Optional[str], int]]:
    """What a transfer sent of an item and has not received yet, as (lot, units) in the order it was sent; the
    lot is None for an item that does not track lots. The ledger is the record of it."""
    transit = transit_bin(transfer.target)
    sent, received = [], defaultdict(int)
    for movement in movement_repo.search(conn, sku=sku, kinds=("move",), reference=transfer.number):
        if movement.target == transit:
            sent.append((movement.lot, movement.qty))
        elif movement.source == transit:
            received[movement.lot] += movement.qty
    left = []
    for lot, units in sent:
        already = min(units, received[lot])
        received[lot] -= already
        if units > already:
            left.append((lot, units - already))
    return left


def receive(conn: sqlite3.Connection, number: str, location: str,
            quantities: Optional[Mapping[str, Any]] = None) -> Transfer:
    """Receives some or all of what is in transit into one bin of the receiving warehouse: ``quantities`` maps
    SKUs to units received; without it, everything outstanding arrived."""
    with transaction(conn):
        transfer = transfer_repo.get(conn, _number(number))
        if not transfer.open:
            raise ValidationError("%s is %s; only sent transfers are received" % (transfer.number, transfer.status))
        place = catalog.require_location(conn, _in(transfer.target, location, "to"))
        transit = transit_bin(transfer.target)
        if place == transit:
            raise ValidationError("receive into a bin, not the transit bin", "to")
        if quantities is None:
            wanted = {line.sku: line.outstanding for line in transfer.lines if line.outstanding}
        else:
            wanted = {text.sku(sku): inventory.quantity(qty) for sku, qty in quantities.items()}
        for sku, count in wanted.items():
            line = transfer.line(sku)
            if line is None:
                raise ValidationError("%s has no line for %s" % (transfer.number, sku), "sku")
            if count > line.outstanding:
                raise ValidationError("%s: %d received, %d outstanding" % (sku, count, line.outstanding), "qty")
            left = count
            for lot, units in in_transit(conn, transfer, sku):
                taken = min(units, left)
                inventory.move(conn, sku, taken, transit, place, reference=transfer.number,
                               note="from %s" % transfer.source, lot=lot)
                left -= taken
                if left == 0:
                    break
            line.received += count
            transfer_repo.save_line(conn, transfer.number, line)
        if all(line.outstanding == 0 for line in transfer.lines):
            transfer.status = "received"
            transfer.received_at = dates.stamp(clock.now())
        else:
            transfer.status = "partial"
        transfer_repo.update(conn, transfer)
    return transfer


def _still_in_transit(conn: sqlite3.Connection, transfer: Transfer) -> dict:
    """Per (SKU, lot), the units the transfer moved into transit less those it moved out again."""
    transit = transit_bin(transfer.target)
    net: dict = defaultdict(int)
    for movement in movement_repo.search(conn, kinds=("move",), reference=transfer.number):
        if movement.target == transit:
            net[(movement.sku, movement.lot)] += movement.qty
        elif movement.source == transit:
            net[(movement.sku, movement.lot)] -= movement.qty
    return net


def cancel(conn: sqlite3.Connection, number: str) -> Transfer:
    """Cancels a draft, or a transfer in transit: the units and lots it still has in transit go back to the bins
    they were taken from. Stock of other transfers in the same transit bin stays where it is."""
    with transaction(conn):
        transfer = transfer_repo.get(conn, _number(number))
        if transfer.status in ("received", "cancelled"):
            raise ValidationError("%s is %s; only drafts and transfers in transit can be cancelled"
                                  % (transfer.number, transfer.status))
        if transfer.status != "draft":
            transit = transit_bin(transfer.target)
            bins = {line.sku: Location(transfer.source, line.bin) for line in transfer.lines}
            for (sku, lot), units in sorted(_still_in_transit(conn, transfer).items(),
                                            key=lambda entry: (entry[0][0], entry[0][1] or "")):
                if units > 0:
                    lots.move(conn, sku, units, transit, bins[sku], lot=lot, reference=transfer.number,
                              note="back from %s" % transfer.target)
        transfer.status = "cancelled"
        transfer_repo.update(conn, transfer)
    return transfer
