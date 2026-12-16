import { createApp } from "../app.ts";
import { listen } from "../http/server.ts";
import { deliverDue, fetchSender } from "../webhooks/dispatcher.ts";
import type { Sender } from "../webhooks/dispatcher.ts";
import { UsageError } from "./io.ts";
import type { CliContext } from "./context.ts";

/**
 * `ledger serve [--port N]`: the HTTP API, until the process is stopped. Every `webhook_interval_seconds` it
 * also sends the webhook deliveries that are due, as `ledger webhooks deliver` does; a run that is still
 * waiting on slow endpoints when the next one starts keeps going alongside it.
 */
export async function serveCommand(context: CliContext, options: { port?: string }, send: Sender = fetchSender): Promise<number> {
  const port = options.port === undefined ? context.config.port : Number(options.port);
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new UsageError("--port must be a port number");
  if (context.config.apiKeys.length === 0) {
    context.io.err("warning: no API keys are configured, so every /v1 request will be refused (LEDGER_API_KEYS)\n");
  }
  const { services } = context;
  const log = (line: string) => context.io.err(line + "\n");
  const app = createApp(services.deps, { log });
  const server = listen(app, port, log);
  context.io.err(`ledger listening on http://localhost:${port}\n`);
  const interval = context.config.webhookIntervalSeconds;
  const timer =
    interval > 0
      ? setInterval(() => {
          deliverDue(services.deps, send)
            .then(async (report) => {
              await context.store.save();
              if (report.attempted > 0 || report.failed > 0) {
                log(`webhooks: ${report.attempted} attempted, ${report.succeeded} succeeded, ${report.retrying} to retry, ${report.failed} failed`);
              }
            })
            .catch((error: unknown) => log(`webhooks: ${error instanceof Error ? (error.stack ?? error.message) : String(error)}`));
        }, interval * 1000)
      : null;
  await new Promise<void>((resolve) => {
    const stop = () => {
      if (timer !== null) clearInterval(timer);
      server.close(() => resolve());
    };
    process.once("SIGINT", stop);
    process.once("SIGTERM", stop);
  });
  return 0;
}
