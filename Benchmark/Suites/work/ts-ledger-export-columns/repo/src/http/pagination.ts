import { invalidParameter } from "./errors.ts";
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

/** The body of every page-numbered list. */
export function pageBody<T>(data: T[], page: Page, total: number): { data: T[]; page: number; per_page: number; total: number } {
  return { data, page: page.page, per_page: page.per_page, total };
}
