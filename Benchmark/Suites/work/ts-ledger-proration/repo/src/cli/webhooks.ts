import { pluralize } from "../util/strings.ts";
import { deliverDue, fetchSender } from "../webhooks/dispatcher.ts";
import type { Sender } from "../webhooks/dispatcher.ts";
import { describeSchedule } from "../webhooks/retry.ts";
import { table, UsageError } from "./io.ts";
import type { CliContext } from "./context.ts";

/**
 * `ledger webhooks deliver` sends the deliveries that are due, once; run it from cron every minute.
 * `ledger webhooks list` shows the endpoints and how many deliveries each has waiting.
 */
export async function webhooksCommand(context: CliContext, sub: string | undefined, send: Sender = fetchSender): Promise<number> {
  if (sub === "deliver") {
    const report = await deliverDue(context.services.deps, send);
    await context.store.save();
    context.io.out(
      `${pluralize(report.attempted, "delivery")} attempted: ${report.succeeded} succeeded, ${report.retrying} to retry, ${report.failed} failed.\n`,
    );
    return report.failed > 0 ? 1 : 0;
  }
  if (sub === "list") {
    const endpoints = context.services.webhooks.list();
    if (endpoints.length === 0) {
      context.io.out("No webhook endpoints.\n");
      return 0;
    }
    const pending = context.store.webhookDeliveries.all().filter((delivery) => delivery.status === "pending");
    const rows = endpoints.map((endpoint) => [
      endpoint.id,
      endpoint.active ? "active" : "disabled",
      endpoint.events.length === 0 ? "all" : endpoint.events.join(","),
      String(pending.filter((delivery) => delivery.endpoint_id === endpoint.id).length),
      endpoint.url,
    ]);
    context.io.out(table(["endpoint", "state", "events", "pending", "url"], rows, [3]));
    context.io.out(`Failed deliveries are ${describeSchedule()}.\n`);
    return 0;
  }
  throw new UsageError("webhooks what? deliver or list");
}
