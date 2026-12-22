import Foundation

/// The browser's tools for Pi, and for Oh My Pi's terminal, neither of which takes an MCP server for one run. Both take an
/// extension with `-e`, and an extension can register tools. This one starts the helper as an MCP client would and
/// registers what it lists, so the tools' names, words and short list are the helper's own, and a picture reaches the
/// model as a picture.
///
/// Before, both had the skill, which teaches the helper's commands. A small model hardly ever read it: Qwen3 4B solved
/// none of 20 tasks with it, and 11 with such tools in a first try.
enum BrowserExtension {
    static let file = "pi-browser.js"
    /// What the tools' names begin with, before the helper's `browser_`. An extension of the person's own may have a
    /// `browser_open` too, and the app has to know its own for certain: Use Browser Tools Without Asking lets them through
    /// without a card (see `ChatMCPTool.certain`). It costs a small model nothing that shows: Qwen3 4B solved 14 of 20 tasks
    /// with these names, and 15 with the bare ones.
    static let prefix = "shellstar_"

    static func source(_ setup: BrowserWiring.Setup) -> String? {
        guard let words = try? JSONSerialization.data(withJSONObject: [setup.helper] + BrowserWiring.arguments(setup), options: .withoutEscapingSlashes)
        else { return nil }
        return #"""
            // Shellstar's browser for one Pi or Oh My Pi run in its window, as tools: this chat's own page, beside the chat.
            // It starts Shellstar's helper, which speaks MCP and talks to Shellstar on this Mac alone, and registers what the
            // helper lists. Nothing is written to Pi's own settings.
            import { spawn } from "node:child_process";
            const server = \#(String(decoding: words, as: UTF8.self)), own = "\#(prefix)", first = "browser_open";
            // The helper's words name its tools as it does. Here they have the prefix.
            const named = (words) => String(words || "").replace(/\bbrowser_(?=[a-z])/g, own + "browser_");

            export default async function (pi) {
              if (!process.env.\#(BrowserWire.helperVariable)) return;
              let helper, greeted, last = 0;
              const waiting = new Map();
              function start() {
                const child = spawn(server[0], server.slice(1), { stdio: ["pipe", "pipe", "ignore"] });
                let rest = "";
                const over = () => {
                  if (helper !== child) return;
                  helper = undefined;
                  for (const each of waiting.values()) each.fail(new Error("Shellstar's browser helper has ended. Try again."));
                  waiting.clear();
                };
                child.on("error", over);
                child.on("close", over);
                child.stdin.on("error", () => {});
                child.stdout.setEncoding("utf8");
                child.stdout.on("data", (piece) => {
                  const lines = (rest + piece).split("\n");
                  rest = lines.pop();
                  for (const line of lines) {
                    let said;
                    try { said = JSON.parse(line); } catch { continue; }
                    const each = waiting.get(said.id);
                    if (!each) continue;
                    waiting.delete(said.id);
                    if (said.error) each.fail(new Error(said.error.message || "Shellstar's browser refused this.")); else each.done(said.result || {});
                  }
                });
                // It does not keep Pi from ending.
                child.unref(); child.stdout.unref?.(); child.stdin.unref?.();
                helper = child;
                greeted = ask("initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "pi", version: "1" } }, 5000)
                  .then((hello) => { tell({ method: "notifications/initialized" }); return hello; });
                greeted.catch(() => {});
              }
              function tell(message) { helper?.stdin.write(JSON.stringify({ jsonrpc: "2.0", ...message }) + "\n"); }
              function ask(method, params, limit, signal) {
                return new Promise((done, fail) => {
                  if (signal?.aborted) return fail(new Error("Stopped."));
                  const id = ++last;
                  const stop = (why) => { if (waiting.delete(id)) { ended(); tell({ method: "notifications/cancelled", params: { requestId: id } }); fail(new Error(why)); } };
                  const timer = setTimeout(() => stop("Shellstar's browser did not answer in time."), limit), aborted = () => stop("Stopped.");
                  const ended = () => { clearTimeout(timer); signal?.removeEventListener("abort", aborted); };
                  signal?.addEventListener("abort", aborted);
                  waiting.set(id, { done: (said) => { ended(); done(said); }, fail: (why) => { ended(); fail(why); } });
                  tell({ id, method, params });
                });
              }
              // A helper that has ended is started again with the next step.
              async function reach(method, params, limit, signal) {
                if (!helper) start();
                await greeted;
                return ask(method, params, limit, signal);
              }

              let hello, tools;
              try {
                start();
                hello = await greeted;
                tools = (await ask("tools/list", {}, 5000)).tools || [];
              } catch { return; }
              for (const tool of tools) {
                pi.registerTool({
                  name: own + tool.name, label: tool.title || tool.name.replace(/^browser_/, "Browser ").replace(/_/g, " "),
                  description: named(tool.description), parameters: tool.inputSchema || { type: "object", properties: {} },
                  // Oh My Pi otherwise lists a tool it does not know as a command for its shell.
                  loadMode: "essential",
                  ...(tool.name === first ? { promptSnippet: "Open a web page in this chat's browser, beside the person", promptGuidelines: [named(hello.instructions)] } : {}),
                  async execute(id, input, signal) {
                    const said = await reach("tools/call", { name: tool.name, arguments: input || {} }, \#(BrowserWiring.timeout * 1000), signal);
                    const content = (said.content || []).filter((part) => part.type === "text" || part.type === "image");
                    // Pi takes a failed step from what is thrown.
                    if (said.isError) throw new Error(content.map((part) => part.text || "").join("\n") || "The step failed.");
                    return { content, details: {} };
                  },
                });
              }
              pi.on("session_shutdown", () => { const child = helper; helper = undefined; child?.kill(); });
            }

            """#
    }
}
