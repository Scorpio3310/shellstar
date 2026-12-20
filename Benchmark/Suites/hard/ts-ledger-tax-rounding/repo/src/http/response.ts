import type { Response } from "./types.ts";

export function json(status: number, data: unknown, headers: Record<string, string> = {}): Response {
  return {
    status,
    headers: { "content-type": "application/json; charset=utf-8", ...lowerCase(headers) },
    body: JSON.stringify(data),
  };
}

export function text(status: number, body: string, contentType = "text/plain; charset=utf-8", headers: Record<string, string> = {}): Response {
  return { status, headers: { "content-type": contentType, ...lowerCase(headers) }, body };
}

export function noContent(): Response {
  return { status: 204, headers: {}, body: "" };
}

/** The same response with one more header. Names are stored in lower case, whatever case they are given in. */
export function withHeader(response: Response, name: string, value: string): Response {
  return { ...response, headers: { ...response.headers, [name.toLowerCase()]: value } };
}

function lowerCase(headers: Record<string, string>): Record<string, string> {
  return Object.fromEntries(Object.entries(headers).map(([name, value]) => [name.toLowerCase(), value]));
}
