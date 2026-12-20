import { createHash } from "node:crypto";
import { toIsoInstant } from "../util/dates.ts";
import type { Store } from "../store/store.ts";
import { ApiError } from "./errors.ts";
import { withHeader } from "./response.ts";
import type { Request, Response } from "./types.ts";

/** A response kept so that a POST retried with the same Idempotency-Key gets it again instead of acting twice. */
export interface IdempotentResponse {
  /** A hash of the API key and the Idempotency-Key, so that two clients cannot see each other's responses. */
  id: string;
  method: string;
  path: string;
  /** A hash of the request body: a retry must send the same body. */
  body_hash: string;
  status: number;
  headers: Record<string, string>;
  body: string;
  created_at: string;
}

export const KEEP_HOURS = 24;

const KEY = /^[\x21-\x7e]{1,255}$/;

function sha256(text: string): string {
  return createHash("sha256").update(text).digest("hex");
}

/** The request's Idempotency-Key, if it sent one. Only POST requests use it; elsewhere it is ignored. */
export function idempotencyKey(request: Request): string | null {
  if (request.method !== "POST") return null;
  const key = request.headers["idempotency-key"];
  if (key === undefined) return null;
  if (!KEY.test(key)) {
    throw new ApiError(400, "invalid_idempotency_key", "Idempotency-Key must be 1 to 255 printable characters without spaces");
  }
  return key;
}

function recordId(request: Request, key: string): string {
  return sha256(`${request.headers["authorization"] ?? ""}\n${key}`);
}

function expired(record: IdempotentResponse, now: Date): boolean {
  return now.getTime() - Date.parse(record.created_at) > KEEP_HOURS * 3_600_000;
}

/** Drops kept responses older than KEEP_HOURS. Run before every lookup, so the store does not grow without end. */
export function forgetExpired(store: Store, now: Date): void {
  for (const record of store.idempotency.all()) {
    if (expired(record, now)) store.idempotency.delete(record.id);
  }
}

/**
 * The kept response for this key, marked as replayed; or null if there is none. A key sent again with a
 * different method, path or body is a client error, not a retry.
 */
export function replay(store: Store, request: Request, key: string, now: Date): Response | null {
  forgetExpired(store, now);
  const record = store.idempotency.get(recordId(request, key));
  if (!record) return null;
  if (record.method !== request.method || record.path !== request.path || record.body_hash !== sha256(request.body)) {
    throw new ApiError(409, "idempotency_key_reused", "This Idempotency-Key was used for a different request");
  }
  return withHeader({ status: record.status, headers: { ...record.headers }, body: record.body }, "idempotent-replayed", "true");
}

/**
 * Keeps a successful response for later retries. Failed requests are not kept: a request that was refused
 * may be sent again, corrected or not, with the same key.
 */
export function remember(store: Store, request: Request, key: string, response: Response, now: Date): void {
  if (response.status >= 400) return;
  store.idempotency.insert({
    id: recordId(request, key),
    method: request.method,
    path: request.path,
    body_hash: sha256(request.body),
    status: response.status,
    headers: response.headers,
    body: response.body,
    created_at: toIsoInstant(now),
  });
}
