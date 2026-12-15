import { createServer } from "node:http";
import type { IncomingMessage, Server } from "node:http";
import type { App } from "../app.ts";

const MAX_BODY = 1024 * 1024;

async function readBody(message: IncomingMessage): Promise<string> {
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of message) {
    size += (chunk as Buffer).length;
    if (size > MAX_BODY) throw new Error("body too large");
    chunks.push(chunk as Buffer);
  }
  return Buffer.concat(chunks).toString("utf8");
}

/** Puts the app on a TCP port. Only `serve` uses this; the tests call `app.handle` directly. */
export function listen(app: App, port: number, log: (line: string) => void): Server {
  const server = createServer(async (incoming, outgoing) => {
    let body: string;
    try {
      body = await readBody(incoming);
    } catch {
      outgoing.writeHead(413, { "content-type": "application/json" });
      outgoing.end(JSON.stringify({ error: { code: "body_too_large", message: "The body may be at most 1 MB" } }));
      return;
    }
    const response = await app.handle({
      method: incoming.method ?? "GET",
      url: incoming.url ?? "/",
      headers: incoming.headers,
      body,
    });
    outgoing.writeHead(response.status, response.headers);
    outgoing.end(response.body);
    log(`${incoming.method} ${incoming.url} ${response.status}`);
  });
  server.listen(port);
  return server;
}
