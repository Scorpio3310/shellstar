import { hasPrefix } from "../util/ids.ts";

/**
 * A column layout for one report: which of its columns are shown, and in which order. The account has one
 * default layout per report; a customer can have their own, which wins when a report is run for them
 * (their ageing report, the CSV their bookkeeper imports every month).
 *
 * Stored as the person chose it, so that a layout keeps meaning the same when a later release adds
 * columns to a report: columns it does not name come after the ones it does, in the report's order.
 */
export interface ColumnPreference {
  id: string;
  report: string;
  /** The customer the layout is for; null for the account's default layout. */
  customer_id: string | null;
  /** Columns in the order they are shown first. May name a report's optional columns to show them. */
  columns: string[];
  /** Columns left out, default or not. */
  hidden: string[];
  created_at: string;
  updated_at: string;
}

/** Whose layout: the account's default one, or a customer's. */
export type LayoutScope = { kind: "account" } | { kind: "customer"; customerId: string };

export const ACCOUNT_SCOPE = "default";

/** A scope as URLs and the command line name it: `default`, or a customer's id. */
export function parseScope(text: string): LayoutScope | null {
  if (text === ACCOUNT_SCOPE) return { kind: "account" };
  if (hasPrefix(text, "cus")) return { kind: "customer", customerId: text };
  return null;
}

export function scopeName(scope: LayoutScope): string {
  return scope.kind === "account" ? ACCOUNT_SCOPE : scope.customerId;
}

export function scopeOf(preference: ColumnPreference): LayoutScope {
  return preference.customer_id === null ? { kind: "account" } : { kind: "customer", customerId: preference.customer_id };
}

export function sameScope(preference: ColumnPreference, scope: LayoutScope): boolean {
  return scope.kind === "account" ? preference.customer_id === null : preference.customer_id === scope.customerId;
}
