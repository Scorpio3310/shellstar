import type { Clock } from "./util/clock.ts";
import type { IdGenerator } from "./util/ids.ts";
import type { LedgerConfig } from "./config.ts";
import type { Store } from "./store/store.ts";

/** What every service is built from. The tests pass a memory store, a manual clock and sequential ids. */
export interface Deps {
  store: Store;
  clock: Clock;
  ids: IdGenerator;
  config: LedgerConfig;
}
