**Feature request: seasonal reorder rules**

Purchasing keeps changing reorder points by hand twice a year: fans and filters need far more stock in summer, salt and shovels in winter, and someone always forgets to change them back. Please let an item have reorder rules: from one day to another, a rule gives the item another reorder point and reorder quantity, and while it is in effect they take the place of the item's own everywhere the low-stock suggestions are used, which is `stock low-stock` and `stock po suggest`.

**The commands**

- `stock reorder add SKU --from DATE --until DATE --point N --qty N` adds a rule. Dates are written `YYYY-MM-DD`, and both days belong to the rule. Rules are numbered 1, 2, 3 … in the order they are added, and the command prints one line:

  ```
  $ stock reorder add fan-30 --from 2026-06-01 --until 2026-08-31 --point 40 --qty 60
  added rule 1 for FAN-30: 2026-06-01 to 2026-08-31, reorder at 40 (order 60)
  ```

- `stock reorder list [SKU] [--format table|csv|json]` lists the rules, of one item (its SKU in any case) or of all, by SKU and then by their first day, with the fields `id`, `sku`, `from`, `until`, `reorder_point` and `reorder_qty`, printed the way the other reports print theirs (in JSON the id and the two numbers are numbers, the dates strings). A table with no rules to show prints `no reorder rules` instead; JSON prints `[]`.

  ```
  id  sku     from        until       reorder_point  reorder_qty
  --  ------  ----------  ----------  -------------  -----------
   1  FAN-30  2026-06-01  2026-08-31             40           60
  ```

- `stock reorder remove ID` removes a rule and prints `removed rule 1 for FAN-30`.

Mistakes are refused as the other commands refuse them: one line on standard error, exit status 2, and nothing added or removed.

- An item that does not exist: `stock: no such item: NOPE-1` (also for `stock reorder list NOPE-1`). A rule that does not exist: `stock: no such reorder rule: 7`.
- A date that is not a date is refused as the other commands refuse one, naming the option: `stock: from: not a date (YYYY-MM-DD): 'June 1'`, `stock: until: …`. A last day before the first: `stock: until: 2026-05-31 is before from 2026-06-01`.
- `--point` and `--qty` take whole numbers, zero or more, and are refused in the words `stock item add` uses for a bad `--reorder-point`, with `point` or `qty` as the field: `stock: point: must not be negative: -5`, `stock: qty: not a whole number: '2.5'`.
- The rules of one item may not overlap, and both days of a rule count: a rule from 2026-06-30 overlaps one that ends on 2026-06-30, while one from 2026-07-01 does not, and rules of different items never conflict. An overlap is refused with the rule it overlaps: `stock: overlaps rule 1 for FAN-30 (2026-06-01 to 2026-08-31)`.

**What a rule changes**

- An item with a rule in effect is judged by the rule's point and quantity instead of its own: it needs ordering when what is on hand plus what is on order is at or below the rule's point, and the suggestion tops it up to the rule's point plus the rule's quantity, rounded up to whole packs exactly as suggestions are rounded today. In `stock low-stock` the `reorder_point` column shows the rule's point and `shortfall` is worked out from it, so the order of the rows (the furthest below its point first) follows the rule too. `--warehouse` and `--supplier` work as they do now.
- Purchasing plans for the day an order would arrive, so the rule that counts is the one in effect on the day an order placed today would be delivered: today plus the item's lead days, the same `lead_days` that `stock low-stock` shows (the supplier's lead time, or `reorder.default_lead_days`, plus `reorder.safety_days`). For example, on 27 May an order to a supplier with a lead time of 5 days and the default 2 safety days arrives on 3 June: a summer rule from 1 June already counts, and a winter rule that ends on 31 May no longer does. On days without a rule in effect, the item's own reorder point and quantity apply as they do now.
- A rule's point of 0 stops the item being reordered while the rule is in effect, even though the item's own reorder point is above 0, just as an item's own point of 0 means it is never reordered. The other way round, a rule with a point above 0 gets an item reordered while it is in effect even if the item's own point is 0. Retired items are never reordered, rule or not.
- `stock po suggest SUPPLIER` and `stock po suggest --all` draft what the suggestions say, so they order by the rules too.

Databases made by the current release must keep working: when one is opened, it is brought up to date and takes rules like a new one. Document the three commands and how rules work in the command reference in `docs/`, and add a line to the changelog. Without rules, everything about items, low-stock and purchase orders stays exactly as it is.

Run the tests with `python3 -m unittest`.
