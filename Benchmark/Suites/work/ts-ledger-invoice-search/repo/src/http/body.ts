import { ApiError } from "./errors.ts";
import type { Request } from "./types.ts";

/** The request's JSON body. An empty body is an empty object, so that `POST …/finalize` needs none. */
export function readJson(request: Request): unknown {
  if (request.body.trim() === "") return {};
  const type = request.headers["content-type"] ?? "application/json";
  if (!/^application\/json\b/i.test(type)) {
    throw new ApiError(415, "unsupported_media_type", "Send the body as application/json");
  }
  try {
    return JSON.parse(request.body);
  } catch {
    throw new ApiError(400, "invalid_json", "The body is not valid JSON");
  }
}
