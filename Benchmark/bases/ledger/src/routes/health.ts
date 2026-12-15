import { json } from "../http/response.ts";
import type { Router } from "../http/router.ts";

export const VERSION = "4.1.2";

export function healthRoutes(router: Router): void {
  router.get("/health", () => json(200, { status: "ok", version: VERSION }));
}
