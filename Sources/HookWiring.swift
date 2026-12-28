import Foundation
import Synchronization

/// How a chat's harness is given the hooks that tell the app what the chat does: in each harness's own words, for
/// that run only, with files in the app's own folder. No file of the harness's own is written or changed, and a
/// hook, plugin or extension of the person's own goes on working beside the app's.
///
/// Each hook runs `shellstar-hook` (see Hook/main.swift), which hands a short report to the app's hook socket. The
/// harness names the helper through `SHELLSTAR_HOOK_HELPER`, so that what a harness is given stays the same when the
/// app is moved: Codex asks the person to trust a hook once, and asks again when its command changes.
///
/// Claude Code reports its state through the terminal already, so it is given a status line, for the tokens, hooks
/// around the tools that may reach the network, for what the chat's connections were for, and hooks after every tool,
/// for Notice Stuck Chats (see `HookStep`).
/// Oh My Pi is given an extension, as Pi is. Qwen Code's hooks are in the system settings that its recipe writes for the run (see `Recipe.qwen`), so it gets the
/// socket and the helper here, and the recipe adds the hooks when it sees them.
/// Hermes, OpenClaw and Goose have no hooks that can be given for one run, and get nothing: Goose reports through the
/// terminal, and its plugins' hooks come only from its own folders. Mistral Vibe has none either,
/// and gets the socket and the helper alone, through which it asks the app for the engine's key (see `Recipe.asks`).
enum HookWiring {
    struct Setup: Sendable, Equatable {
        /// The `shellstar-hook` binary.
        var helper: String
        var socket: String
        /// A folder of the app's own for the files a harness reads its hooks from.
        var files: String
    }
    private static let current = Mutex<Setup?>(nil)
    /// What new chats are started with. Nil while the hook socket does not listen, and in the checks unless one sets it.
    static var active: Setup? { current.withLock { $0 } }
    static func activate(_ setup: Setup?) { current.withLock { $0 = setup } }
    private static let fingerprinting = Mutex(true)
    /// Whether new chats with hooks get a key for the fingerprints of their tool calls: Notice Stuck Chats.
    static var steps: Bool { fingerprinting.withLock { $0 } }
    static func setSteps(_ on: Bool) { fingerprinting.withLock { $0 = on } }

    /// The harnesses that are given hooks, by oMLX's names for them.
    static let harnesses: Set<String> = ["claude", "codex", "copilot", "omp", "opencode", "pi", "qwen"]
    /// Harnesses given no hooks, but the socket and the helper: they run the helper for the engine's key.
    static let asking: Set<String> = ["vibe"]
    /// Harnesses whose state comes from the hooks. Claude Code's comes from the terminal.
    static func reportsState(_ tool: String) -> Bool { harnesses.contains(tool) && tool != Harness.standard }
    /// Whether what a hook says a chat waits for tells more than what the program itself said through the terminal, which
    /// otherwise counts. Most give no words there; OpenCode 2 gives "Permission needs input" for every question.
    static func namesMore(_ tool: String, than said: String) -> Bool { said.isEmpty || tool == "opencode" }

    /// Claude Code's settings, and those of a chat that is kept or blocked (see `claude(key:kept:blocked:)`).
    static let claudeFile = claudeName(kept: false, blocked: false)
    static func claudeName(kept: Bool, blocked: Bool, _ end: String = "-settings.json") -> String { "claude" + (kept ? "-kept" : "") + (blocked ? "-blocked" : "") + end }
    static let copilotFolder = "copilot", opencodeFolder = "opencode", piFile = "pi-hooks.js"
    static let ompFile = "omp-hooks.js"
    /// How a hook names the helper: through the variable, quoted, for the shell that runs the hook.
    static let command = "\"$" + HookWire.helperVariable + "\""
    /// Codex's events, and the ones of Copilot CLI that the app reads.
    static let codexEvents = ["UserPromptSubmit", "PermissionRequest", "PostToolUse", "PostModelRequest", "Stop", "Interrupt"]
    static let copilotEvents = ["userPromptSubmitted", "permissionRequest", "notification", "postToolUse", "postToolUseFailure", "agentStop",
                                "errorOccurred"]
    /// Seconds a harness gives one hook. The helper is done in a few milliseconds, or gives up when the app does not
    /// answer. Codex holds its Interrupt hook to three and warns at every start about a longer one.
    static let timeout = 3

    /// The variables a chat of this harness starts with, beside `base`: the socket and the helper, and
    /// `SHELLSTAR_HOOK_WORDS` for what follows "--", or the harness's own variable where it reads plugins from one.
    /// A harness without hooks, or a setup that cannot be said safely, gets nothing.
    /// `kept`: the chat is kept to its folder, so its harness runs in a sandbox of the app's. `blocked`: it has Block Internet.
    /// `terminal`: the chat is shown in its terminal. In the Chat view OpenCode gets no plugin: its own events say there all
    /// that the plugin would, and the app passes the plugin's word over (`OpenChat.hooked`). But with any plugin OpenCode 1
    /// waits, before its first answer, until its plugin library is installed from npm. Where a network answers no names, as
    /// on a train or in a hotel, that took 169 seconds, and as long again for the conversation. There its terminal goes
    /// without the plugin too, once (see `OpenCodePackage.look`).
    static func environment(tool: String, setup: Setup, base: [String: String], kept: Bool = false, blocked: Bool = false, terminal: Bool = true) -> [String: String] {
        guard harnesses.contains(tool) || asking.contains(tool), plain(setup.helper), plain(setup.socket), plain(setup.files) else { return [:] }
        var words: [String] = [], result: [String: String] = [:]
        switch tool {
        case "claude":
            // One word with "=", so that a word of the folder's own after it is not read as the file.
            guard let file = BrowserWiring.save(claude(kept: kept, blocked: blocked), as: claudeName(kept: kept, blocked: blocked), in: setup.files) else { return [:] }
            words = ["--settings=" + file]
        case "codex":
            words = codex().flatMap { ["-c", $0] }
        case "copilot":
            guard let folder = copilot(in: setup.files) else { return [:] }
            words = ["--plugin-dir", folder]
        case "opencode" where !terminal:
            break
        case "opencode":
            // A folder: version 2 loads no file by its path.
            let folder = (setup.files as NSString).appendingPathComponent(opencodeFolder)
            guard BrowserWiring.save(json(["name": "shellstar-hooks", "version": "1.0.0", "type": "module", "main": "./index.js",
                                           "exports": [".": "./index.js", "./server": "./index.js"]]), as: "package.json", in: folder) != nil,
                  BrowserWiring.save(Data(opencodePlugin.utf8), as: "index.js", in: folder) != nil,
                  let content = opencode(plugin: folder, existing: base[BrowserWiring.opencodeVariable]) else { return [:] }
            result[BrowserWiring.opencodeVariable] = content
        case "pi":
            guard let file = BrowserWiring.save(Data(piExtension.utf8), as: piFile, in: setup.files) else { return [:] }
            words = ["-e", file]
        case "omp":
            guard let file = BrowserWiring.save(Data(ompExtension.utf8), as: ompFile, in: setup.files) else { return [:] }
            words = ["-e", file]
        case "qwen":
            // Its recipe puts the hooks in the run's system settings.
            break
        case _ where asking.contains(tool):
            break
        default:
            return [:]
        }
        result[HookWire.socketVariable] = setup.socket
        result[HookWire.helperVariable] = setup.helper
        if !words.isEmpty { result[HookWire.wordsVariable] = words.joined(separator: "\n") }
        return result
    }

    /// Claude Code's `--settings` file: the app's status line, which shows the person's own (see `TheirStatusline`).
    /// oMLX gives Claude Code settings of its own only when nothing else does, so its one setting comes along, and so
    /// does the one that has Claude Code read AGENTS.md beside CLAUDE.md (`ProjectInstructions.claudeBridge`).
    /// Settings of the folder's own with `--settings` come later and take the place of these. `key`: the command of
    /// `apiKeyHelper`, for a chat on an engine whose key Claude Code asks the app for (see `Recipe.asks`).
    /// `kept`: its own sandbox is off, whatever the person's settings say. The app's is around it, macOS runs none in
    /// another, and with its own on every command of a kept chat would fail.
    /// `blocked`: Claude Code would ask api.anthropic.com about each site before its WebFetch goes there, and with Block Internet it
    /// gave up at that, also for a site the person lets through (tried with 2.1.353). There the person has said which it may.
    static func claude(key: String? = nil, kept: Bool = false, blocked: Bool = false) -> Data? {
        var settings: [String: Any] = ["statusLine": ["type": "command", "command": command + " statusline"], "useAutoModeDuringPlan": false,
                                       "hooks": claudeHooks, "pluginConfigs": ProjectInstructions.claudeBridge]
        if let key { settings["apiKeyHelper"] = key }
        if kept { settings["sandbox"] = ["enabled": false] }
        if blocked { settings["skipWebFetchPreflight"] = true }
        return json(settings)
    }
    /// Claude Code's tools that may reach the network. Its hooks around them tell the app which host a web tool read
    /// and which command ran, which say what the chat's connections were for (see `NetworkHub.called`).
    static let claudeTools = "Bash|WebFetch|WebSearch"
    /// The hooks before those tools, and after every tool, whether it worked or failed: the ends of the network's tools
    /// for what the connections were for, and every end for Notice Stuck Chats. Claude Code adds them to the person's own.
    static var claudeHooks: [String: Any] {
        func hook(_ event: String, _ matcher: String) -> [Any] {
            [["matcher": matcher, "hooks": [["type": "command", "command": command + " claude " + event, "timeout": timeout]]]]
        }
        return ["PreToolUse": hook("PreToolUse", claudeTools), "PostToolUse": hook("PostToolUse", "*"),
                "PostToolUseFailure": hook("PostToolUseFailure", "*")]
    }
    /// Codex's `-c` overrides: one hook for each event. Codex keeps the hooks of the command line apart from those of
    /// its own files, so the person's own run as well.
    static func codex() -> [String] {
        codexEvents.map { event in
            "hooks.\(event)=[{hooks=[{type=\"command\",command=" + BrowserWiring.toml(command + " codex " + event)
                + ",timeout=\(timeout)}]}]"
        }
    }
    /// Copilot CLI's plugin folder for `--plugin-dir`: a manifest and its hooks. Nil when it cannot be written.
    static func copilot(in files: String) -> String? {
        let folder = (files as NSString).appendingPathComponent(copilotFolder)
        var hooks: [String: Any] = [:]
        for event in copilotEvents {
            hooks[event] = [["type": "command", "bash": command + " copilot " + event, "timeoutSec": timeout]]
        }
        let manifest: [String: Any] = ["name": "shellstar", "version": "1.0.0", "hooks": "hooks.json",
                                       "description": "Tells \(appName) what this chat is doing."]
        guard BrowserWiring.save(json(manifest), as: "plugin.json", in: folder) != nil,
              BrowserWiring.save(json(["version": 1, "hooks": hooks]), as: "hooks.json", in: folder) != nil else { return nil }
        return folder
    }
    /// OpenCode's inline configuration: the one the chat would have, the browser's included, with the plugin added to
    /// its plugins. Nil when that one is not a JSON object, or its plugins are not a list: it is left as it is.
    static func opencode(plugin folder: String, existing: String?) -> String? {
        var config: [OrderedJSON.Member] = []
        if let existing, !existing.allSatisfy(\.isWhitespace) {
            // With comments and trailing commas too, as OpenCode reads it.
            guard case .object(let members)? = OpenCodeRules.parse(existing) else { return nil }
            config = members
        }
        var plugins: [OrderedJSON] = []
        if let list = config[member: "plugin"] {
            guard case .array(let items) = list else { return nil }
            plugins = items
        }
        let entry = OrderedJSON.string(URL(fileURLWithPath: folder, isDirectory: false).absoluteString)
        if !plugins.contains(entry) { plugins.append(entry) }
        config[member: "plugin"] = .array(plugins)
        return OrderedJSON.object(config).text
    }

    /// The plugin OpenCode loads into its own process, version 1 and version 2 each its own part. It passes on the events of the conversation the person sees,
    /// as few as say something new, by starting the helper with the event on its input.
    static let opencodePlugin = #"""
    // Shellstar's plugin for OpenCode, given to the chats it starts. It tells Shellstar what this chat is doing:
    // working, waiting for an approval, done or stopped in an error, and the tokens of each reply. With Notice Stuck
    // Chats, Shellstar's helper is handed each tool call's end too, and passes on only fingerprints of it. Nothing
    // else of the conversation leaves OpenCode, and what does goes to Shellstar on this Mac alone.
    import { spawn } from "node:child_process"

    // One at a time, in order: a report that overtook the one before would leave the chat in the wrong state.
    const teller = (helper) => {
      let queue = Promise.resolve()
      return (event, payload) => {
        queue = queue.then(() => new Promise((done) => {
          try {
            const child = spawn(helper, ["opencode", event], { stdio: ["pipe", "ignore", "ignore"] })
            child.on("error", done)
            child.on("exit", done)
            child.stdin.on("error", () => {})
            child.stdin.end(JSON.stringify(payload))
          } catch { done() }
        }))
      }
    }
    const said = (error) => (error && ((error.data && error.data.message) || error.message || error.name)) || "error"

    // Version 1's plugin.
    export const ShellstarHooks = async () => {
      const helper = process.env.SHELLSTAR_HOOK_HELPER
      if (!helper) return {}
      // With Notice Stuck Chats, the end of each tool call too, which the helper turns into fingerprints.
      const steps = !!process.env.SHELLSTAR_HOOK_PRINT
      const agents = new Set(), status = new Map(), errors = new Map(), counted = new Set(), ended = new Set()
      const tell = teller(helper)
      // A reply the person stopped ends in an error too, of a name of its own. Nothing went wrong then, or any more.
      const wrong = (session, error) => {
        if (error && error.name === "MessageAbortedError") errors.delete(session)
        else errors.set(session, said(error))
      }
      return {
        event: async ({ event }) => {
          const p = event.properties || {}
          // The agents a conversation starts have conversations of their own. Theirs are not the chat's.
          if (event.type === "session.created" || event.type === "session.updated") {
            if (p.info && p.info.parentID) agents.add(p.info.id)
            return
          }
          const session = p.sessionID || (p.info && p.info.sessionID) || (p.part && p.part.sessionID)
          if (session && agents.has(session)) return
          switch (event.type) {
            case "session.status": {
              const type = p.status && p.status.type
              if (type === "busy" && status.get(session) !== "busy") tell("session.status", { status: { type } })
              status.set(session, type)
              break
            }
            case "session.error":
              wrong(session, p.error)
              break
            case "message.updated": {
              const info = p.info || {}
              if (info.role !== "assistant" || !info.time || !info.time.completed) break
              // OpenCode tries to make room after an error, and a reply that comes through clears it.
              if (info.error) wrong(session, info.error)
              else if (info.finish && info.finish !== "error") errors.delete(session)
              const tokens = info.tokens || {}
              // A reply is counted once, when it says what it took. OpenCode may say it again, or say nothing first.
              if (counted.has(info.id) || !((tokens.total || 0) + (tokens.input || 0) + (tokens.output || 0))) break
              if (counted.size > 4096) counted.clear()
              counted.add(info.id)
              tell("message.updated", { info: { role: "assistant", tokens } })
              break
            }
            case "permission.asked": {
              const metadata = p.metadata || {}
              tell("permission.asked", { permission: p.permission, patterns: p.patterns,
                                         metadata: { command: metadata.command, filepath: metadata.filepath } })
              break
            }
            case "permission.replied":
              tell("permission.replied", {})
              break
            case "message.part.updated": {
              // A tool's part is said again as it changes. Its end is passed on once: a command that exited with an
              // error is completed, with its exit code, and a tool that threw is an error.
              const part = p.part || {}, state = part.state || {}
              if (!steps || part.type !== "tool" || !part.callID || (state.status !== "completed" && state.status !== "error")) break
              if (ended.has(part.callID)) break
              if (ended.size > 4096) ended.clear()
              ended.add(part.callID)
              const metadata = state.metadata || {}
              const exit = typeof metadata.exit === "number" ? metadata.exit : null
              tell("tool", { tool: part.tool, input: state.input || {}, status: state.status, exit, interrupted: !!metadata.interrupted,
                             error: state.status === "error" ? state.error : exit ? state.output : null })
              break
            }
            case "session.idle":
              status.set(session, "idle")
              tell("session.idle", { error: errors.get(session) || null })
              errors.delete(session)
              break
          }
        },
      }
    }

    // Version 2's. It has events of its own, which are told in version 1's words.
    const setup = async (context) => {
      const helper = process.env.SHELLSTAR_HOOK_HELPER
      if (!helper) return
      const steps = !!process.env.SHELLSTAR_HOOK_PRINT, tell = teller(helper)
      const agents = new Set(), counted = new Set(), calls = new Map()
      const hear = (type, p) => {
        // The agents a conversation starts have conversations of their own. Theirs are not the chat's.
        if (type === "session.created" && p.parentID) agents.add(p.sessionID)
        if (agents.has(p.sessionID)) return
        switch (type) {
          case "session.execution.started":
            tell("session.status", { status: { type: "busy" } })
            break
          // One the person stopped went wrong no more than one that is done.
          case "session.execution.succeeded":
          case "session.execution.interrupted":
          case "session.execution.failed":
            calls.clear()
            tell("session.idle", { error: type === "session.execution.failed" ? said(p.error) : null })
            break
          case "session.step.ended": {
            const tokens = p.tokens || {}
            if (counted.has(p.assistantMessageID) || !((tokens.input || 0) + (tokens.output || 0))) break
            if (counted.size > 4096) counted.clear()
            counted.add(p.assistantMessageID)
            tell("message.updated", { info: { role: "assistant", tokens } })
            break
          }
          // A call says its tool as it begins, and what the tool is given a little later.
          case "session.tool.input.started":
            calls.set(p.id, { tool: p.name, input: {} })
            break
          case "session.tool.called":
            if (calls.has(p.id)) calls.get(p.id).input = p.input || {}
            break
          case "permission.asked": {
            const call = calls.get(p.source && p.source.id), input = (call && call.input) || {}
            tell("permission.asked", { permission: p.action, patterns: p.resources, metadata: { command: input.command, filepath: input.path } })
            break
          }
          case "permission.replied":
            tell("permission.replied", {})
            break
          case "session.tool.success":
          case "session.tool.failed": {
            const call = calls.get(p.id)
            calls.delete(p.id)
            if (!steps || !call) break
            const exit = p.metadata && typeof p.metadata.exit === "number" ? p.metadata.exit : null, failed = type === "session.tool.failed"
            const text = (p.content || []).map((piece) => piece.text || "").join("")
            tell("tool", { tool: call.tool, input: call.input, status: failed ? "error" : "completed", exit,
                           interrupted: !!(p.error && p.error.type === "aborted"), error: failed ? said(p.error) : exit ? text : null })
            break
          }
        }
      }
      const listen = async () => { for await (const event of context.event.subscribe()) hear(event.type, event.data || {}) }
      listen().catch(() => {})
    }

    // Version 1 calls `server`, version 2 `setup`.
    export default { id: "shellstar.hooks", server: ShellstarHooks, setup }

    """#

    /// The extension Pi loads. It passes on when Pi works, when it settles and how, when an extension of the person's
    /// asks something, and the tokens of each reply.
    static let piExtension = #"""
    // Shellstar's extension for Pi, given to the chats it starts. It tells Shellstar what this chat is doing:
    // working, asking you something, done or stopped in an error, and the tokens of each reply. With Notice Stuck
    // Chats, Shellstar's helper is handed each tool call's end too, and passes on only fingerprints of it. Nothing
    // else of the conversation leaves Pi, and what does goes to Shellstar on this Mac alone.
    const { spawn } = require("node:child_process")

    module.exports = function (pi) {
      const helper = process.env.SHELLSTAR_HOOK_HELPER
      if (!helper) return
      let running = false, error = null
      // One at a time, in order: a report that overtook the one before would leave the chat in the wrong state.
      let queue = Promise.resolve()
      const tell = (event, payload) => {
        queue = queue.then(() => new Promise((done) => {
          try {
            const child = spawn(helper, ["pi", event], { stdio: ["pipe", "ignore", "ignore"] })
            child.on("error", done)
            child.on("exit", done)
            child.stdin.on("error", () => {})
            child.stdin.end(JSON.stringify(payload))
          } catch { done() }
        }))
      }
      pi.on("agent_start", async () => {
        running = true
        error = null
        tell("agent_start", {})
      })
      pi.on("message_end", async (event) => {
        const message = event && event.message
        if (!message || message.role !== "assistant") return
        error = message.stopReason === "error" ? message.errorMessage || "error" : null
        if (message.usage) tell("message_end", { usage: message.usage })
      })
      pi.on("agent_settled", async (event) => {
        running = false
        tell("agent_settled", { aborted: !!(event && event.aborted), error })
        error = null
      })
      pi.on("ui_prompt_start", async (event) => tell("ui_prompt_start", { kind: event && event.kind, title: event && event.title }))
      pi.on("ui_prompt_end", async () => tell("ui_prompt_end", { running }))
      // With Notice Stuck Chats, the end of each tool call the model made, which the helper turns into fingerprints.
      if (process.env.SHELLSTAR_HOOK_PRINT) pi.on("tool_result", async (event) => {
        if (!event || event.parentToolCallId) return
        const said = event.isError && Array.isArray(event.content)
          ? event.content.filter((item) => item && item.type === "text").map((item) => item.text).join("\n") : null
        tell("tool_result", { toolName: event.toolName, input: event.input || {}, isError: !!event.isError, error: said })
      })
    }

    """#

    /// The extension Oh My Pi loads. It passes on when Oh My Pi works, when a turn ends and how, what a tool waits for
    /// an approval for, and the tokens of each reply. An approval's input is the tool call's own, which the extension
    /// keeps from the call until the approval is asked for.
    static let ompExtension = #"""
    // Shellstar's extension for Oh My Pi, given to the chats it starts. It tells Shellstar what this chat is doing:
    // working, waiting for an approval, done or stopped in an error, and the tokens of each reply. With Notice Stuck
    // Chats, Shellstar's helper is handed each tool call's end too, and passes on only fingerprints of it. Nothing
    // else of the conversation leaves Oh My Pi, and what does goes to Shellstar on this Mac alone.
    import { spawn } from "node:child_process"

    // The conversation that something happened in: each agent has one of its own.
    const session = (context) => { try { return context.sessionManager.getSessionId() } catch { return undefined } }

    export default function (pi) {
      const helper = process.env.SHELLSTAR_HOOK_HELPER
      if (!helper) return
      let error = null
      const inputs = new Map()
      // One at a time, in order: a report that overtook the one before would leave the chat in the wrong state.
      let queue = Promise.resolve()
      const tell = (event, payload) => {
        queue = queue.then(() => new Promise((done) => {
          try {
            const child = spawn(helper, ["omp", event], { stdio: ["pipe", "ignore", "ignore"] })
            child.on("error", done)
            child.on("exit", done)
            child.stdin.on("error", () => {})
            child.stdin.end(JSON.stringify(payload))
          } catch { done() }
        }))
      }
      pi.on("agent_start", async () => {
        error = null
        tell("agent_start", {})
      })
      pi.on("message_end", async (event) => {
        const message = event && event.message
        if (!message || message.role !== "assistant") return
        error = message.stopReason === "error" ? message.errorMessage || "error" : null
        if (message.usage) tell("message_end", { usage: message.usage })
      })
      pi.on("agent_end", async (event) => {
        // Not the end of the turn while Oh My Pi goes on by itself.
        if (event && event.willContinue) return
        tell("agent_end", { error })
        error = null
        inputs.clear()
      })
      pi.on("tool_call", async (event) => {
        if (!event || !event.toolCallId) return
        const input = event.input || {}
        inputs.set(event.toolCallId, { command: input.command, path: input.path, file_path: input.file_path, url: input.url })
        if (inputs.size > 256) inputs.delete(inputs.keys().next().value)
      })
      pi.on("tool_approval_requested", async (event) => {
        tell("tool_approval_requested", { toolName: event && event.toolName, input: (event && inputs.get(event.toolCallId)) || {} })
      })
      pi.on("tool_approval_resolved", async () => tell("tool_approval_resolved", {}))
      // With Notice Stuck Chats, the end of each tool call the model made, which the helper turns into fingerprints.
      if (process.env.SHELLSTAR_HOOK_PRINT) pi.on("tool_result", async (event, context) => {
        if (!event || event.parentToolCallId) return
        const said = event.isError && Array.isArray(event.content)
          ? event.content.filter((item) => item && item.type === "text").map((item) => item.text).join("\n") : null
        tell("tool_result", { toolName: event.toolName, input: event.input || {}, isError: !!event.isError, error: said, agent_id: session(context) })
      })
    }

    """#

    /// The same text for the same configuration, so that a file is only written when it changes.
    private static func json(_ object: Any) -> Data? {
        try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }
    /// An absolute path that a JSON or TOML string and one line of the words can hold.
    private static func plain(_ path: String) -> Bool { path.hasPrefix("/") && printable(path) }
}
