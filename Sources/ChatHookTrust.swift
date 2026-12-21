import SwiftUI

/// Hooks that a harness runs only once the person trusts them. Codex keeps a hash of each hook the person trusted in
/// its own `config.toml` (`[hooks.state."<key>"] trusted_hash`), and a hook that is new, or changed since, does not run
/// until it is trusted again: its terminal asks "Hooks need review" as it starts. The app's own hooks for a chat are
/// such hooks the first time (see how-it-works.md, The harnesses' hooks).
///
/// In the Chat view the conversation asks the same over the composer (`ChatHookTrustCard`). Trust and Continue does
/// what Codex's Trust all and continue does: it has Codex write those hashes, with its own `config/batchWrite`, and the
/// thread runs the hooks from its next turn on. Not Now leaves them untrusted, so they do not run, as Codex's Continue
/// without trusting does. Nothing is trusted without the person's word. Codex 0.179.0, checked in the VM: the terminal's
/// answer and the app's write the same lines to `config.toml`.
struct ChatHookTrust: Equatable, Sendable {
    struct Hook: Equatable, Sendable, Identifiable {
        /// The harness's key for the hook: where it is set and which one it is there.
        var key: String
        /// The hash of the hook as it is now, which trusting keeps.
        var hash: String
        /// When it runs, in the harness's word: `postToolUse`.
        var event: String
        /// What it runs, for a command hook.
        var command: String?
        /// Where it is set, in the harness's word: `sessionFlags` for words given to this run (the app's own hooks),
        /// `user`, `project`, `plugin`.
        var source: String
        /// It was trusted before and has changed since.
        var changed = false
        var id: String { key }
    }
    var hooks: [Hook]

    /// The hooks the person set: Shellstar's own for the chat (`sessionFlags`) are trusted with them, and not listed.
    var listed: [Hook] { hooks.filter { $0.source != "sessionFlags" } }
    /// Codex's own words for them; Shellstar's own hooks alone are named as Shellstar's.
    var summary: String {
        switch listed.count {
        case 0: "Codex asks before it runs Shellstar’s hooks for this chat."
        case 1: "1 hook is new or changed."
        default: "\(listed.count) hooks are new or changed."
        }
    }
    static let why = "Hooks can run outside the sandbox after you trust them."

    /// The hooks of Codex's `hooks/list` result that wait for trust: the ones that are on, not an administrator's, and
    /// never trusted or changed since. Each once.
    static func codex(_ listed: CodexAppServer.JSON) -> [Hook] {
        var hooks: [Hook] = [], seen: Set<String> = []
        for entry in listed["data"]?.array ?? [] {
            for hook in entry["hooks"]?.array ?? [] {
                guard let key = hook["key"]?.string, let hash = hook["currentHash"]?.string, !key.isEmpty, !hash.isEmpty,
                      hook["enabled"] != .bool(false), hook["isManaged"] != .bool(true),
                      let status = hook["trustStatus"]?.string, status == "untrusted" || status == "modified",
                      seen.insert(key).inserted else { continue }
                hooks.append(Hook(key: key, hash: hash, event: hook["eventName"]?.string ?? "", command: hook["command"]?.string,
                                  source: hook["source"]?.string ?? "", changed: status == "modified"))
            }
        }
        return hooks
    }

    /// Codex's `config/batchWrite` for trusting `hooks`, as its terminal's review writes them: each hook's hash under
    /// its key in `hooks.state`, merged with what is there, and the loaded threads take it at once.
    static func codexTrust(_ hooks: [Hook]) -> CodexAppServer.JSON {
        var state: [String: CodexAppServer.JSON] = [:]
        for hook in hooks { state[hook.key] = .object(["trusted_hash": .string(hook.hash)]) }
        return .object(["edits": .array([.object(["keyPath": .string("hooks.state"), "mergeStrategy": .string("upsert"),
                                                   "value": .object(state)])]),
                        "reloadUserConfig": .bool(true)])
    }

    /// When a hook runs, as Codex's settings name it: PostToolUse.
    static func event(_ word: String) -> String { word.prefix(1).uppercased() + word.dropFirst() }
    /// Where a hook is set, in words for the person.
    static func place(_ source: String) -> String {
        switch source {
        case "sessionFlags": "Allowed until this chat ends"
        case "user": "Your config.toml"
        case "project": "The project's .codex folder"
        case "plugin": "A plugin"
        default: source.isEmpty ? "Codex" : source
        }
    }
}

/// Over the Chat view's composer while the run's hooks wait for trust (`ChatSessionController.hookTrust`): Codex's
/// "Hooks need review", with the hooks to look at, Trust and Continue, and Not Now.
struct ChatHookTrustCard: View {
    let conversation: ChatSessionController
    /// The hooks are listed under the words.
    @State private var listed: Bool
    @State private var trusting = false
    @State private var failure: String?

    init(conversation: ChatSessionController, listed: Bool = false) {
        self.conversation = conversation
        _listed = State(initialValue: listed)
    }

    var body: some View {
        if let trust = conversation.hookTrust {
            ChatBanner(symbol: "lock.shield", title: "Hooks need review", text: trust.summary + " " + ChatHookTrust.why, tone: .asking) {
                Button("Not Now") {
                    failure = nil
                    conversation.putOffHooks()
                }
                .help("The hooks stay untrusted and do not run. Codex asks again when it starts in its terminal.")
                Button("Trust and Continue") { allow() }
                    .buttonStyle(.borderedProminent)
                    .disabled(trusting || !conversation.running)
                    .help("Has Codex trust these hooks, as its own review does, and run them from the next turn on")
            } detail: {
                VStack(alignment: .leading, spacing: 6) {
                    if !trust.listed.isEmpty {
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) { listed.toggle() }
                        } label: {
                            Label(listed ? "Hide Hooks" : "Show Hooks", systemImage: listed ? "chevron.down" : "chevron.right")
                                .labelStyle(DisclosureLabel())
                        }
                        .buttonStyle(.link).font(.system(size: 12))
                        .help("What Codex would run, and where each hook is set")
                    }
                    if listed {
                        ForEach(trust.listed) { hook in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(ChatHookTrust.event(hook.event) + " · " + ChatHookTrust.place(hook.source)
                                     + (hook.changed ? " · Changed" : ""))
                                    .font(.caption.weight(.medium))
                                if let command = hook.command, !command.isEmpty {
                                    Text(command).font(.caption.monospaced()).foregroundStyle(ChatInk.secondary)
                                        .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                                }
                            }
                        }
                    }
                    if let failure {
                        Text(failure).font(.system(size: 12)).foregroundStyle(ChatInk.critical)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func allow() {
        trusting = true
        failure = nil
        Task {
            defer { trusting = false }
            do { try await conversation.trustHooks() } catch {
                failure = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }
}

/// A disclosure's chevron after its words, small.
private struct DisclosureLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.title
            configuration.icon.font(.caption2.weight(.semibold)).imageScale(.small)
        }
    }
}
