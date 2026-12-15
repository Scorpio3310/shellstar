import { loadConfig } from "../config.ts";
import type { LedgerConfig } from "../config.ts";
import { systemClock } from "../util/clock.ts";
import type { Clock } from "../util/clock.ts";
import { randomIds } from "../util/ids.ts";
import type { IdGenerator } from "../util/ids.ts";
import { createMemoryStore } from "../store/memory-store.ts";
import { openJsonFileStore } from "../store/json-file-store.ts";
import type { Store } from "../store/store.ts";
import { createServices } from "../services.ts";
import type { Services } from "../services.ts";
import type { Io } from "./io.ts";
import type { Sender } from "../webhooks/dispatcher.ts";

export interface CliContext {
  io: Io;
  config: LedgerConfig;
  services: Services;
  store: Store;
}

export interface ContextOptions {
  configFile?: string | null;
  clock?: Clock;
  ids?: IdGenerator;
  /** For tests: a store to use instead of the configured one. */
  store?: Store;
  /** For tests: how webhook deliveries are sent. */
  send?: Sender;
}

export async function openContext(io: Io, options: ContextOptions = {}): Promise<CliContext> {
  const config = await loadConfig({ file: options.configFile ?? null, env: io.env });
  const store = options.store ?? (config.dataFile ? await openJsonFileStore(config.dataFile) : createMemoryStore());
  const services = createServices({ store, config, clock: options.clock ?? systemClock, ids: options.ids ?? randomIds });
  return { io, config, services, store };
}
