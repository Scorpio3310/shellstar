# Rounding

How Ledger rounds money, as agreed with finance and our auditors (last reviewed November 2026). Every
amount an invoice shows follows from these rules. Code that shows or adds up an amount takes it from
`computeTotals` and never rounds it again.

- [Minor units](#minor-units)
- [Line amounts](#line-amounts)
- [Tax per line](#tax-per-line)
- [Totals](#totals)
- [Splitting an amount](#splitting-an-amount)
- [Reports, renderings and exports](#reports-renderings-and-exports)
- [Tax per invoice](#tax-per-invoice) (agreed, not built yet)

## Minor units

Amounts are held as whole numbers of the currency's minor unit: cents for USD, EUR, GBP, CHF, SEK, NOK,
DKK, PLN and CZK (two decimals), yen for JPY (no decimals) and fils for KWD (three decimals). "Rounded to
the minor unit" means to the cent, the yen or the fil. Nothing is ever rounded to a coarser step, such as
Swiss five-centime rounding: that is the payer's business, not the invoice's.

## Line amounts

A line's amount (its net) is its quantity times its unit price, worked out exactly and then rounded
**half up**, that is half away from zero, to the minor unit: 3 × 0.335 = 1.005 is 1.01, and 0.5 yen is
1 yen. Unit prices and quantities may have up to six decimals; only the product is rounded.

## Tax per line

This is how every invoice is taxed today, and it stays the default. A customer whose `tax_rounding` is
`line` (every customer, until the next section is built) is taxed line by line:

- A taxed line's tax is its rounded net times its rate, rounded **half up** to the minor unit:
  0.30 at 25% is 0.075, so 0.08.
- A line without a rate has no tax. A tax-exempt customer's lines have no tax at all.
- The invoice's tax is the sum of its lines' taxes, and the tax shown for a rate is the sum of the taxes
  of that rate's lines. The invoice as a whole is never rounded: three lines of 0.30 at 25% have a tax
  of 0.08 each, 0.24 in all, although 0.90 at 25% would be 0.225.

`taxFor` in `src/tax/tax.ts` does this, with money's `multiply`.

## Totals

The subtotal is the sum of the lines' nets, the tax the sum of their taxes, and the total the subtotal
plus the tax. What is due is the total less what was credited and what was paid; a void invoice has
nothing due. These are sums of whole minor units, so they are never rounded.

## Splitting an amount

When one amount is split into parts, as an amount due into instalments, the parts add up to exactly the
amount. Each part first gets its exact share rounded down to the minor unit; the minor units left over
then go one each to the parts with the largest remainders, and among equal remainders to the earlier
part. 100.00 in three instalments is 33.34, 33.33 and 33.33. `allocate` in `src/money/money.ts` splits
this way.

## Reports, renderings and exports

The text and HTML renderings, emails, the CSV exports and every report add up the invoice's own lines and
amounts as `computeTotals` gives them. A report's tax for a rate is the sum of the taxes of the lines at
that rate; it never works tax out again from a net. So a report always agrees with the invoices it
covers.

## Tax per invoice

**Agreed with the auditors in November 2026; not built yet (LED-418).**

Some tax offices, Norway's and Denmark's among them, check VAT per invoice: for each rate, the rate times
the invoice's net at that rate, rounded once. Their invoices must show that figure, not the sum of
rounded lines. A customer can therefore be taxed per invoice instead of per line.

1. **The setting.** A customer's `tax_rounding` is `line` (the default, the rules above) or `invoice`
   (the rules below). A customer saved before the setting existed has `line`.
2. **Line nets** are rounded as always, half up, line by line.
3. **One rounding per rate.** For each tax rate on the invoice, the rate's tax is the rate times the sum
   of the nets of the invoice's lines at that rate, worked out exactly and rounded once to the minor unit,
   **half to even**: an amount exactly half way between two minor units goes to the even one, and any
   other amount to the nearer one. This is the tax office's rule, and it is not the half-up rounding
   used everywhere else in Ledger: money's `multiply` and `fromDecimal`, and so `taxFor`, round half up
   and must not be used for it.

   | Exact tax of a rate | Half to even | (Half up would give) |
   | --- | --- | --- |
   | 0.125 USD | 0.12 | 0.13 |
   | 0.135 USD | 0.14 | 0.14 |
   | 0.1251 USD | 0.13 | 0.13 |
   | 2.5 JPY | 2 | 3 |
   | 3.5 JPY | 4 | 4 |
   | 0.0125 KWD | 0.012 | 0.013 |

4. **Shared out over the lines.** The rate's tax is then shared out over the lines at that rate in
   proportion to their nets, as an amount is split (above): each line first gets its exact share rounded
   down to the minor unit, the minor units left over go one each to the lines with the largest
   remainders, and among equal remainders to the earlier line. Each line's tax is its share, so the
   lines at a rate add up to exactly the rate's tax. A line with a net of zero gets no tax.

   For example, at 25%, lines of 0.20 and 0.30 come to 0.50, whose tax is 0.125, so 0.12. Shared out in
   proportion 20 : 30, the exact shares are 0.048 and 0.072: 0.04 and 0.07, with remainders of 0.008 and
   0.002, and the cent left over goes to the first line. The lines' taxes are 0.05 and 0.07. (Taxed per
   line, they would be 0.05 and 0.08.)
5. **Everything else as today.** Lines without a rate have no tax, and a tax-exempt customer's lines have
   none, whatever the customer's `tax_rounding`. The invoice's tax is the sum of its lines' taxes, the tax
   shown for a rate is the rate's tax, and the subtotal, total and what is due follow as above. Because
   the lines carry the shared-out tax, the renderings, the exports and the reports (the tax summary,
   sales by product, the invoice register) agree with the invoice without a change of their own.
6. **Fixed when issued.** An issued invoice is a document the customer has received. When an invoice is
   finalized it takes its customer's `tax_rounding` as it is at that moment, and keeps it for good: an
   issued invoice (open, paid, uncollectible or void) is never worked out again another way, whatever its
   customer's setting becomes. A draft has no rounding of its own and follows its customer's setting as it
   is each time it is shown. Invoices issued before the setting existed were issued with `line`, and keep
   it.
7. **Payments and credit notes** are recorded against the invoice's total and what is due, as now. They
   are amounts a person typed and are never rounded.
