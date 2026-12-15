from __future__ import annotations

import json
from decimal import Decimal

from stockroom.errors import NotFound, ValidationError
from stockroom.model import Location
from stockroom.repo import items as item_repo
from stockroom.repo import movements as movement_repo
from stockroom.repo import purchase_orders as po_repo
from stockroom.repo import stock as stock_repo
from stockroom.services import purchasing, reorder
from tests.helpers import StockroomTest

A01 = Location("MAIN", "A-01")


class PurchaseOrderTest(StockroomTest):
    def draft(self, *lines):
        order = purchasing.create(self.conn, "ACME")
        for sku, qty in lines:
            purchasing.add_line(self.conn, order.number, sku, qty)
        return po_repo.get(self.conn, order.number)

    def test_numbers_run_on_within_a_year(self):
        self.assertEqual([purchasing.create(self.conn, "acme").number for _ in range(2)],
                         ["PO-2026-0001", "PO-2026-0002"])

    def test_lines_take_the_item_cost(self):
        order = self.draft(("NUT-M8", 1000), ("BOLT-M8", "250"))
        self.assertEqual([(line.sku, line.qty, line.unit_price) for line in order.lines],
                         [("NUT-M8", 1000, Decimal("0.0400")), ("BOLT-M8", 250, Decimal("0.1200"))])
        self.assertEqual(purchasing.total(order), Decimal("70.00"))

    def test_adding_a_line_again_replaces_it(self):
        order = self.draft(("NUT-M8", 1000))
        purchasing.add_line(self.conn, order.number, "nut-m8", 500, unit_price="0.035")
        line = po_repo.get(self.conn, order.number).line("NUT-M8")
        self.assertEqual((line.qty, line.unit_price), (500, Decimal("0.0350")))

    def test_only_the_suppliers_items(self):
        order = self.draft()
        with self.assertRaises(ValidationError) as caught:
            purchasing.add_line(self.conn, order.number, "HELMET", 2)
        self.assertEqual(str(caught.exception), "sku: HELMET is bought from NORD, not ACME")

    def test_sending(self):
        order = self.draft(("NUT-M8", 1000))
        sent = purchasing.send(self.conn, order.number, self.config())
        # ACME delivers in 5 days.
        self.assertEqual((sent.status, sent.sent_at, sent.expected_on), ("sent", "2026-03-14T12:00:00Z", "2026-03-19"))
        with self.assertRaises(ValidationError):
            purchasing.add_line(self.conn, order.number, "BOLT-M8", 1)

    def test_an_empty_draft_cannot_be_sent(self):
        with self.assertRaises(ValidationError):
            purchasing.send(self.conn, self.draft().number, self.config())

    def test_deliveries(self):
        order = self.draft(("NUT-M8", 1000), ("BOLT-M8", 250))
        purchasing.send(self.conn, order.number, self.config())
        partial = purchasing.receive(self.conn, order.number, A01, {"NUT-M8": 600})
        self.assertEqual((partial.status, partial.line("NUT-M8").outstanding), ("partial", 400))
        done = purchasing.receive(self.conn, order.number, "MAIN/A-01")
        self.assertEqual(done.status, "received")
        self.assertEqual(stock_repo.level(self.conn, "NUT-M8", A01), 1150)
        self.assertEqual(stock_repo.level(self.conn, "BOLT-M8", A01), 750)
        delivered = movement_repo.search(self.conn)[9:]
        self.assertEqual([(m.sku, m.qty, m.reference) for m in delivered],
                         [("NUT-M8", 600, order.number), ("NUT-M8", 400, order.number), ("BOLT-M8", 250, order.number)])

    def test_delivery_at_the_order_price(self):
        order = purchasing.create(self.conn, "ACME")
        purchasing.add_line(self.conn, order.number, "NUT-M8", 150, unit_price="0.06")
        purchasing.send(self.conn, order.number, self.config())
        purchasing.receive(self.conn, order.number, A01)
        self.assertEqual(item_repo.get(self.conn, "NUT-M8").unit_cost, Decimal("0.0500"))

    def test_more_than_outstanding_changes_nothing(self):
        order = self.draft(("NUT-M8", 100), ("BOLT-M8", 50))
        purchasing.send(self.conn, order.number, self.config())
        with self.assertRaises(ValidationError) as caught:
            purchasing.receive(self.conn, order.number, A01, {"NUT-M8": 100, "BOLT-M8": 51})
        self.assertEqual(str(caught.exception), "qty: BOLT-M8: 51 delivered, 50 outstanding")
        self.assertEqual(stock_repo.level(self.conn, "NUT-M8", A01), 150)
        self.assertEqual(po_repo.get(self.conn, order.number).status, "sent")

    def test_drafts_take_no_deliveries(self):
        with self.assertRaises(ValidationError):
            purchasing.receive(self.conn, self.draft(("NUT-M8", 1)).number, A01)

    def test_cancel(self):
        order = self.draft(("NUT-M8", 100))
        self.assertEqual(purchasing.cancel(self.conn, order.number).status, "cancelled")
        with self.assertRaises(ValidationError):
            purchasing.cancel(self.conn, order.number)

    def test_cancel_after_a_delivery(self):
        order = self.draft(("NUT-M8", 100))
        purchasing.send(self.conn, order.number, self.config())
        purchasing.receive(self.conn, order.number, A01, {"NUT-M8": 10})
        with self.assertRaises(ValidationError):
            purchasing.cancel(self.conn, order.number)

    def test_unknown_order(self):
        with self.assertRaises(NotFound):
            purchasing.send(self.conn, "PO-2026-9999", self.config())

    def test_what_is_on_order_counts_for_reorder(self):
        order = self.draft(("NUT-M8", 60))
        self.assertEqual([s.item.sku for s in reorder.suggestions(self.conn, self.config())], ["NUT-M8", "TAPE-PVC"])
        purchasing.send(self.conn, order.number, self.config())
        found = reorder.suggestions(self.conn, self.config())
        self.assertEqual([s.item.sku for s in found], ["TAPE-PVC"])

    def test_draft_from_suggestions(self):
        order = purchasing.from_suggestions(self.conn, "nord", self.config())
        self.assertEqual([(line.sku, line.qty) for line in order.lines], [("TAPE-PVC", 42)])
        with self.assertRaises(ValidationError):
            purchasing.from_suggestions(self.conn, "VOLT", self.config())

    def test_minimum_order_value(self):
        config = self.config(**{"reorder.min_order_value": "45"})
        with self.assertRaises(ValidationError) as caught:
            purchasing.from_suggestions(self.conn, "ACME", config)
        self.assertEqual(str(caught.exception), "the suggestions for ACME come to 42.00, under the minimum order of 45.00")
        self.assertEqual(po_repo.listing(self.conn), [])
        self.assertEqual(purchasing.total(purchasing.from_suggestions(self.conn, "NORD", config)), Decimal("46.20"))

    def test_last_price_costing(self):
        order = purchasing.create(self.conn, "ACME")
        purchasing.add_line(self.conn, order.number, "NUT-M8", 150, unit_price="0.06")
        purchasing.send(self.conn, order.number, self.config())
        purchasing.receive(self.conn, order.number, A01, costing_method="last")
        self.assertEqual(item_repo.get(self.conn, "NUT-M8").unit_cost, Decimal("0.0600"))


class PurchaseOrderCommandTest(StockroomTest):
    def test_from_draft_to_delivery(self):
        self.assertEqual(self.stock("po", "new", "acme", "--note", "spring  restock").out,
                         "started PO-2026-0001 for ACME\n")
        self.assertEqual(self.stock("po", "add", "po-2026-0001", "nut-m8", "1000").out,
                         "PO-2026-0001: 1000 NUT-M8 at 0.0400\n")
        self.assertEqual(self.stock("po", "send", "PO-2026-0001").out,
                         "sent PO-2026-0001 to ACME (expected 2026-03-19)\n")
        result = self.stock("po", "receive", "PO-2026-0001", "--to", "MAIN/A-01", "--line", "NUT-M8=250")
        self.assertEqual(result.out, "PO-2026-0001 is partly received: 750 still outstanding\n")
        result = self.stock("po", "receive", "PO-2026-0001", "--to", "MAIN/A-01")
        self.assertEqual(result.out, "PO-2026-0001 is received in full\n")

    def test_show(self):
        self.stock("po", "new", "ACME", "--expected", "2026-03-20")
        self.stock("po", "add", "PO-2026-0001", "NUT-M8", "1000")
        self.stock("po", "add", "PO-2026-0001", "GLOVE-L", "20", "--price", "2.10")
        self.assertEqual(self.stock("po", "show", "PO-2026-0001").out,
                         "number:    PO-2026-0001\n"
                         "supplier:  ACME\n"
                         "status:    draft\n"
                         "created:   2026-03-14\n"
                         "expected:  2026-03-20\n"
                         "total:     82.00 EUR\n"
                         "\n"
                         "sku      name                               qty  received  outstanding  unit_price  value\n"
                         "-------  --------------------------------  ----  --------  -----------  ----------  -----\n"
                         "NUT-M8   Hex nut M8                        1000         0         1000        0.04  40.00\n"
                         "GLOVE-L  Work gloves, nitrile coated, ...    20         0           20        2.10  42.00\n")

    def test_list_as_json(self):
        self.stock("po", "new", "ACME")
        self.stock("po", "suggest", "NORD")
        # NORD has no lead time of its own: the default 7 days.
        self.stock("po", "send", "PO-2026-0002")
        found = json.loads(self.stock("po", "list", "--open", "--format", "json").out)
        self.assertEqual(found, [{"number": "PO-2026-0002", "supplier": "NORD", "status": "sent",
                                  "created": "2026-03-14", "expected": "2026-03-21", "lines": 1, "total": "46.20"}])

    def test_bad_delivery_line(self):
        self.stock("po", "new", "ACME")
        result = self.stock("po", "receive", "PO-2026-0001", "--to", "MAIN/A-01", "--line", "NUT-M8")
        self.assertEqual((result.code, result.err), (2, "stock: a delivered line is SKU=QTY, not 'NUT-M8'\n"))
