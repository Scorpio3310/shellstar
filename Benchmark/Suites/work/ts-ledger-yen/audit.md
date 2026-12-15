# Audit: ts-ledger-yen

Reviewed by: independent review, 2026-12-15. Checked every test against the ticket's sentences, that the expected display strings come from `Intl` rather than from the solution, that the money code is the only place with a two-decimal assumption (links, payments, CSV and renderers all go through it), and that rounding the total instead of each line, or rounding only on display, fails; no change.

The repo stage makes the money code assume two decimals for every currency: the currency table has no
exponent, amounts are converted with a fixed `MINOR_DIGITS = 2`, and the formatter forces two fraction
digits. The visible suite only uses two-decimal currencies, so it stays green. The solution restores a
per-currency ISO 4217 exponent (JPY 0, KWD 3, others 2) in the table and uses it for rounding, parsing,
decimal strings and formatting.

| Hidden test | Group | Instruction sentence |
| --- | --- | --- |
| JPY invoice amounts are whole yen | target | "the invoice amounts in the API (`"12346"` for that JPY invoice, `"12.346"` for the KWD one, with no other number of decimals)" |
| KWD invoice amounts have three decimals | target | "KWD has three (1,000 fils to the dinar)" and "with no other number of decimals" |
| JPY lines and their tax are rounded half up to the yen one by one, then added | target | "Each line's amount, and each line's tax, is rounded half up (away from zero) to the currency's smallest unit, and the invoice's totals are the sums of those rounded lines. So two JPY lines of ¥0.50 each come to ¥1 each and ¥2 in all" |
| KWD lines are rounded half up to the fils one by one, then added | target | "two KWD lines of 0.0005 each come to 0.001 each and 0.002 in all" |
| a JPY payment link asks for whole yen | target | "payment links, whose amount is in the currency's smallest unit: 12346 (yen) and 12346 (fils) for the two invoices above" |
| a KWD payment link asks for fils | target | "payment links, whose amount is in the currency's smallest unit: 12346 (yen) and 12346 (fils) for the two invoices above" |
| the text invoice and the email show yen without decimals | target | "the text invoice and the invoice email, which should read "¥12,346" and "KWD 12.346" for a customer in the `en-US` locale" (plus the email's payment link: "the payment link in the email asked them to pay 1234568 yen … the link should have asked for 12346 yen") |
| the text invoice shows dinars with three decimals | target | "the text invoice and the invoice email, which should read "¥12,346" and "KWD 12.346" for a customer in the `en-US` locale" |
| the CSV export gives each currency's own decimals | target | "the CSV export of invoices" |
| a JPY payment of the whole total settles the invoice | target | "payments, which are taken at the same precision: a payment of `"12346"` should settle Tanaka Shoji's invoice, leaving `"0"` due" |
| USD invoices with tax keep their cents | keep | "Nothing should change for two-decimal currencies such as USD, EUR and GBP: their totals" |
| USD lines are rounded half up to the cent one by one | keep | "their totals, rounding" |
| a GBP payment link asks for pence | keep | "payment links" (in the list of what must stay exactly as it is) |
| the text invoice shows dollars and cents | keep | "formatting in each customer's locale" |
| a German customer's euros are written the German way | keep | "formatting in each customer's locale" |
| a unit price finer than a cent is shown as it was given | keep | "unit prices finer than a cent (still shown as given, such as "$0.125")" |
| USD payments may not be finer than a cent | keep | "payments (still refused when finer than a cent)" |
| paying more than is due, or in another currency, is refused | keep | "payments … must stay exactly as they are" |
| the CSV export keeps cents for USD | keep | "exports" |
| instalments split dollars to the cent | keep | "instalment plans" |
| a GBP email gives the amount in pounds and pence | keep | "formatting in each customer's locale", "payment links" |

Expected amounts in the display tests are computed with `Intl.NumberFormat(locale, {style: "currency", currency})`,
whose default fraction digits are the ISO 4217 exponents in Node's ICU data; no-break spaces are
normalized, and the amount must not continue into more digits ("¥12,346.00" fails).

## solution-alt

Written independently of the solution: the currency table is left without exponents, and `money.ts`
reads each currency's exponent from the platform (`Intl.NumberFormat(...).resolvedOptions().maximumFractionDigits`,
cached), exporting `currencyExponent`. The formatter drops its forced two digits and uses Intl's defaults;
unit prices use the exponent as their minimum. It touches `money.ts` and `format.ts` only.

## partial-display-missed

Fixes the arithmetic (the solution's `currency.ts` and `money.ts`) but leaves the formatter forcing two
fraction digits, so people still read "¥12,346.00" and "KWD 12.35". API amounts, links, CSV and payments
pass; the two display tests fail (target 8/10).

## partial-jpy-only

Special-cases the yen (`currency === "JPY" ? 0 : 2`) in the money code and the formatter, and leaves the
dinar at two decimals. Every JPY test passes; every KWD test fails (target 5/10).
