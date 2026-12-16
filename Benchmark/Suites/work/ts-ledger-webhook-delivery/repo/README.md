# Ledger

Invoicing for small businesses: customers, invoices, payments, credit notes, recurring invoices,
reminders, reports, CSV exports and webhooks, behind a JSON HTTP API and a command line. One process, one data
file, no dependencies.

## Running it

Node 22.18 or later runs the TypeScript sources directly; there is nothing to install or build.

```
LEDGER_API_KEYS=sk_dev_1 LEDGER_DATA_FILE=./data/ledger.json npm start
```

```
curl -s localhost:8080/v1/customers -H 'Authorization: Bearer sk_dev_1' \
  -H 'Content-Type: application/json' \
  -d '{"name": "Harbour Coffee", "email": "ap@harbour.example", "currency": "GBP", "locale": "en-GB"}'
```

`node src/main.ts seed` fills an empty data file with a few customers and invoices to try things on.

## Command line

```
node src/main.ts help
node src/main.ts invoices list --status open
node src/main.ts invoices show INV-2026-0042
node src/main.ts export invoices --from 2026-01-01 --to 2026-03-31 --out q1.csv
node src/main.ts reminders --as-of 2026-04-01 --send
node src/main.ts recurring run
node src/main.ts webhooks deliver
node src/main.ts import customers customers.csv --dry-run
node src/main.ts statement cus_… --from 2026-01-01 --to 2026-03-31
node src/main.ts report list
node src/main.ts report aged-receivables --as-of 2026-03-31 --format csv --out ageing.csv
node src/main.ts report layout aged-receivables --customer cus_… --columns due_date,issued_on
node src/main.ts report deliver
```

Run `recurring run`, `reminders --send` and `report deliver` from cron; each does only what is due and can
run as often as you like. `serve` sends webhook deliveries itself every `webhook_interval_seconds`; without
`serve`, run `webhooks deliver` from cron instead.

## Configuration

A JSON file (`--config FILE` or `LEDGER_CONFIG`), then environment variables, which win.

| File key | Variable | Default | |
| --- | --- | --- | --- |
| `data_file` | `LEDGER_DATA_FILE` | none | The JSON data file. Without one, data lives in memory and is lost at exit. |
| `api_keys` | `LEDGER_API_KEYS` (comma-separated) | none | Bearer keys the API accepts. |
| `port` | `LEDGER_PORT` | 8080 | |
| `default_locale` | `LEDGER_DEFAULT_LOCALE` | `en-US` | For customers created without one. |
| `default_payment_terms_days` | | 30 | |
| `rate_limit_per_minute` | `LEDGER_RATE_LIMIT` | 600 | Per API key; 0 for none. |
| `webhook_interval_seconds` | `LEDGER_WEBHOOK_INTERVAL` | 15 | How often `serve` sends the webhook deliveries that are due; 0 for never. |
| `company.name`, `.email`, `.address`, `.tax_id` | `LEDGER_COMPANY_NAME` | | Printed on invoices and emails. |
| `payments.base_url` | `LEDGER_PAYMENT_BASE_URL` | | The payment provider's checkout. |
| `payments.secret` | `LEDGER_PAYMENT_SECRET` | | Signs payment links. Set it in production. |

## Documentation

- [docs/api.md](docs/api.md): the HTTP API.
- [docs/reports.md](docs/reports.md): reports, their columns, layouts and formats.
- [docs/architecture.md](docs/architecture.md): how the code is laid out, and where new things go.
- [CHANGELOG.md](CHANGELOG.md).

## Development

```
npm test
```

runs the whole suite with `node --test` in under a second. See [AGENTS.md](AGENTS.md) for the rules the
code follows.

## Licence

MIT.
