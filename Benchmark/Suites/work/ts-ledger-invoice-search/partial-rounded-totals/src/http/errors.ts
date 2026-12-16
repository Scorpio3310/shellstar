import { ConflictError, NotFoundError, ValidationError } from "../util/errors.ts";
import { CurrencyMismatchError } from "../money/money.ts";
import { json } from "./response.ts";
import type { Response } from "./types.ts";

/**
 * An error the API reports to its client. The body is always `{"error": {"code", "message", "param"?}}`;
 * clients branch on `code`, people read `message`.
 */
export class ApiError extends Error {
  readonly status: number;
  readonly code: string;
  readonly param: string | null;
  /** More about the error, after `param`: `position` for a search query that can't be read. */
  readonly details: Record<string, string | number>;

  constructor(status: number, code: string, message: string, param: string | null = null, details: Record<string, string | number> = {}) {
    super(message);
    this.name = "ApiError";
    this.status = status;
    this.code = code;
    this.param = param;
    this.details = details;
  }
}

export function invalidParameter(param: string, message: string): ApiError {
  return new ApiError(400, "invalid_parameter", message, param);
}

export function errorBody(
  code: string,
  message: string,
  param: string | null = null,
  details: Record<string, string | number> = {},
): { error: Record<string, string | number> } {
  const error: Record<string, string | number> = { code, message };
  if (param !== null) error.param = param;
  return { error: { ...error, ...details } };
}

/** What a thrown error becomes. Anything unexpected is a 500 whose message gives nothing away. */
export function toResponse(error: unknown, log: (message: string) => void = () => {}): Response {
  if (error instanceof ApiError) return json(error.status, errorBody(error.code, error.message, error.param, error.details));
  if (error instanceof ValidationError) return json(400, errorBody("invalid_parameter", error.message, error.field));
  if (error instanceof NotFoundError) return json(404, errorBody("not_found", error.message));
  if (error instanceof ConflictError) return json(409, errorBody(error.code, error.message));
  if (error instanceof CurrencyMismatchError) return json(400, errorBody("currency_mismatch", error.message));
  log(error instanceof Error ? (error.stack ?? error.message) : String(error));
  return json(500, errorBody("internal_error", "Something went wrong on our side"));
}
