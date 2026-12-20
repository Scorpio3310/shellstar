import { escapeCell } from "../../export/csv.ts";
import type { Cell } from "../../export/csv.ts";

/**
 * CSV for the spreadsheet at the other end. Excel in much of Europe reads `;` as the separator, because
 * the comma is the decimal mark there, and only takes UTF-8 for what it is when the file starts with a BOM.
 * Everything else about the file (quoting, CRLF, formulas defused) is as `export/csv.ts` has it.
 */
export type CsvDelimiter = "," | ";" | "\t";

export interface CsvOptions {
  delimiter: CsvDelimiter;
  /** Start the file with a UTF-8 byte order mark. */
  bom: boolean;
}

export const DEFAULT_CSV: CsvOptions = Object.freeze({ delimiter: ",", bom: false });

const BY_NAME: Record<string, CsvDelimiter> = { comma: ",", semicolon: ";", tab: "\t" };

export const DELIMITER_NAMES: readonly string[] = Object.keys(BY_NAME);

/** A delimiter by its name in a URL or on the command line: comma, semicolon or tab. */
export function delimiterNamed(name: string): CsvDelimiter | undefined {
  return BY_NAME[name];
}

/** One field. `escapeCell` quotes fields that hold a comma; another delimiter needs quoting too. */
export function dialectField(cell: Cell, delimiter: CsvDelimiter): string {
  const text = escapeCell(cell);
  if (delimiter === "," || text.startsWith('"') || !text.includes(delimiter)) return text;
  return `"${text}"`;
}

/** One record, CRLF at the end. */
export function dialectLine(cells: readonly Cell[], delimiter: CsvDelimiter): string {
  return cells.map((cell) => dialectField(cell, delimiter)).join(delimiter) + "\r\n";
}
