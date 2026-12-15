import { createApp } from "../app.ts";
import { listen } from "../http/server.ts";
import { UsageError } from "./io.ts";
import type { CliContext } from "./context.ts";

/** `ledger serve [--port N]`: the HTTP API, until the process is stopped. */
export async function serveCommand(context: CliContext, options: { port?: string }): Promise<number> {
  const port = options.port === undefined ? context.config.port : Number(options.port);
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new UsageError("--port must be a port number");
  if (context.config.apiKeys.length === 0) {
    context.io.err("warning: no API keys are configured, so every /v1 request will be refused (LEDGER_API_KEYS)\n");
  }
  const { services } = context;
  const app = createApp(services.deps, { log: (line) => context.io.err(line + "\n") });
  const server = listen(app, port, (line) => context.io.err(line + "\n"));
  context.io.err(`ledger listening on http://localhost:${port}\n`);
  await new Promise<void>((resolve) => {
    const stop = () => server.close(() => resolve());
    process.once("SIGINT", stop);
    process.once("SIGTERM", stop);
  });
  return 0;
}
