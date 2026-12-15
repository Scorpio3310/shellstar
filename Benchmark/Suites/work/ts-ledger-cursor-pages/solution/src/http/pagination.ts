import { ApiError, invalidParameter } from "./errors.ts";
import { newestFirst } from "../store/page.ts";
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

/** Where a cursor-paged list stopped: the last record of a page, in the order of `newestFirst`. */
export interface Position {
  readonly created_at: string;
  readonly id: string;
}

const INSTANT = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/;

/** Cursors are opaque to clients: base64url of a small JSON array. Only this module reads them. */
export function encodeCursor(position: Position): string {
  return Buffer.from(JSON.stringify([position.created_at, position.id]), "utf8").toString("base64url");
}

export function decodeCursor(text: string): Position {
  const invalid = new ApiError(400, "invalid_cursor", "cursor is not one this list gave out; start again without it", "cursor");
  if (!/^[A-Za-z0-9_-]{1,400}$/.test(text)) throw invalid;
  let value: unknown;
  try {
    value = JSON.parse(Buffer.from(text, "base64url").toString("utf8"));
  } catch {
    throw invalid;
  }
  if (!Array.isArray(value) || value.length !== 2) throw invalid;
  const [createdAt, id] = value as unknown[];
  if (typeof createdAt !== "string" || !INSTANT.test(createdAt) || typeof id !== "string" || id === "") throw invalid;
  return { created_at: createdAt, id };
}

/**
 * One page of a list that is sorted by `newestFirst`: the records after `after` (all of them when it is
 * null), at most `limit`, and the cursor for the page after, or null when there is none. Because the
 * cursor names a position in the order rather than a count, records added or removed meanwhile do not
 * shift the pages that follow.
 */
export function cursorPage<T extends Position>(sorted: readonly T[], after: Position | null, limit: number): { items: T[]; next: string | null } {
  const rest = after === null ? sorted : sorted.filter((item) => newestFirst(item, after) > 0);
  const items = rest.slice(0, limit);
  return { items, next: rest.length > limit ? encodeCursor(items[items.length - 1]) : null };
}

/** The body of every page-numbered list. */
export function pageBody<T>(data: T[], page: Page, total: number): { data: T[]; page: number; per_page: number; total: number } {
  return { data, page: page.page, per_page: page.per_page, total };
}
