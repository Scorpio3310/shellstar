import { mkdir, readFile, rename, writeFile } from "node:fs/promises";
import { dirname } from "node:path";
import { MemoryStore } from "./memory-store.ts";
import { emptyData } from "./store.ts";
import { MigrationError, migrate } from "./migrations.ts";
import type { StoreData } from "./store.ts";

/**
 * The store of a single-machine deployment: everything in one JSON file, read at start and written whole
 * on save. A save writes a temporary file next to it and renames it over the old one, so a crash leaves
 * either the old file or the new one, never half of each.
 */
export class JsonFileStore extends MemoryStore {
  readonly path: string;

  constructor(path: string, data: StoreData) {
    super(data);
    this.path = path;
  }

  override async save(): Promise<void> {
    if (!this.dirty) return;
    await mkdir(dirname(this.path), { recursive: true });
    const temporary = `${this.path}.${process.pid}.tmp`;
    await writeFile(temporary, JSON.stringify(this.data(), null, 2) + "\n", "utf8");
    await rename(temporary, this.path);
    this.dirty = false;
  }
}

export async function openJsonFileStore(path: string): Promise<JsonFileStore> {
  let data: StoreData;
  try {
    data = parseStoreData(await readFile(path, "utf8"), path);
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
    data = emptyData();
  }
  return new JsonFileStore(path, data);
}

export function parseStoreData(text: string, path = "store"): StoreData {
  const raw: unknown = JSON.parse(text);
  if (typeof raw !== "object" || raw === null || Array.isArray(raw)) throw new Error(`${path}: not a ledger data file`);
  let parsed: Partial<StoreData>;
  try {
    parsed = migrate(raw as Record<string, unknown>) as Partial<StoreData>;
  } catch (error) {
    if (error instanceof MigrationError) throw new Error(`${path}: ${error.message}`);
    throw error;
  }
  const empty = emptyData();
  return {
    version: 1,
    customers: parsed.customers ?? empty.customers,
    invoices: parsed.invoices ?? empty.invoices,
    payments: parsed.payments ?? empty.payments,
    tax_rates: parsed.tax_rates ?? empty.tax_rates,
    credit_notes: parsed.credit_notes ?? empty.credit_notes,
    outbox: parsed.outbox ?? empty.outbox,
    events: parsed.events ?? empty.events,
    recurring: parsed.recurring ?? empty.recurring,
    products: parsed.products ?? empty.products,
    webhook_endpoints: parsed.webhook_endpoints ?? empty.webhook_endpoints,
    webhook_deliveries: parsed.webhook_deliveries ?? empty.webhook_deliveries,
    idempotency: parsed.idempotency ?? empty.idempotency,
    column_preferences: parsed.column_preferences ?? empty.column_preferences,
    saved_reports: parsed.saved_reports ?? empty.saved_reports,
    report_subscriptions: parsed.report_subscriptions ?? empty.report_subscriptions,
    report_deliveries: parsed.report_deliveries ?? empty.report_deliveries,
    sequences: parsed.sequences ?? empty.sequences,
  };
}
