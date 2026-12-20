/**
 * Data files from older releases, brought up to the current layout as they are read. A file is only
 * rewritten in the new layout at the next save, so a deployment can still roll back until then.
 *
 * Version history:
 *   0  ledger 3.x: customers had `terms_days`, lines had `tax_rate`, numbering used `counters`.
 *   1  ledger 4.0 and later.
 */
export const CURRENT_VERSION = 1;

type Raw = Record<string, unknown>;

export class MigrationError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "MigrationError";
  }
}

function records(data: Raw, name: string): Raw[] {
  const value = data[name];
  if (value === undefined) return [];
  if (!Array.isArray(value)) throw new MigrationError(`"${name}" must be a list`);
  return value as Raw[];
}

function rename(record: Raw, from: string, to: string): void {
  if (from in record && !(to in record)) {
    record[to] = record[from];
  }
  delete record[from];
}

/** 3.x to 4.0. */
function fromVersion0(data: Raw): Raw {
  for (const customer of records(data, "customers")) {
    rename(customer, "terms_days", "payment_terms_days");
    customer.archived_at ??= null;
    customer.tax_id ??= null;
  }
  for (const invoice of records(data, "invoices")) {
    for (const line of records(invoice, "lines")) rename(line, "tax_rate", "tax_rate_id");
    invoice.marked_uncollectible_at ??= null;
  }
  rename(data, "counters", "sequences");
  data.version = 1;
  return data;
}

const STEPS: Record<number, (data: Raw) => Raw> = { 0: fromVersion0 };

/**
 * Fields added within version 1, filled in for files written before them. Since 4.3 every customer has a
 * `tax_rounding`, and every issued invoice the one it was issued with: before 4.3 that was always `line`.
 */
function fillDefaults(data: Raw): Raw {
  for (const customer of records(data, "customers")) customer.tax_rounding ??= "line";
  for (const invoice of records(data, "invoices")) {
    if (typeof invoice.status === "string" && invoice.status !== "draft") invoice.tax_rounding ??= "line";
  }
  return data;
}

/** The file's data in the current layout. Files from a newer release are refused rather than guessed at. */
export function migrate(data: Raw): Raw {
  let version = data.version === undefined ? 0 : data.version;
  if (typeof version !== "number" || !Number.isInteger(version) || version < 0) {
    throw new MigrationError(`unknown store version ${String(version)}`);
  }
  if (version > CURRENT_VERSION) throw new MigrationError(`unknown store version ${version}; this file is from a newer release`);
  let current = data;
  while (version < CURRENT_VERSION) {
    const step = STEPS[version];
    if (!step) throw new MigrationError(`no way to read store version ${version}`);
    current = step(current);
    version += 1;
  }
  return fillDefaults(current);
}
