import { readFile } from "node:fs/promises";

export interface CompanyDetails {
  name: string;
  email: string;
  /** Lines of the postal address, as printed in an invoice's header. */
  address: string[];
  tax_id: string | null;
}

export interface LedgerConfig {
  /** Where the JSON-file store lives. Null keeps everything in memory, as the tests do. */
  dataFile: string | null;
  /** Bearer tokens the API accepts. An empty list refuses every request but /health. */
  apiKeys: string[];
  port: number;
  defaultLocale: string;
  defaultPaymentTermsDays: number;
  company: CompanyDetails;
  /** Requests each API key may make per minute; 0 for no limit. */
  rateLimitPerMinute: number;
  /** How often `serve` sends the webhook deliveries that are due, in seconds; 0 leaves it to cron. */
  webhookIntervalSeconds: number;
  payments: {
    /** The payment provider's hosted checkout, without a trailing slash. */
    baseUrl: string;
    /** Signs payment links, so that the checkout can tell an amount was not changed on the way. */
    secret: string;
  };
}

export function defaultConfig(): LedgerConfig {
  return {
    dataFile: null,
    apiKeys: [],
    port: 8080,
    defaultLocale: "en-US",
    defaultPaymentTermsDays: 30,
    company: { name: "Ledger Demo Ltd", email: "billing@ledger.example", address: [], tax_id: null },
    rateLimitPerMinute: 600,
    webhookIntervalSeconds: 15,
    payments: { baseUrl: "https://pay.ledger.example", secret: "development-only-secret" },
  };
}

type Env = Record<string, string | undefined>;

export class ConfigError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "ConfigError";
  }
}

/**
 * The configuration: defaults, then the JSON file (`--config` or LEDGER_CONFIG), then LEDGER_* variables.
 * A later source wins field by field.
 */
export async function loadConfig(options: { file?: string | null; env?: Env } = {}): Promise<LedgerConfig> {
  const env = options.env ?? process.env;
  const config = defaultConfig();
  const file = options.file ?? env.LEDGER_CONFIG ?? null;
  if (file) mergeFile(config, await readJson(file), file);
  applyEnv(config, env);
  return config;
}

async function readJson(path: string): Promise<unknown> {
  let text: string;
  try {
    text = await readFile(path, "utf8");
  } catch (error) {
    throw new ConfigError(`Can't read the configuration ${path}: ${(error as Error).message}`);
  }
  try {
    return JSON.parse(text);
  } catch (error) {
    throw new ConfigError(`${path} is not JSON: ${(error as Error).message}`);
  }
}

function mergeFile(config: LedgerConfig, raw: unknown, path: string): void {
  if (typeof raw !== "object" || raw === null || Array.isArray(raw)) throw new ConfigError(`${path} must hold a JSON object`);
  const file = raw as Record<string, unknown>;
  const known = ["data_file", "api_keys", "port", "default_locale", "default_payment_terms_days", "company", "payments", "rate_limit_per_minute", "webhook_interval_seconds"];
  for (const key of Object.keys(file)) {
    if (!known.includes(key)) throw new ConfigError(`${path}: unknown setting "${key}"`);
  }
  if (file.data_file !== undefined) config.dataFile = expectString(file.data_file, "data_file", path);
  if (file.api_keys !== undefined) {
    if (!Array.isArray(file.api_keys) || !file.api_keys.every((key) => typeof key === "string" && key.length > 0)) {
      throw new ConfigError(`${path}: api_keys must be a list of strings`);
    }
    config.apiKeys = [...file.api_keys];
  }
  if (file.port !== undefined) config.port = expectPort(file.port, `${path}: port`);
  if (file.default_locale !== undefined) config.defaultLocale = expectString(file.default_locale, "default_locale", path);
  if (file.default_payment_terms_days !== undefined) {
    const days = file.default_payment_terms_days;
    if (typeof days !== "number" || !Number.isInteger(days) || days < 0 || days > 365) {
      throw new ConfigError(`${path}: default_payment_terms_days must be a whole number from 0 to 365`);
    }
    config.defaultPaymentTermsDays = days;
  }
  if (file.rate_limit_per_minute !== undefined) {
    const limit = file.rate_limit_per_minute;
    if (typeof limit !== "number" || !Number.isInteger(limit) || limit < 0) {
      throw new ConfigError(`${path}: rate_limit_per_minute must be a whole number, 0 for no limit`);
    }
    config.rateLimitPerMinute = limit;
  }
  if (file.webhook_interval_seconds !== undefined) {
    config.webhookIntervalSeconds = expectInterval(file.webhook_interval_seconds, `${path}: webhook_interval_seconds`);
  }
  if (file.company !== undefined) {
    const company = file.company as Record<string, unknown>;
    if (company.name !== undefined) config.company.name = expectString(company.name, "company.name", path);
    if (company.email !== undefined) config.company.email = expectString(company.email, "company.email", path);
    if (company.tax_id !== undefined) config.company.tax_id = expectString(company.tax_id, "company.tax_id", path);
    if (company.address !== undefined) {
      if (!Array.isArray(company.address) || !company.address.every((line) => typeof line === "string")) {
        throw new ConfigError(`${path}: company.address must be a list of lines`);
      }
      config.company.address = [...company.address];
    }
  }
  if (file.payments !== undefined) {
    const payments = file.payments as Record<string, unknown>;
    if (payments.base_url !== undefined) config.payments.baseUrl = trimSlash(expectString(payments.base_url, "payments.base_url", path));
    if (payments.secret !== undefined) config.payments.secret = expectString(payments.secret, "payments.secret", path);
  }
}

function applyEnv(config: LedgerConfig, env: Env): void {
  if (env.LEDGER_DATA_FILE) config.dataFile = env.LEDGER_DATA_FILE;
  if (env.LEDGER_API_KEYS) config.apiKeys = env.LEDGER_API_KEYS.split(",").map((key) => key.trim()).filter(Boolean);
  if (env.LEDGER_PORT) config.port = expectPort(Number(env.LEDGER_PORT), "LEDGER_PORT");
  if (env.LEDGER_DEFAULT_LOCALE) config.defaultLocale = env.LEDGER_DEFAULT_LOCALE;
  if (env.LEDGER_COMPANY_NAME) config.company.name = env.LEDGER_COMPANY_NAME;
  if (env.LEDGER_PAYMENT_BASE_URL) config.payments.baseUrl = trimSlash(env.LEDGER_PAYMENT_BASE_URL);
  if (env.LEDGER_PAYMENT_SECRET) config.payments.secret = env.LEDGER_PAYMENT_SECRET;
  if (env.LEDGER_RATE_LIMIT) {
    const limit = Number(env.LEDGER_RATE_LIMIT);
    if (!Number.isInteger(limit) || limit < 0) throw new ConfigError("LEDGER_RATE_LIMIT must be a whole number, 0 for no limit");
    config.rateLimitPerMinute = limit;
  }
  if (env.LEDGER_WEBHOOK_INTERVAL) {
    config.webhookIntervalSeconds = expectInterval(Number(env.LEDGER_WEBHOOK_INTERVAL), "LEDGER_WEBHOOK_INTERVAL");
  }
}

function expectInterval(value: unknown, name: string): number {
  if (typeof value !== "number" || !Number.isInteger(value) || value < 0 || value > 3600) {
    throw new ConfigError(`${name} must be a whole number of seconds from 0 to 3600, 0 for none`);
  }
  return value;
}

function expectString(value: unknown, name: string, path: string): string {
  if (typeof value !== "string" || value === "") throw new ConfigError(`${path}: ${name} must be a non-empty string`);
  return value;
}

function expectPort(value: unknown, name: string): number {
  if (typeof value !== "number" || !Number.isInteger(value) || value < 1 || value > 65535) {
    throw new ConfigError(`${name} must be a port number`);
  }
  return value;
}

function trimSlash(url: string): string {
  return url.replace(/\/+$/, "");
}
