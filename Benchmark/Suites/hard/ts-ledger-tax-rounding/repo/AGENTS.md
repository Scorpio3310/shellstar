# Working on Ledger

Ledger is an invoicing service in TypeScript: an HTTP API and a command line over one set of services
and a JSON-file store. Read `docs/architecture.md` for the layout and `docs/api.md` for what the API
promises.

## Running the tests

```
npm test
```

That runs `node --test` over `test/**/*.test.ts`; it takes under a second. To run one file:
`node --test test/api/payments.test.ts`. There is nothing to install, no build step, and the tests never
use the network. Keep the whole suite passing.

## TypeScript without a build

Node (22.18 or later) runs the `.ts` files directly by stripping the types, so only erasable syntax is
allowed:

- no `enum`, `namespace` or `module` blocks, parameter properties (`constructor(private x)`),
  `import x = require()`, `export =`, decorators or JSX;
- relative imports name the file with its `.ts` extension: `import { add } from "../money/money.ts"`;
- types are imported with `import type`;
- `tsconfig.json` is for editors only; nothing runs `tsc`.

## Layout

```
src/
  main.ts            entry point: node src/main.ts <command>
  app.ts             createApp(deps).handle(request): the HTTP API as a function
  services.ts        every service, built from { store, clock, ids, config }
  config.ts          settings from a file and LEDGER_* variables
  http/              router, auth, errors, pagination, idempotency, rate limits, server
  routes/            one file per resource: parse, call a service, serialize
  serializers/       records as the API returns them
  money/             Decimal (exact), Money (minor units), currencies, formatting
  customers/ invoices/ payments/ credit-notes/ tax/ products/
  recurring/ reminders/ statements/ webhooks/ events/
                     one domain each: types, input parsing, a service
  render/            invoices and emails as text and HTML
  reports/           report definitions, the column registry and layouts, CSV/text/HTML writers,
                     saved reports (see docs/reports.md)
  preferences/       column layouts saved for the account or for a customer
  export/ import/    CSV out and in
  store/             memory and JSON-file stores, migrations, repositories
  cli/               one file per command
  util/              clock, ids, dates, strings, errors
test/                mirrors src/; helpers.ts has makeApp, get/post/patch/del, createCustomer, issueInvoice, …
docs/                api.md, architecture.md, reports.md, rounding.md
```

## Conventions

- Money is `Money` (whole minor units) or `Decimal`; never do arithmetic on floats. Amounts leave the
  service as decimal strings (`toDecimalString`) or formatted text (`formatMoney`).
- How amounts and tax are rounded is in `docs/rounding.md`, finance's rules; follow it to the letter.
- Services throw `ValidationError` (with the field), `NotFoundError` or `ConflictError` (with a code);
  `http/errors.ts` turns them into responses. Routes do not build error bodies themselves.
- Time comes from `deps.clock` and ids from `deps.ids`, never `new Date()` or `Math.random()` in domain
  code, so the tests can fix both.
- Lists are newest first (`newestFirst` in `store/page.ts`).
- A change to the API is a change to `docs/api.md` too; a change to a report or its columns is a change
  to `docs/reports.md` (a test checks the column tables).
- Tests go through `createApp().handle` for behaviour a client sees, and call functions directly for
  the rest. Write the test first when fixing a bug.
