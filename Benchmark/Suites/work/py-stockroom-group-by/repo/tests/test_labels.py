from __future__ import annotations

import os

from stockroom import labels
from stockroom.errors import NotFound, ValidationError
from stockroom.services import catalog, inventory, lots
from tests.helpers import StockroomTest

HELMET_TEXT = (
    "+----------------------------------+\n"
    "| HELMET                           |\n"
    "| Safety helmet EN 397 white       |\n"
    "| safety, per ea                   |\n"
    "| supplier NORD                    |\n"
    "|                                  |\n"
    "| *HELMET*                         |\n"
    "+----------------------------------+\n"
)

BOLT_ZPL = (
    "^XA\n"
    "^CI28\n"
    "^PW400\n"
    "^FO24,24^A0N,48,48^FH^FDBOLT-M8^FS\n"
    "^FO24,84^A0N,28,28^FH^FDHex bolt M8 x 40, zinc ...^FS\n"
    "^FO24,118^A0N,28,28^FH^FDfasteners, per ea^FS\n"
    "^FO24,152^A0N,28,28^FH^FDsupplier ACME^FS\n"
    "^FO24,196^BY2^BCN,80,Y,N,N^FH^FDBOLT-M8^FS\n"
    "^PQ1\n"
    "^XZ\n"
)


class LabelTest(StockroomTest):
    def test_item_label_as_text(self):
        self.assertEqual(self.stock("label", "item", "helmet").out, HELMET_TEXT)

    def test_item_label_as_zpl(self):
        self.assertEqual(self.stock("label", "item", "BOLT-M8", "--format", "zpl").out, BOLT_ZPL)

    def test_copies(self):
        out = self.stock("label", "item", "HELMET", "TAPE-PVC", "--copies", "2").out
        framed = out.split("\n\n")
        self.assertEqual(len(framed), 4)
        self.assertEqual(framed[0] + "\n", HELMET_TEXT)
        self.assertEqual(framed[1] + "\n", HELMET_TEXT)
        self.assertIn("| TAPE-PVC ", framed[3])
        self.assertIn("^PQ3\n", self.stock("label", "item", "BOLT-M8", "--format", "zpl", "--copies", "3").out)
        for copies in ("0", "501"):
            result = self.stock("label", "item", "HELMET", "--copies", copies)
            self.assertEqual((result.code, result.err), (2, "stock: copies: must be 1 to 500, not %s\n" % copies))

    def test_long_lines_are_clipped(self):
        catalog.add_item(self.conn, "CABLE-5G25", "Installation cable 5G2.5 mm2, grey PVC sheath, sold by the metre",
                         "cable", unit="m")
        out = self.stock("label", "item", "CABLE-5G25").out
        self.assertIn("| Installation cable 5G2.5 mm2,... |\n", out)
        self.assertTrue(all(len(line) == 36 for line in out.splitlines()))

    def test_bin_labels(self):
        catalog.add_bin(self.conn, "MAIN/C-01", note="returns, check before shelving")
        self.assertEqual(self.stock("label", "bin", "main/c-01").out,
                         "+----------------------------------+\n"
                         "| MAIN/C-01                        |\n"
                         "| Main warehouse                   |\n"
                         "| returns, check before shelving   |\n"
                         "|                                  |\n"
                         "| *MAIN/C-01*                      |\n"
                         "+----------------------------------+\n")
        out = self.stock("label", "bin", "EAST", "--format", "zpl").out
        self.assertEqual(out.count("^XA"), 2)
        self.assertIn("^FO24,24^A0N,48,48^FH^FDEAST/R-01^FS\n^FO24,84^A0N,28,28^FH^FDEast depot^FS\n"
                      "^FO24,128^BY2^BCN,80,Y,N,N^FH^FDEAST/R-01^FS\n", out)

    def test_lot_label(self):
        catalog.add_item(self.conn, "SEAL-W", "Silicone sealant white 310ml", "consumables")
        lots.track(self.conn, "SEAL-W")
        inventory.receive(self.conn, "SEAL-W", 36, "MAIN/A-02", lot="2409", expires="2026-09-30")
        self.assertEqual(self.stock("label", "lot", "SEAL-W", "2409").out,
                         "+----------------------------------+\n"
                         "| SEAL-W                           |\n"
                         "| Silicone sealant white 310ml     |\n"
                         "| lot 2409                         |\n"
                         "| expires 2026-09-30               |\n"
                         "|                                  |\n"
                         "| *SEAL-W:2409*                    |\n"
                         "+----------------------------------+\n")

    def test_what_cannot_be_labelled(self):
        catalog.add_warehouse(self.conn, "WEST", "West yard")
        cases = [
            (("label", "item", "NOPE"), "stock: no such item: NOPE\n"),
            (("label", "bin", "MAIN/Z-01"), "stock: no such bin: MAIN/Z-01\n"),
            (("label", "bin", "WEST"), "stock: warehouse: WEST has no bins\n"),
            (("label", "lot", "HELMET", "L1"), "stock: no such lot: HELMET L1\n"),
        ]
        for argv, message in cases:
            result = self.stock(*argv)
            self.assertEqual((result.code, result.out, result.err), (2, "", message), argv)

    def test_to_a_file(self):
        path = os.path.join(self.folder, "labels.zpl")
        result = self.stock("label", "item", "BOLT-M8", "--format", "zpl", "--out", path)
        self.assertEqual((result.code, result.out), (0, "wrote 1 label to %s\n" % path))
        with open(path, encoding="utf-8") as handle:
            self.assertEqual(handle.read(), BOLT_ZPL)
        result = self.stock("label", "bin", "EAST", "--copies", "2", "--out", path)
        self.assertEqual(result.out, "wrote 4 labels to %s\n" % path)
        result = self.stock("label", "item", "HELMET", "--out", os.path.join(self.folder, "no", "such", "x.txt"))
        self.assertEqual(result.code, 2)
        self.assertTrue(result.err.startswith("stock: cannot write "), result.err)


class ZplTest(StockroomTest):
    seeded = False

    def test_field_escapes(self):
        self.assertEqual(labels.zpl_field("A_B^C~D"), "A_5FB_5EC_7ED")
        label = labels.Label("CT-200", ["tie ^black^ 4.8_200"], "CT-200")
        self.assertIn("^FH^FDtie _5Eblack_5E 4.8_5F200^FS", labels.render_zpl([label]))

    def test_render_checks_copies(self):
        with self.assertRaises(ValidationError):
            labels.render([labels.Label("X")], "text", copies=0)
        self.assertEqual(labels.render([labels.Label("X", [], "X")], "text"),
                         "+----------------------------------+\n"
                         "| X                                |\n"
                         "|                                  |\n"
                         "| *X*                              |\n"
                         "+----------------------------------+\n")

    def test_labels_need_their_records(self):
        with self.assertRaises(NotFound):
            labels.bin_labels(self.conn, "MAIN")
