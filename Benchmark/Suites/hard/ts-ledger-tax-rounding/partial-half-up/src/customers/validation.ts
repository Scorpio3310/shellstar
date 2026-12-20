import { ValidationError } from "../util/errors.ts";
import { isKnownLocale } from "../money/format.ts";
import {
  asInput,
  has,
  nested,
  optionalBoolean,
  optionalInteger,
  optionalString,
  rejectUnknown,
  requireCurrency,
  requireEmail,
  requireOneOf,
  requireString,
} from "../validation/fields.ts";
import { TAX_ROUNDINGS } from "../tax/rounding.ts";
import type { TaxRounding } from "../tax/rounding.ts";
import type { Input } from "../validation/fields.ts";
import type { Address } from "./customer.ts";

export interface NewCustomer {
  name: string;
  email: string;
  currency: string;
  locale?: string;
  payment_terms_days?: number;
  tax_exempt?: boolean;
  tax_rounding?: TaxRounding;
  tax_id?: string | null;
  address?: Address | null;
}

export type CustomerChanges = Partial<Omit<NewCustomer, "currency">>;

const FIELDS = ["name", "email", "currency", "locale", "payment_terms_days", "tax_exempt", "tax_rounding", "tax_id", "address"];

function readTaxRounding(input: Input): TaxRounding | undefined {
  return has(input, "tax_rounding") ? requireOneOf(input, "tax_rounding", TAX_ROUNDINGS) : undefined;
}

function readLocale(input: Input): string | undefined {
  if (!has(input, "locale")) return undefined;
  const locale = requireString(input, "locale", 35);
  if (!isKnownLocale(locale)) throw new ValidationError(`Unknown locale: ${locale}`, "locale");
  return locale;
}

function readAddress(input: Input): Address | null | undefined {
  if (!has(input, "address")) return undefined;
  if (input.address === null) return null;
  return nested("address", () => {
    const address = asInput(input.address, "address");
    rejectUnknown(address, ["line1", "line2", "city", "postal_code", "country"]);
    const country = requireString(address, "country", 2).toUpperCase();
    if (!/^[A-Z]{2}$/.test(country)) throw new ValidationError("country must be a two-letter code", "country");
    return {
      line1: requireString(address, "line1", 200),
      line2: optionalString(address, "line2", 200) ?? null,
      city: requireString(address, "city", 100),
      postal_code: requireString(address, "postal_code", 20),
      country,
    };
  });
}

export function parseNewCustomer(body: unknown): NewCustomer {
  const input = asInput(body);
  rejectUnknown(input, FIELDS);
  return {
    name: requireString(input, "name", 200),
    email: requireEmail(input),
    currency: requireCurrency(input),
    locale: readLocale(input),
    payment_terms_days: optionalInteger(input, "payment_terms_days", 0, 365),
    tax_exempt: optionalBoolean(input, "tax_exempt"),
    tax_id: optionalString(input, "tax_id", 50),
    address: readAddress(input),
    ...(has(input, "tax_rounding") ? { tax_rounding: readTaxRounding(input) } : {}),
  };
}

export function parseCustomerChanges(body: unknown): CustomerChanges {
  const input = asInput(body);
  if (has(input, "currency")) {
    throw new ValidationError("A customer's currency cannot change; create a new customer instead", "currency");
  }
  rejectUnknown(input, FIELDS);
  const changes: CustomerChanges = {};
  if (has(input, "name")) changes.name = requireString(input, "name", 200);
  if (has(input, "email")) changes.email = requireEmail(input);
  const locale = readLocale(input);
  if (locale !== undefined) changes.locale = locale;
  const terms = optionalInteger(input, "payment_terms_days", 0, 365);
  if (terms !== undefined) changes.payment_terms_days = terms;
  const exempt = optionalBoolean(input, "tax_exempt");
  if (exempt !== undefined) changes.tax_exempt = exempt;
  const rounding = readTaxRounding(input);
  if (rounding !== undefined) changes.tax_rounding = rounding;
  const taxId = optionalString(input, "tax_id", 50);
  if (taxId !== undefined) changes.tax_id = taxId;
  const address = readAddress(input);
  if (address !== undefined) changes.address = address;
  return changes;
}
