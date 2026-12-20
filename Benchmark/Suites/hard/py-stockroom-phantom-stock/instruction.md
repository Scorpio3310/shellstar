**We shipped 20 tubes of glue from a bin that held 10**

From the MAIN warehouse. We keep the PU glue (GLUE-PU) and the white sealant (SEAL-W) in the same bin, MAIN/A-02. Both track lots, and both come from NORD, who number their batches by year and week, so what arrived in week 9 is lot 2609 on both boxes.

```
$ stock receive GLUE-PU 10 --to MAIN/A-02 --lot 2609 --expires 2026-06-30      # 2 March
received 10 GLUE-PU lot 2609 into MAIN/A-02
$ stock receive SEAL-W 24 --to MAIN/A-02 --lot 2609 --expires 2026-09-30       # 9 March
received 24 SEAL-W lot 2609 into MAIN/A-02
$ stock ship GLUE-PU 20 --from MAIN/A-02 --ref SO-5521                         # 12 March
shipped 20 GLUE-PU from MAIN/A-02: lot 2609 20
```

There were 10 cartridges of glue in A-02, and stockroom let the picker ship 20. The order went out short, and now the stock report says A-02 holds -10 GLUE-PU. `stock check` says:

```
negative: GLUE-PU in MAIN/A-02 is -10
lots: GLUE-PU in MAIN/A-02 holds -10, its lots add up to 14
lots: SEAL-W in MAIN/A-02 holds 24, its lots add up to 0
stock: 3 problems found
```

Shipping an item that isn't lot tracked more than its bin holds is refused, as it should be. We don't allow negative stock (`stock.allow_negative` is off), and we never adjusted or counted A-02 in March.

What we need:

- Shipping, moving and sending a transfer never take more of an item than its bin holds. On the stockroom above, `stock ship GLUE-PU 20 --from MAIN/A-02` is refused with `stock: not enough GLUE-PU in MAIN/A-02: 10 on hand, 20 requested`, exits with status 2 and changes nothing.
- Each item's lots are its own, whatever else is in the bin. Receiving, shipping, moving, counting or adjusting an item, and sending or receiving a transfer of it, changes what the bins hold of that item's lots and nothing of any other item's, also where another item in the same bin has a lot with the same number. Where a lot runs out in a bin, the other items' lots stay there.
- What the bins hold of an item's lots always adds up to what they hold of the item, and `stock check` finds nothing wrong. So after the two receipts above, `stock lot list` shows 10 GLUE-PU and 24 SEAL-W of lot 2609 in A-02, and each can be shipped from its own 2609: picking first expiry first out goes by the item's own lots and their dates.
- `stock expiring` shows what each item really holds of each lot, with its value, and the stocktake sheet the count each item should have of each lot.
- Everything else about lots, shipping and moving stays as it is, for items that track lots and for those that don't.

Run the tests with `python3 -m unittest`.
