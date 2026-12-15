import { randomUUID } from "node:crypto";

/** The client's X-Request-Id when it sent a sensible one, so that both logs agree; a new one otherwise. */
export function requestId(headers: Record<string, string>): string {
  const given = headers["x-request-id"];
  if (given && /^[A-Za-z0-9._:-]{1,128}$/.test(given)) return given;
  return randomUUID();
}
