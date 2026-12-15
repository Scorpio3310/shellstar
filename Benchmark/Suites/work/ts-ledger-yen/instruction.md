**Wrong amounts on yen and dinar invoices**

Support forwarded two complaints this week.

Tanaka Shoji, a customer we bill in Japanese yen (JPY), received an invoice for 2.5 hours at ¥4,938.27 an hour. The invoice and the email said the total was "¥12,345.68", and the payment link in the email asked them to pay 1234568 yen. Yen have no decimals: the total should have been ¥12,346, and the link should have asked for 12346 yen.

A customer we bill in Kuwaiti dinars (KWD) says the payment link for an invoice of 12.346 dinars asked for roughly a tenth of that.

What we expect: every amount follows its currency's ISO 4217 minor unit. JPY has no decimals, KWD has three (1,000 fils to the dinar), and every other currency we support has two, as now. Each line's amount, and each line's tax, is rounded half up (away from zero) to the currency's smallest unit, and the invoice's totals are the sums of those rounded lines. So two JPY lines of ¥0.50 each come to ¥1 each and ¥2 in all; two KWD lines of 0.0005 each come to 0.001 each and 0.002 in all.

This has to be right everywhere an amount appears:

- the invoice amounts in the API (`"12346"` for that JPY invoice, `"12.346"` for the KWD one, with no other number of decimals);
- the text invoice and the invoice email, which should read "¥12,346" and "KWD 12.346" for a customer in the `en-US` locale;
- payment links, whose amount is in the currency's smallest unit: 12346 (yen) and 12346 (fils) for the two invoices above;
- the CSV export of invoices;
- payments, which are taken at the same precision: a payment of `"12346"` should settle Tanaka Shoji's invoice, leaving `"0"` due.

Nothing should change for two-decimal currencies such as USD, EUR and GBP: their totals, rounding, formatting in each customer's locale, unit prices finer than a cent (still shown as given, such as "$0.125"), payment links, payments (still refused when finer than a cent), exports and instalment plans must stay exactly as they are.

Run the tests with `npm test`.
