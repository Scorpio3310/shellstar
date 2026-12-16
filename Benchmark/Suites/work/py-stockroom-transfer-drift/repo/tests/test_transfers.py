from __future__ import annotations

import json

from stockroom.errors import InsufficientStock, NotFound, ValidationError
from stockroom.model import Location
from stockroom.repo import locations as location_repo
from stockroom.repo import lots as lot_repo
from stockroom.repo import movements as movement_repo
from stockroom.repo import stock as stock_repo
from stockroom.repo import transfers as transfer_repo
from stockroom.services import audit, catalog, inventory, lots, reorder, transfers
from tests.helpers import StockroomTest

A01 = Location("MAIN", "A-01")
A02 = Location("MAIN", "A-02")
R01 = Location("EAST", "R-01")
R02 = Location("EAST", "R-02")
TRANSIT = Location("EAST", "TRANSIT")


class TransferTest(StockroomTest):
    def draft(self, *lines):
        number = transfers.create(self.conn, "main", "east", note=" weekly  top-up ").number
        for sku, qty, from_bin in lines:
            transfers.add_line(self.conn, number, sku, qty, from_bin)
        return transfer_repo.get(self.conn, number)

    def test_a_draft(self):
        transfer = self.draft(("BOLT-M8", 200, "A-01"), ("NUT-M8", "50", "MAIN/A-01"))
        self.assertEqual((transfer.number, transfer.source, transfer.target, transfer.status, transfer.note),
                         ("TR-2026-0001", "MAIN", "EAST", "draft", "weekly top-up"))
        self.assertEqual([(line.sku, line.bin, line.qty) for line in transfer.lines],
                         [("BOLT-M8", "A-01", 200), ("NUT-M8", "A-01", 50)])
        transfers.add_line(self.conn, transfer.number, "bolt-m8", 150, "A-01")
        transfer = transfers.remove_line(self.conn, transfer.number, "NUT-M8")
        self.assertEqual([(line.sku, line.qty) for line in transfer.lines], [("BOLT-M8", 150)])
        self.assertEqual(transfers.create(self.conn, "EAST", "MAIN").number, "TR-2026-0002")

    def test_what_a_draft_refuses(self):
        number = self.draft().number
        cases = [
            (lambda: transfers.create(self.conn, "MAIN", "main"), "to: the warehouses must differ: MAIN"),
            (lambda: transfers.add_line(self.conn, number, "BOLT-M8", 10, "EAST/R-01"), "from: EAST/R-01 is not in MAIN"),
            (lambda: transfers.add_line(self.conn, number, "BOLT-M8", 0, "A-01"), "qty: must be more than zero: 0"),
            (lambda: transfers.remove_line(self.conn, number, "HELMET"), "sku: TR-2026-0001 has no line for HELMET"),
            (lambda: transfers.send(self.conn, number), "TR-2026-0001 has no lines"),
        ]
        for attempt, message in cases:
            with self.assertRaises(ValidationError) as caught:
                attempt()
            self.assertEqual(str(caught.exception), message)
        with self.assertRaises(NotFound):
            transfers.create(self.conn, "MAIN", "WEST")
        with self.assertRaises(NotFound):
            transfers.add_line(self.conn, number, "BOLT-M8", 10, "Z-99")

    def test_sending_puts_the_stock_in_transit(self):
        transfer = self.draft(("BOLT-M8", 200, "A-01"), ("CABLE-3G15", 50, "B-01"))
        sent = transfers.send(self.conn, transfer.number)
        self.assertEqual((sent.status, sent.sent_at), ("sent", "2026-03-14T12:00:00Z"))
        self.assertEqual(location_repo.get_bin(self.conn, TRANSIT).note, "stock on its way here")
        self.assertEqual(stock_repo.level(self.conn, "BOLT-M8", A01), 300)
        self.assertEqual(stock_repo.level(self.conn, "BOLT-M8", TRANSIT), 200)
        moved = movement_repo.search(self.conn, reference=transfer.number)
        self.assertEqual([(m.kind, m.sku, m.qty, str(m.source), str(m.target), m.note) for m in moved],
                         [("move", "BOLT-M8", 200, "MAIN/A-01", "EAST/TRANSIT", "from MAIN"),
                          ("move", "CABLE-3G15", 50, "MAIN/B-01", "EAST/TRANSIT", "from MAIN")])
        with self.assertRaises(ValidationError) as caught:
            transfers.add_line(self.conn, transfer.number, "NUT-M8", 1, "A-01")
        self.assertEqual(str(caught.exception), "TR-2026-0001 is sent; only drafts can change")

    def test_stock_in_transit_counts_where_it_is_going(self):
        transfers.send(self.conn, self.draft(("NUT-M8", 150, "A-01")).number)
        found = {s.item.sku: s.on_hand for s in reorder.suggestions(self.conn, self.config(), warehouse="EAST")}
        self.assertEqual(found["NUT-M8"], 150)
        self.assertEqual(stock_repo.on_hand(self.conn, "NUT-M8"), 150)

    def test_a_transfer_goes_whole_or_not_at_all(self):
        transfer = self.draft(("BOLT-M8", 200, "A-01"), ("HELMET", 7, "B-01"))
        with self.assertRaises(InsufficientStock):
            transfers.send(self.conn, transfer.number)
        self.assertEqual(stock_repo.level(self.conn, "BOLT-M8", A01), 500)
        self.assertEqual(transfer_repo.get(self.conn, transfer.number).status, "draft")
        self.assertIsNone(location_repo.find_bin(self.conn, TRANSIT))

    def test_receiving(self):
        transfer = self.draft(("BOLT-M8", 200, "A-01"), ("NUT-M8", 50, "A-01"))
        transfers.send(self.conn, transfer.number)
        partial = transfers.receive(self.conn, transfer.number, "R-02", {"bolt-m8": 120})
        self.assertEqual((partial.status, partial.line("BOLT-M8").outstanding), ("partial", 80))
        done = transfers.receive(self.conn, transfer.number, "EAST/R-01")
        self.assertEqual((done.status, done.received_at), ("received", "2026-03-14T12:00:00Z"))
        self.assertEqual([stock_repo.level(self.conn, "BOLT-M8", place) for place in (R01, R02, TRANSIT)],
                         [200, 120, 0])
        self.assertEqual(stock_repo.level(self.conn, "NUT-M8", R01), 50)
        self.assertEqual(audit.check(self.conn, self.config()), [])

    def test_what_receiving_refuses(self):
        transfer = self.draft(("BOLT-M8", 200, "A-01"))
        with self.assertRaises(ValidationError) as caught:
            transfers.receive(self.conn, transfer.number, "R-01")
        self.assertEqual(str(caught.exception), "TR-2026-0001 is draft; only sent transfers are received")
        transfers.send(self.conn, transfer.number)
        cases = [
            (("MAIN/A-01", None), "to: MAIN/A-01 is not in EAST"),
            (("TRANSIT", None), "to: receive into a bin, not the transit bin"),
            (("R-01", {"BOLT-M8": 201}), "qty: BOLT-M8: 201 received, 200 outstanding"),
            (("R-01", {"NUT-M8": 1}), "sku: TR-2026-0001 has no line for NUT-M8"),
        ]
        for (where, quantities), message in cases:
            with self.assertRaises(ValidationError) as caught:
                transfers.receive(self.conn, transfer.number, where, quantities)
            self.assertEqual(str(caught.exception), message)
        self.assertEqual(stock_repo.level(self.conn, "BOLT-M8", TRANSIT), 200)

    def test_stock_taken_out_of_transit_by_hand(self):
        transfer = self.draft(("BOLT-M8", 200, "A-01"))
        transfers.send(self.conn, transfer.number)
        inventory.adjust(self.conn, "BOLT-M8", TRANSIT, 150, reason="crushed in the van")
        with self.assertRaises(InsufficientStock) as caught:
            transfers.receive(self.conn, transfer.number, "R-01")
        self.assertEqual(str(caught.exception),
                         "not enough BOLT-M8 in EAST/TRANSIT: 150 on hand, 200 requested")
        self.assertEqual(transfer_repo.get(self.conn, transfer.number).line("BOLT-M8").received, 0)

    def test_cancelling(self):
        transfer = self.draft(("BOLT-M8", 200, "A-01"))
        self.assertEqual(transfers.cancel(self.conn, transfer.number).status, "cancelled")
        with self.assertRaises(ValidationError) as caught:
            transfers.send(self.conn, transfer.number)
        self.assertEqual(str(caught.exception), "TR-2026-0001 is cancelled; only drafts can change")
        with self.assertRaises(ValidationError) as caught:
            transfers.cancel(self.conn, transfer.number)
        self.assertEqual(str(caught.exception),
                         "TR-2026-0001 is cancelled; only drafts and transfers in transit can be cancelled")
        self.assertEqual(stock_repo.level(self.conn, "BOLT-M8", A01), 500)

    def test_cancelling_a_transfer_in_transit(self):
        transfer = self.draft(("BOLT-M8", 200, "A-01"), ("CABLE-3G15", 50, "B-01"))
        transfers.send(self.conn, transfer.number)
        self.assertEqual(transfers.cancel(self.conn, transfer.number).status, "cancelled")
        self.assertEqual(stock_repo.level(self.conn, "BOLT-M8", A01), 500)
        self.assertEqual(stock_repo.level(self.conn, "CABLE-3G15", Location("MAIN", "B-01")), 250)
        self.assertEqual(stock_repo.level(self.conn, "BOLT-M8", TRANSIT), 0)
        moved = movement_repo.search(self.conn, reference=transfer.number)
        self.assertEqual([(m.sku, m.qty, str(m.source), str(m.target), m.note) for m in moved[2:]],
                         [("BOLT-M8", 200, "EAST/TRANSIT", "MAIN/A-01", "back from EAST"),
                          ("CABLE-3G15", 50, "EAST/TRANSIT", "MAIN/B-01", "back from EAST")])
        self.assertEqual(audit.check(self.conn, self.config()), [])

    def test_check_finds_lines_received_twice_over(self):
        transfer = self.draft(("BOLT-M8", 200, "A-01"))
        transfers.send(self.conn, transfer.number)
        self.conn.execute("UPDATE transfer_lines SET received = 250")
        self.assertEqual([str(problem) for problem in audit.check(self.conn, self.config())],
                         ["transfer: TR-2026-0001 received 250 of BOLT-M8, 200 were sent"])


class LotTransferTest(StockroomTest):
    def setUp(self):
        super().setUp()
        catalog.add_item(self.conn, "SEAL-W", "Silicone sealant white 310ml", "consumables", unit_cost="4.20")
        lots.track(self.conn, "SEAL-W")
        inventory.receive(self.conn, "SEAL-W", 12, A02, lot="2401", expires="2026-03-10")
        inventory.receive(self.conn, "SEAL-W", 24, A02, lot="2403", expires="2026-03-31")
        inventory.receive(self.conn, "SEAL-W", 36, A02, lot="2409", expires="2026-09-30")
        self.number = transfers.create(self.conn, "MAIN", "EAST").number
        transfers.add_line(self.conn, self.number, "SEAL-W", 30, "A-02")

    def lot_levels(self, location):
        return [(level.lot.code, level.qty) for level in lot_repo.in_bin(self.conn, "SEAL-W", location)]

    def test_expired_lots_stay_behind(self):
        transfers.send(self.conn, self.number)
        self.assertEqual(self.lot_levels(TRANSIT), [("2403", 24), ("2409", 6)])
        self.assertEqual(self.lot_levels(A02), [("2401", 12), ("2409", 30)])

    def test_the_lots_sent_are_the_lots_received(self):
        transfers.send(self.conn, self.number)
        transfer = transfer_repo.get(self.conn, self.number)
        self.assertEqual(transfers.in_transit(self.conn, transfer, "SEAL-W"), [("2403", 24), ("2409", 6)])
        transfers.receive(self.conn, self.number, "R-02", {"SEAL-W": 26})
        self.assertEqual(self.lot_levels(R02), [("2403", 24), ("2409", 2)])
        self.assertEqual(transfers.in_transit(self.conn, transfer, "SEAL-W"), [("2409", 4)])
        transfers.receive(self.conn, self.number, "R-01")
        self.assertEqual(self.lot_levels(R01), [("2409", 4)])
        self.assertEqual(self.lot_levels(TRANSIT), [])
        self.assertEqual(audit.check(self.conn, self.config()), [])


class TransferCommandTest(StockroomTest):
    def ok(self, *argv):
        result = self.stock(*argv)
        self.assertEqual((result.code, result.err), (0, ""), argv)
        return result.out

    def test_from_draft_to_received(self):
        self.assertEqual(self.ok("transfer", "new", "main", "east", "--note", "weekly top-up"),
                         "started TR-2026-0001 from MAIN to EAST\n")
        self.assertEqual(self.ok("transfer", "add", "TR-2026-0001", "BOLT-M8", "200", "--from", "A-01"),
                         "TR-2026-0001: 200 BOLT-M8 from MAIN/A-01\n")
        self.ok("transfer", "add", "tr-2026-0001", "GLOVE-L", "10", "--from", "MAIN/A-01")
        self.assertEqual(self.ok("transfer", "remove", "TR-2026-0001", "glove-l"), "TR-2026-0001: removed GLOVE-L\n")
        self.ok("transfer", "add", "TR-2026-0001", "TAPE-PVC", "10", "--from", "A-02")
        self.assertEqual(self.ok("transfer", "send", "TR-2026-0001"), "sent TR-2026-0001: 210 units in transit to EAST\n")
        self.assertEqual(self.ok("transfer", "receive", "TR-2026-0001", "--to", "R-02", "--line", "BOLT-M8=150"),
                         "TR-2026-0001 is partly received: 60 still in transit\n")
        self.assertEqual(self.ok("transfer", "show", "TR-2026-0001"),
                         "number:    TR-2026-0001\n"
                         "from:      MAIN\n"
                         "to:        EAST\n"
                         "status:    partial\n"
                         "created:   2026-03-14\n"
                         "sent:      2026-03-14\n"
                         "note:      weekly top-up\n"
                         "\n"
                         "sku       name                           bin   qty  received  outstanding  value\n"
                         "--------  -----------------------------  ----  ---  --------  -----------  -----\n"
                         "BOLT-M8   Hex bolt M8 x 40, zinc plated  A-01  200       150           50   6.00\n"
                         "TAPE-PVC  PVC insulating tape 19mm blue  A-02   10         0           10  11.00\n")
        self.assertEqual(self.ok("transfer", "receive", "TR-2026-0001", "--to", "EAST/R-01"),
                         "TR-2026-0001 is received in full\n")

    def test_list(self):
        self.ok("transfer", "new", "MAIN", "EAST")
        self.ok("transfer", "add", "TR-2026-0001", "BOLT-M8", "200", "--from", "A-01")
        self.ok("transfer", "send", "TR-2026-0001")
        self.ok("transfer", "new", "EAST", "MAIN")
        self.ok("transfer", "new", "EAST", "MAIN")
        self.ok("transfer", "cancel", "TR-2026-0003")
        self.assertEqual(self.ok("transfer", "list"),
                         "number        from  to    status     created     sent        lines  units  outstanding  value\n"
                         "------------  ----  ----  ---------  ----------  ----------  -----  -----  -----------  -----\n"
                         "TR-2026-0001  MAIN  EAST  sent       2026-03-14  2026-03-14      1    200          200  24.00\n"
                         "TR-2026-0002  EAST  MAIN  draft      2026-03-14                  0      0            0   0.00\n"
                         "TR-2026-0003  EAST  MAIN  cancelled  2026-03-14                  0      0            0   0.00\n")
        found = json.loads(self.ok("transfer", "list", "--open", "--format", "json"))
        self.assertEqual(found, [{"number": "TR-2026-0001", "from": "MAIN", "to": "EAST", "status": "sent",
                                  "created": "2026-03-14", "sent": "2026-03-14", "lines": 1, "units": 200,
                                  "outstanding": 200, "value": "24.00"}])
        self.assertEqual(self.ok("transfer", "list", "--status", "draft", "--format", "csv"),
                         "number,from,to,status,created,sent,lines,units,outstanding,value\r\n"
                         "TR-2026-0002,EAST,MAIN,draft,2026-03-14,,0,0,0,0.00\r\n")
        self.assertEqual(len(self.ok("transfer", "list", "--warehouse", "east").splitlines()), 5)

    def test_errors(self):
        self.ok("transfer", "new", "MAIN", "EAST")
        cases = [
            (("transfer", "new", "MAIN", "MAIN"), "stock: to: the warehouses must differ: MAIN\n"),
            (("transfer", "send", "TR-2026-0001"), "stock: TR-2026-0001 has no lines\n"),
            (("transfer", "show", "TR-2026-0009"), "stock: no such transfer: TR-2026-0009\n"),
            (("transfer", "receive", "TR-2026-0001", "--to", "R-01", "--line", "BOLT-M8"),
             "stock: a received line is SKU=QTY, not 'BOLT-M8'\n"),
            (("transfer", "list", "--warehouse", "WEST"), "stock: no such warehouse: WEST\n"),
        ]
        for argv, message in cases:
            result = self.stock(*argv)
            self.assertEqual((result.code, result.err), (2, message), argv)
