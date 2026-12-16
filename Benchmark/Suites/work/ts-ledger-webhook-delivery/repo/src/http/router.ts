import type { Handler } from "./types.ts";

interface Route {
  method: string;
  parts: string[];
  handler: Handler;
}

export type Match =
  | { kind: "found"; handler: Handler; params: Record<string, string> }
  | { kind: "wrong-method"; allowed: string[] }
  | { kind: "none" };

/**
 * Routes by method and path. A pattern part that starts with ":" matches one path segment and names it:
 * `/v1/invoices/:id/finalize`. Literal parts win over parameters, whatever order routes were added in.
 */
export class Router {
  readonly #routes: Route[] = [];

  add(method: string, pattern: string, handler: Handler): this {
    this.#routes.push({ method: method.toUpperCase(), parts: split(pattern), handler });
    return this;
  }

  get(pattern: string, handler: Handler): this {
    return this.add("GET", pattern, handler);
  }

  post(pattern: string, handler: Handler): this {
    return this.add("POST", pattern, handler);
  }

  patch(pattern: string, handler: Handler): this {
    return this.add("PATCH", pattern, handler);
  }

  delete(pattern: string, handler: Handler): this {
    return this.add("DELETE", pattern, handler);
  }

  match(method: string, path: string): Match {
    const parts = split(path);
    const candidates: { route: Route; params: Record<string, string>; literals: number }[] = [];
    for (const route of this.#routes) {
      const params = matchParts(route.parts, parts);
      if (params) candidates.push({ route, params, literals: route.parts.filter((part) => !part.startsWith(":")).length });
    }
    if (candidates.length === 0) return { kind: "none" };
    const allowed = candidates.filter((candidate) => candidate.route.method === method.toUpperCase());
    if (allowed.length === 0) {
      return { kind: "wrong-method", allowed: [...new Set(candidates.map((candidate) => candidate.route.method))].sort() };
    }
    allowed.sort((a, b) => b.literals - a.literals);
    return { kind: "found", handler: allowed[0].route.handler, params: allowed[0].params };
  }
}

function split(path: string): string[] {
  return path.split("/").filter((part) => part !== "");
}

function matchParts(pattern: readonly string[], path: readonly string[]): Record<string, string> | null {
  if (pattern.length !== path.length) return null;
  const params: Record<string, string> = {};
  for (let i = 0; i < pattern.length; i += 1) {
    if (pattern[i].startsWith(":")) {
      let value: string;
      try {
        value = decodeURIComponent(path[i]);
      } catch {
        return null;
      }
      params[pattern[i].slice(1)] = value;
    } else if (pattern[i] !== path[i]) {
      return null;
    }
  }
  return params;
}
