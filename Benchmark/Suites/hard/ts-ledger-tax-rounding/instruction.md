**LED-418: tax per invoice for customers whose tax office checks it that way**

Our Norwegian and Danish customers' accountants keep sending invoices back: their tax offices check VAT per invoice, one rounding per rate, and our invoices round each line's tax on its own, so the VAT is often a cent or two off what they expect. Finance agreed with the auditors in November how Ledger should do it, and wrote it down; it has never been built. Please build it.

**The setting**

- Customers get a `tax_rounding` field: `line` or `invoice`. It can be given when a customer is created (`POST /v1/customers`) and changed later (`PATCH /v1/customers/:id`), and every customer the API returns shows it. It is `line` when it is not given, and every customer that exists already has `line`.
- Any other value, `null` and the wrong case included, is a `400` with the error code `invalid_parameter`, the `param` `"tax_rounding"` and the message `tax_rounding must be one of line, invoice`, and changes nothing.

**The rules**

- A customer with `line` is taxed exactly as every customer is today.
- A customer with `invoice` is taxed per invoice, as the "Tax per invoice" section of `docs/rounding.md` sets out. Follow that section to the letter, rule by rule: it is finance's and the auditors' text, the amounts on these invoices are checked against the tax office's, and a cent off is a rejected invoice. Where the section and the code that is there today disagree, the section is right.
- Everything that shows or adds up an invoice's amounts must agree with the invoice: the invoice and its lines as the API returns them, its text and HTML renderings, the invoices CSV export, the tax summary, sales by product and the invoice register.
- An invoice is fixed once it is issued: it keeps the rounding its customer had when it was finalized, whatever the customer's setting becomes afterwards, while a draft follows its customer's setting as it is now. Invoices issued before this change were issued per line, and stay that way.
- Invoices show the rounding their tax uses as `tax_rounding` (`line` or `invoice`), in every invoice the API returns, drafts included.

**Also**

- A data file saved by the current release must load and work as it does today: its customers have `line`, and its issued invoices were issued per line.
- Document the field in the API reference, add a line to the changelog, and add a test of your own.
- Everything else (customers taxed per line, payments, credit notes, invoice numbers, the other customer fields) stays as it is, and the tests that pass today keep passing.
