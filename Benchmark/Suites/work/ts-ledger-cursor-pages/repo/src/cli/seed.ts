import { UsageError } from "./io.ts";
import type { CliContext } from "./context.ts";

/**
 * `ledger seed`: a handful of customers, tax rates and invoices, for trying the API on a fresh data file.
 * Refuses to touch a store that has customers already.
 */
export async function seedCommand(context: CliContext): Promise<number> {
  if (!context.config.dataFile) throw new UsageError("seed writes to the data file; set LEDGER_DATA_FILE or data_file first");
  const { customers, taxRates, invoices, payments } = context.services;
  if (context.store.customers.count() > 0) throw new UsageError("The store has customers already; seed only fills an empty one");
  const vat = taxRates.create({ name: "VAT", percent: "20", country: "GB" });
  const nySales = taxRates.create({ name: "Sales tax (NY)", percent: "8.875", country: "US" });
  const harbour = customers.create({
    name: "Harbour Coffee Roasters",
    email: "accounts@harbour.example",
    currency: "GBP",
    locale: "en-GB",
    payment_terms_days: 14,
    address: { line1: "4 Quay Street", line2: null, city: "Bristol", postal_code: "BS1 4DB", country: "GB" },
  });
  const northwind = customers.create({
    name: "Northwind Analytics",
    email: "ap@northwind.example",
    currency: "USD",
    payment_terms_days: 30,
  });
  const first = invoices.create({
    customer_id: harbour.id,
    lines: [
      { description: "Espresso machine service", quantity: "1", unit_price: "180.00", tax_rate_id: vat.id },
      { description: "Grinder burrs", quantity: "2", unit_price: "34.50", tax_rate_id: vat.id },
    ],
    memo: "Thank you for your business.",
    po_number: "HCR-2291",
  });
  invoices.finalize(first.id);
  const second = invoices.create({
    customer_id: northwind.id,
    lines: [
      { description: "Data pipeline review (hours)", quantity: "12.5", unit_price: "140.00", tax_rate_id: nySales.id },
      { description: "Hosted dashboard, monthly", quantity: "1", unit_price: "49.99", tax_rate_id: null },
    ],
    memo: null,
    po_number: null,
  });
  invoices.finalize(second.id);
  payments.record({ invoice_id: second.id, amount: "500.00", currency: "USD", method: "bank_transfer", reference: "NW-88121", received_on: null });
  await context.store.save();
  context.io.out(`Seeded ${context.config.dataFile}: 2 customers, 2 tax rates, 2 invoices, 1 payment.\n`);
  return 0;
}
