import { timingSafeEqual } from "node:crypto";
import { ApiError } from "./errors.ts";
import type { Request } from "./types.ts";

function same(a: string, b: string): boolean {
  const x = Buffer.from(a);
  const y = Buffer.from(b);
  return x.length === y.length && timingSafeEqual(x, y);
}

/** Every /v1 request carries `Authorization: Bearer <key>` with one of the configured keys. */
export function authenticate(request: Request, keys: readonly string[]): void {
  const header = request.headers["authorization"] ?? "";
  const match = /^Bearer\s+(\S+)$/i.exec(header);
  if (!match || !keys.some((key) => same(key, match[1]))) {
    throw new ApiError(401, "unauthorized", "A valid API key is required: Authorization: Bearer <key>");
  }
}
