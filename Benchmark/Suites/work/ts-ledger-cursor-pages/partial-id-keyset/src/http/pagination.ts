import { ApiError, invalidParameter } from "./errors.ts";
import type { PageRequest } from "../store/page.ts";

export const DEFAULT_PER_PAGE = 20;
export const MAX_PER_PAGE = 100;

export interface Page extends PageRequest {
  page: number;
  per_page: number;
}

function wholeNumber(query: URLSearchParams, name: string, fallback: number, min: number, max: number): number {
  const raw = query.get(name);
  if (raw === null) return fallback;
  if (!/^\d+$/.test(raw)) throw invalidParameter(name, `${name} must be a whole number from ${min} to ${max}`);
  const value = Number(raw);
  if (value < min || value > max) throw invalidParameter(name, `${name} must be a whole number from ${min} to ${max}`);
  return value;
}

/** `page` counts from 1; `per_page` is 1 to 100, 20 when not given. */
export function parsePage(query: URLSearchParams): Page {
  const perPage = wholeNumber(query, "per_page", DEFAULT_PER_PAGE, 1, MAX_PER_PAGE);
  const page = wholeNumber(query, "page", 1, 1, 1_000_000);
  return { page, per_page: perPage, offset: (page - 1) * perPage, limit: perPage };
}

/** `limit` of a cursor-paged list: 1 to 100, 20 when not given. */
export function parseLimit(query: URLSearchParams): number {
  return wholeNumber(query, "limit", DEFAULT_PER_PAGE, 1, MAX_PER_PAGE);
}

/** Where a cursor-paged list stopped: the id of the last record of a page. */
export interface Position {
  readonly id: string;
}

/** Cursors are opaque to clients: base64url of the last id. Only this module reads them. */
export function encodeCursor(position: Position): string {
  return Buffer.from(position.id, "utf8").toString("base64url");
}

export function decodeCursor(text: string): Position {
  const invalid = new ApiError(400, "invalid_cursor", "cursor is not one this list gave out; start again without it", "cursor");
  if (!/^[A-Za-z0-9_-]{1,400}$/.test(text)) throw invalid;
  const id = Buffer.from(text, "base64url").toString("utf8");
  if (!/^inv_[0-9a-z]+$/.test(id)) throw invalid;
  return { id };
}

/**
 * One page of a list sorted newest first: the records with a smaller id than `after` (all of them when it
 * is null), at most `limit`, and the cursor for the page after, or null when there is none.
 */
export function cursorPage<T extends Position>(sorted: readonly T[], after: Position | null, limit: number): { items: T[]; next: string | null } {
  const rest = after === null ? sorted : sorted.filter((item) => item.id < after.id);
  const items = rest.slice(0, limit);
  return { items, next: rest.length > limit ? encodeCursor(items[items.length - 1]) : null };
}

/** The body of every page-numbered list. */
export function pageBody<T>(data: T[], page: Page, total: number): { data: T[]; page: number; per_page: number; total: number } {
  return { data, page: page.page, per_page: page.per_page, total };
}
