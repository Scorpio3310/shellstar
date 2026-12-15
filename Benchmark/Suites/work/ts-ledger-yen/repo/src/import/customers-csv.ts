import { parseCsv } from "../export/csv.ts";
import { ValidationError, ConflictError } from "../util/errors.ts";
import { parseNewCustomer } from "../customers/validation.ts";
import type { NewCustomer } from "../customers/validation.ts";
import type { CustomerService } from "../customers/service.ts";

export const IMPORT_COLUMNS = ["name", "email", "currency", "locale", "payment_terms_days", "tax_exempt", "tax_id"] as const;
const REQUIRED = ["name", "email", "currency"];

export interface ImportProblem {
  /** The line of the file, counting the header as line 1. */
  line: number;
  message: string;
}

export interface ImportReport {
  /** Data rows in the file. */
  rows: number;
  created: number;
  skipped: number;
  problems: ImportProblem[];
}

function rowToBody(header: readonly string[], row: readonly string[]): Record<string, unknown> {
  const body: Record<string, unknown> = {};
  header.forEach((column, index) => {
    const value = (row[index] ?? "").trim();
    if (value === "") return;
    if (column === "payment_terms_days") body[column] = /^\d+$/.test(value) ? Number(value) : value;
    else if (column === "tax_exempt") body[column] = ["true", "yes", "1"].includes(value.toLowerCase()) ? true : ["false", "no", "0"].includes(value.toLowerCase()) ? false : value;
    else body[column] = value;
  });
  return body;
}

/**
 * Reads customers from a CSV file with a header row (any order of IMPORT_COLUMNS). Every row is checked
 * first; nothing is created unless every row is good, so an import can be fixed and run again. Customers
 * whose email exists already are skipped, not duplicated.
 */
export function importCustomers(service: CustomerService, csv: string, options: { dryRun?: boolean } = {}): ImportReport {
  const rows = parseCsv(csv).filter((row) => row.some((cell) => cell.trim() !== ""));
  const report: ImportReport = { rows: Math.max(0, rows.length - 1), created: 0, skipped: 0, problems: [] };
  if (rows.length === 0) {
    report.problems.push({ line: 1, message: "The file is empty" });
    return report;
  }
  const header = rows[0].map((column) => column.trim().toLowerCase());
  for (const column of header) {
    if (!(IMPORT_COLUMNS as readonly string[]).includes(column)) report.problems.push({ line: 1, message: `Unknown column: ${column}` });
  }
  for (const column of REQUIRED) {
    if (!header.includes(column)) report.problems.push({ line: 1, message: `Missing column: ${column}` });
  }
  if (report.problems.length > 0) return report;
  const parsed: { line: number; customer: NewCustomer }[] = [];
  const seen = new Set<string>();
  rows.slice(1).forEach((row, index) => {
    const line = index + 2;
    try {
      const customer = parseNewCustomer(rowToBody(header, row));
      const email = customer.email.toLowerCase();
      if (seen.has(email)) throw new ValidationError(`${customer.email} appears twice in the file`, "email");
      seen.add(email);
      parsed.push({ line, customer });
    } catch (error) {
      if (!(error instanceof ValidationError)) throw error;
      report.problems.push({ line, message: error.message });
    }
  });
  if (report.problems.length > 0 || options.dryRun) return report;
  for (const { customer } of parsed) {
    try {
      service.create(customer);
      report.created += 1;
    } catch (error) {
      if (!(error instanceof ConflictError) || error.code !== "email_taken") throw error;
      report.skipped += 1;
    }
  }
  return report;
}
