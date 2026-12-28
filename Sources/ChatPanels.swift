import SwiftUI
import AppKit

// The app's own panels for the `/` menu's commands that a harness has only in its terminal, or has nowhere: each a
// popover card over the composer, in the menu's look, with what the harness says of itself where its program runs
// and what its files say where it does not.

// MARK: What the panels show

/// The rules that let a harness act without asking, or make it ask, or forbid, each with where it is kept.
struct ChatRules: Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case allow = "Allow", ask = "Ask", deny = "Deny"
        var symbol: String {
            switch self {
            case .allow: "checkmark.circle"
            case .ask: "questionmark.circle"
            case .deny: "xmark.circle"
            }
        }
        var tint: Color {
            switch self {
            case .allow: .green
            case .ask: ChatInk.warning
            case .deny: ChatInk.critical
            }
        }
    }
    struct Rule: Identifiable, Equatable, Sendable {
        var kind: Kind
        var rule: String
        /// Where it is kept, in words: "This project · local", "You · all projects".
        var place: String
        var file: String?
        var id: String { kind.rawValue + "\u{0}" + rule + "\u{0}" + place }
    }
    /// A setting of the harness's that is no rule, said as a line: Codex's approval policy and sandbox.
    struct Fact: Identifiable, Equatable, Sendable {
        var name: String
        var value: String
        var id: String { name }
    }
    var rules: [Rule] = []
    var facts: [Fact] = []
    /// Where it was read, for the panel's foot.
    var from = ""
    /// The file Open File… opens: the one the rules most likely belong in.
    var file: String?

    func rules(_ kind: Kind) -> [Rule] { rules.filter { $0.kind == kind } }

    /// Claude Code's settings files, as `get_settings` names them, in the order it lets them win.
    static func claudePlaces(folder: String) -> [(source: String, place: String, file: String)] {
        let project = URL(fileURLWithPath: folder).appendingPathComponent(".claude")
        return [("policySettings", "Managed", ClaudeSettings.managed.path),
                ("localSettings", "This project · local", project.appendingPathComponent("settings.local.json").path),
                ("projectSettings", "This project", project.appendingPathComponent("settings.json").path),
                ("userSettings", "You · all projects", ClaudeSettings.user.path)]
    }

    /// The rules in `get_settings`'s answer: each source's, with its place. A source the app does not know is said by
    /// its own name.
    static func claude(_ answer: ClaudeStreamJSON?, folder: String) -> ChatRules {
        let places = claudePlaces(folder: folder)
        var found = ChatRules(from: "From Claude Code’s settings", file: places[1].file)
        for source in answer?["sources"]?.array ?? [] {
            let name = source["source"]?.string ?? ""
            let known = places.first { $0.source == name }
            found.add(source["settings"]?["permissions"], place: known?.place ?? name, file: known?.file)
        }
        if found.rules.isEmpty { found.add(answer?["effective"]?["permissions"], place: "In effect", file: nil) }
        return found
    }

    /// The rules in Claude Code's settings files themselves, for a chat whose program does not run.
    static func claudeFiles(folder: String) -> ChatRules {
        let places = claudePlaces(folder: folder)
        var found = ChatRules(from: "From the settings files", file: places[1].file)
        for place in places {
            guard let data = FileManager.default.contents(atPath: place.file), data.count < 1 << 20,
                  let settings = ClaudeStreamJSON.parse(String(decoding: data, as: UTF8.self)) else { continue }
            found.add(settings["permissions"], place: place.place, file: place.file)
        }
        return found
    }

    private mutating func add(_ permissions: ClaudeStreamJSON?, place: String, file: String?) {
        for kind in Kind.allCases {
            for rule in permissions?[kind.rawValue.lowercased()]?.array?.compactMap(\.string) ?? []
            where !rules.contains(where: { $0.kind == kind && $0.rule == rule }) {
                rules.append(Rule(kind: kind, rule: rule, place: place, file: file))
            }
        }
    }

    /// What Codex's `config/read` says of when it asks and what its sandbox lets through.
    static func codex(_ answer: CodexAppServer.JSON?) -> ChatRules {
        let config = answer?["config"] ?? answer
        func value(_ keys: String...) -> CodexAppServer.JSON? {
            for key in keys { if let found = config?[key], found != .null { return found } }
            return nil
        }
        var facts: [Fact] = []
        if let policy = value("approval_policy", "approvalPolicy")?.string { facts.append(Fact(name: "Asks", value: Self.codexWords[policy] ?? policy)) }
        if let sandbox = value("sandbox_mode", "sandboxMode")?.string { facts.append(Fact(name: "Sandbox", value: Self.codexWords[sandbox] ?? sandbox)) }
        let write = value("sandbox_workspace_write", "sandboxWorkspaceWrite")
        let roots = (write?["writable_roots"] ?? write?["writableRoots"])?.array?.compactMap(\.string) ?? []
        if !roots.isEmpty { facts.append(Fact(name: "Also writes in", value: roots.map(shortened).joined(separator: ", "))) }
        if let network = (write?["network_access"] ?? write?["networkAccess"])?.bool {
            facts.append(Fact(name: "Network in the sandbox", value: network ? "On" : "Off"))
        }
        return ChatRules(facts: facts, from: "From Codex’s configuration", file: nil)
    }

    static let codexWords = ["untrusted": "Before commands not known to be safe", "on-request": "When the model asks",
                             "on-failure": "When a command fails", "never": "Never", "read-only": "Read only",
                             "workspace-write": "Writes in the project", "danger-full-access": "Full access"]
}

/// An MCP server of the harness's, as it is doing.
struct ChatServer: Identifiable, Equatable, Sendable {
    var name: String
    /// `connected`, `failed`, `needs-auth`, `pending`, `disabled`, or another word of the harness's.
    var status: String
    /// What went wrong, or how it is reached.
    var detail = ""
    var tools: Int?
    var id: String { name }

    var tint: Color {
        switch status {
        case "connected": .green
        case "failed": ChatInk.critical
        case "needs-auth": ChatInk.warning
        default: ChatInk.secondary
        }
    }
    var state: String {
        switch status {
        case "connected": tools.map { "\($0) tool\($0 == 1 ? "" : "s")" } ?? "Connected"
        case "failed": "Failed"
        case "needs-auth": "Needs sign-in"
        case "pending": "Connecting"
        case "disabled": "Off"
        default: status.capitalized
        }
    }

    /// Claude Code's `mcp_status` answer.
    static func claude(_ answer: ClaudeStreamJSON?) -> [ChatServer] {
        (answer?["mcpServers"]?.array ?? []).compactMap { server in
            guard let name = server["name"]?.string else { return nil }
            let config = server["config"]
            let how = [server["scope"]?.string, config?["command"]?.string.map { URL(fileURLWithPath: $0).lastPathComponent } ?? config?["url"]?.string]
                .compactMap { $0 }.joined(separator: " · ")
            return ChatServer(name: name, status: server["status"]?.string ?? "pending", detail: server["error"]?.string ?? how,
                              tools: server["tools"]?.array?.count)
        }
    }

    /// Codex's `mcpServerStatus/list` answer: each server with its tools, and whether it is signed in.
    static func codex(_ answer: CodexAppServer.JSON?) -> [ChatServer] {
        (answer?["data"]?.array ?? []).compactMap { server in
            guard let name = server["name"]?.string else { return nil }
            let tools: Int? = if case .object(let all)? = server["tools"] { all.count } else { server["tools"]?.array?.count }
            let auth = server["authStatus"]?.string ?? ""
            let status = auth == "notLoggedIn" ? "needs-auth" : "connected"
            return ChatServer(name: name, status: status, detail: auth == "oAuth" ? "Signed in" : "", tools: tools)
        }
    }
}

// MARK: What the panels ask

extension ChatSessionController {
    /// The menu has opened: an engine that lists some of its commands only when asked, as Codex its skills, is asked.
    func refreshCommands() {
        guard let codex = runningEngine as? CodexAppServerEngine else { return }
        Task { await codex.listSkills() }
    }

    /// The harnesses that keep a name with the conversation themselves. For the others it is Shellstar's (`PickerState.rename`).
    static let keepsNames: Set<String> = ["claude", "codex", "pi"]
    /// A new name for the conversation, which the harness keeps and the chat's row shows.
    func rename(_ name: String) async throws {
        let words = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return }
        // Claude Code, Codex and Pi keep the name with the conversation; for the others it is the chat's row's alone.
        if Self.keepsNames.contains(harness) {
            let engine = try await ready()
            if let claude = engine as? ClaudeStreamEngine {
                _ = try await claude.control("rename_session", ["title": .string(words)])
            } else if let codex = engine as? CodexAppServerEngine {
                try await codex.rename(words)
                return
            } else if let pi = engine as? PiRpcEngine {
                try await pi.rename(words)
                return
            }
        }
        named(words)
    }

    /// A review by Codex's own reviewer of the changes `target` names (see `CodexAppServerEngine.review`).
    func review(_ target: CodexAppServer.JSON) async throws {
        // A mode chosen since the last turn: Codex takes it with a message or as it starts, never with a review.
        if let codex = try await ready() as? CodexAppServerEngine, await codex.waitsForTurn, !busy {
            let chosen = await codex.chosenModel
            await restart()
            if let chosen { try await ready().setModel(chosen) }
        }
        guard let codex = try await ready() as? CodexAppServerEngine else { throw ChatEngineError.unsupported("review changes") }
        try await codex.review(target)
    }

    /// The rules that decide what the harness may do without asking.
    func rules() async -> ChatRules {
        switch runningEngine {
        case let claude as ClaudeStreamEngine:
            if let answer = try? await claude.control("get_settings") { return ChatRules.claude(answer, folder: folder) }
        case let codex as CodexAppServerEngine:
            if let answer = try? await codex.call("config/read", .object(["includeLayers": .bool(false), "cwd": .string(folder)])) {
                return ChatRules.codex(answer)
            }
            return ChatRules(from: "Codex did not say its configuration")
        default: break
        }
        let folder = folder
        return harness == "claude" ? await Task.detached { ChatRules.claudeFiles(folder: folder) }.value : ChatRules()
    }

    /// The harness's MCP servers, nil while its program does not run.
    func servers() async throws -> [ChatServer]? {
        switch runningEngine {
        case let claude as ClaudeStreamEngine: ChatServer.claude(try await claude.control("mcp_status"))
        case let codex as CodexAppServerEngine: ChatServer.codex(try await codex.call("mcpServerStatus/list", .object([:])))
        default: nil
        }
    }

    /// Connects Claude Code to a server again.
    func reconnect(_ server: String) async throws {
        guard let claude = runningEngine as? ClaudeStreamEngine else { throw ChatEngineError.notRunning }
        _ = try await claude.control("mcp_reconnect", ["serverName": .string(server)])
    }

    /// Turns one of Claude Code's servers on or off, for the session.
    func toggle(_ server: String, on: Bool) async throws {
        guard let claude = runningEngine as? ClaudeStreamEngine else { throw ChatEngineError.notRunning }
        _ = try await claude.control("mcp_toggle", ["serverName": .string(server), "enabled": .bool(on)])
    }
}

// MARK: The look

/// The panel a command opened, over the composer.
struct ChatPanelView: View {
    let panel: ChatPanel
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    /// Puts a command in the composer, for the person to send: what a skill row does.
    let insert: (String) -> Void
    let close: () -> Void

    /// At most: beside the browser, as wide as the composer it hangs over.
    static let width: CGFloat = 440

    var body: some View {
        Group {
            switch panel {
            case .permissions: ChatPermissionsPanel(state: state, conversation: conversation, close: close)
            case .mcp: ChatServersPanel(state: state, chat: chat, conversation: conversation, close: close)
            case .skills: ChatSkillsPanel(conversation: conversation, insert: insert, close: close)
            case .status: ChatStatusPanel(state: state, chat: chat, conversation: conversation, close: close)
            case .usage:
                ContextPopover(panel: state.contextPanel(chat),
                               actions: ContextActions(compact: { close(); state.compactContext(chat) }, mcp: { state.openMCPSettings(chat) },
                                                       memory: { state.openMemoryFile(chat) }), yields: true, close: close)
                    .chatPopoverCard()
            case .model: ChatModelPanel(state: state, chat: chat, conversation: conversation, close: close)
            case .effort: ChatEffortPanel(state: state, chat: chat, conversation: conversation, close: close)
            case .resume: ChatResumePanel(state: state, chat: chat, conversation: conversation, close: close)
            case .rename: ChatRenamePanel(state: state, chat: chat, conversation: conversation, close: close)
            case .review: ChatReviewPanel(state: state, conversation: conversation, close: close)
            }
        }
        // Also while the keyboard is in the sidebar or nowhere.
        .background(PopoverEscape(close: close))
        .onExitCommand(perform: close)
    }
}

/// The frame every panel has: a header with its symbol and title and, on the right, something quiet about what it
/// shows; the list; and a foot with a note on the left and the buttons on the right.
struct ChatPanelCard<Accessory: View, Content: View, Foot: View>: View {
    let symbol: String
    let title: String
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content
    @ViewBuilder var foot: Foot

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(ChatInk.secondary)
                    .frame(width: 20, height: 20)
                Text(title).font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 8)
                accessory
                    .font(.system(size: 11)).foregroundStyle(ChatInk.secondary).lineLimit(1)
            }
            .padding(.horizontal, 14).frame(height: 44)
            Divider().opacity(0.6)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) { content }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 300)
            .fixedSize(horizontal: false, vertical: true)
            Divider().opacity(0.6)
            HStack(spacing: 8) { foot }
                .font(.callout)
                .padding(.horizontal, 14).frame(height: 42)
        }
        .frame(maxWidth: ChatPanelView.width)
        .chatPopoverCard()
    }
}

/// An error in words for the notice line.
func chatWords(_ error: any Error) -> String { (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }

/// A quiet line for a panel with nothing to show yet, or nothing at all.
struct ChatPanelNote: View {
    let text: String
    var body: some View {
        Text(text).font(.callout).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 6)
    }
}

/// /permissions: the chat's mode, and the rules of the harness's files, Allow, Ask and Deny, each with where it is kept.
struct ChatPermissionsPanel: View {
    let state: PickerState
    let conversation: ChatSessionController
    let close: () -> Void
    @State private var rules: ChatRules?

    /// `rules`: what to show at once, before the harness is asked.
    init(state: PickerState, conversation: ChatSessionController, rules: ChatRules? = nil, close: @escaping () -> Void) {
        self.state = state
        self.conversation = conversation
        self.close = close
        _rules = State(initialValue: rules)
    }

    var body: some View {
        ChatPanelCard(symbol: "hand.raised", title: "Permissions") {
            if conversation.capabilities.modes {
                ChatModeMenu(state: state, conversation: conversation, current: conversation.permissionMode)
                    .padding(.horizontal, 4)
                    .background(ChatColumn.well, in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
            }
        } content: {
            if let rules {
                ForEach(rules.facts) { fact in
                    HStack(alignment: .firstTextBaseline) {
                        Text(fact.name).foregroundStyle(ChatInk.secondary)
                        Spacer(minLength: 12)
                        Text(fact.value).multilineTextAlignment(.trailing)
                    }
                    .font(.callout).padding(.vertical, 4)
                }
                ForEach(ChatRules.Kind.allCases, id: \.self) { kind in
                    let found = rules.rules(kind)
                    if !found.isEmpty {
                        HStack(spacing: 5) {
                            Image(systemName: kind.symbol).foregroundStyle(kind.tint)
                            Text(kind.rawValue).fontWeight(.semibold)
                            Text("\(found.count)").foregroundStyle(ChatInk.secondary)
                        }
                        .font(.callout).padding(.top, 8).padding(.bottom, 2)
                        ForEach(found) { rule in
                            HStack(alignment: .firstTextBaseline) {
                                Text(rule.rule).font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 12)
                                Text(rule.place).font(.callout).foregroundStyle(ChatInk.secondary).lineLimit(1)
                            }
                            .padding(.vertical, 3)
                            .help(rule.file.map(shortened) ?? rule.place)
                        }
                    }
                }
                if rules.rules.isEmpty && rules.facts.isEmpty {
                    ChatPanelNote(text: "No rules: \(state.harness(conversation.harness).name) asks as its mode says.")
                }
            } else {
                ProgressView().controlSize(.small).padding(.vertical, 8)
            }
        } foot: {
            Text(rules?.from ?? " ").foregroundStyle(ChatInk.secondary).font(.caption)
            Spacer()
            if let file = rules?.file {
                Button("Open File…") { open(file) }
            }
            Button("Done", action: close).keyboardShortcut(.defaultAction)
        }
        .task { if rules == nil { rules = await conversation.rules() } }
    }

    private func open(_ path: String) {
        let url = URL(fileURLWithPath: path)
        if !FileManager.default.fileExists(atPath: path) {
            try? FileMask.makeFolder(url.deletingLastPathComponent())
            try? Data("{\n  \"permissions\": {\n    \"allow\": [],\n    \"ask\": [],\n    \"deny\": []\n  }\n}\n".utf8).write(to: url)
            FileMask.open(url)
        }
        if !state.openFile(url) { state.notice = "Could not open \(shortened(path))." }
    }
}

/// /mcp: the harness's MCP servers, how each is doing, with Reconnect and a switch for Claude Code's.
struct ChatServersPanel: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    let close: () -> Void
    @State private var servers: [ChatServer]?
    @State private var loaded = false
    @State private var failure: String?

    /// `servers`: what to show at once, before the harness is asked.
    init(state: PickerState, chat: OpenChat, conversation: ChatSessionController, servers: [ChatServer]? = nil, close: @escaping () -> Void) {
        self.state = state
        self.chat = chat
        self.conversation = conversation
        self.close = close
        _servers = State(initialValue: servers)
        _loaded = State(initialValue: servers != nil)
    }

    var body: some View {
        ChatPanelCard(symbol: "server.rack", title: "MCP Servers") {
            if let servers, !servers.isEmpty { Text(servers.count == 1 ? "1 server" : "\(servers.count) servers") }
        } content: {
            if let failure {
                ChatPanelNote(text: failure)
            } else if !loaded {
                ProgressView().controlSize(.small).padding(.vertical, 8)
            } else if let servers {
                if servers.isEmpty { ChatPanelNote(text: "No MCP servers in this project or your own settings.") }
                ForEach(servers) { server in
                    HStack(spacing: 8) {
                        Circle().fill(server.tint).frame(width: 7, height: 7)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(server.name).font(.callout.weight(.medium))
                            if !server.detail.isEmpty {
                                Text(server.detail).font(.caption).foregroundStyle(ChatInk.secondary).lineLimit(2)
                            }
                        }
                        Spacer(minLength: 8)
                        Text(server.state).font(.caption).foregroundStyle(ChatInk.secondary)
                        if conversation.harness == "claude" {
                            Button("Reconnect") { act { try await conversation.reconnect(server.name) } }
                                .controlSize(.small)
                                .disabled(server.status == "disabled")
                            Toggle("On", isOn: Binding(get: { server.status != "disabled" },
                                                       set: { on in act { try await conversation.toggle(server.name, on: on) } }))
                                .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                        }
                    }
                    .padding(.vertical, 5)
                }
            } else {
                ChatPanelNote(text: "The servers show once \(chat.harness.name) runs: they start with the next message.")
            }
        } foot: {
            Button("MCP Settings…") { state.openMCPSettings(chat) }
            Spacer()
            Button("Done", action: close).keyboardShortcut(.defaultAction)
        }
        .task { if !loaded { await load() } }
    }

    private func load() async {
        do { servers = try await conversation.servers() } catch { failure = chatWords(error) }
        loaded = true
    }

    private func act(_ work: @escaping @MainActor () async throws -> Void) {
        Task {
            await conversation.asked(work)
            await load()
        }
    }
}

/// /skills: the skills the harness has, the project's first. Choosing one puts it in the composer.
struct ChatSkillsPanel: View {
    let conversation: ChatSessionController
    let insert: (String) -> Void
    let close: () -> Void

    var body: some View {
        let skills = ChatSlashMenu.ordered(conversation.commands.filter { $0.kind == .skill }, in: .skills)
        ChatPanelCard(symbol: "wand.and.stars", title: "Skills") {
            Text(ChatSlashMenu.sources(skills))
        } content: {
            if skills.isEmpty {
                ChatPanelNote(text: conversation.harness == "codex"
                              ? "No skills yet. Codex reads them from .agents/skills in the project and from your own skills folder."
                              : "No skills yet. Claude Code reads them from .claude/skills in the project and in your home folder.")
            }
            ForEach(skills) { skill in
                Button { insert(skill.line() + " "); close() } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "wand.and.stars").foregroundStyle(ChatInk.secondary).frame(width: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("/" + skill.name).font(.callout.weight(.medium))
                            if !skill.description.isEmpty {
                                Text(skill.description).font(.caption).foregroundStyle(ChatInk.secondary).lineLimit(2)
                            }
                        }
                        Spacer(minLength: 8)
                        Text(ChatSlashMenu.sources([skill])).font(.caption).foregroundStyle(ChatInk.secondary)
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } foot: {
            Text("Choose one to put it in the message").font(.caption).foregroundStyle(ChatInk.secondary)
            Spacer()
            Button("Done", action: close).keyboardShortcut(.defaultAction)
        }
        .onAppear { conversation.refreshCommands() }
    }
}

/// /status: the chat at a glance.
struct ChatStatusPanel: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    let close: () -> Void

    var body: some View {
        ChatPanelCard(symbol: "info.circle", title: "Status") {
            EmptyView()
        } content: {
            ForEach(Self.lines(state: state, chat: chat, conversation: conversation), id: \.0) { line in
                HStack(alignment: .firstTextBaseline) {
                    Text(line.0).foregroundStyle(ChatInk.secondary).fixedSize()
                    Spacer(minLength: 12)
                    Text(line.1).multilineTextAlignment(.trailing).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                        .font(line.0 == "ID" ? .system(.callout, design: .monospaced) : .callout)
                }
                .font(.callout).padding(.vertical, 4)
            }
        } foot: {
            Spacer()
            Button("Done", action: close).keyboardShortcut(.defaultAction)
        }
    }

    static func lines(state: PickerState, chat: OpenChat, conversation: ChatSessionController) -> [(String, String)] {
        let session = conversation.transcript.session
        var lines: [(String, String)] = [("Harness", chat.harness.name), ("Engine", (chat.engine ?? state.engine).name)]
        lines.append(("Model", session.model.isEmpty ? conversation.model : session.model))
        if let effort = conversation.effortChoices.first(where: \.on) { lines.append(("Effort", effort.title + (effort.usual ? ", as usual" : ""))) }
        if conversation.ultracode == true { lines.append(("Ultracode", "On")) }
        if conversation.capabilities.modes { lines.append(("Mode", conversation.permissionMode.title)) }
        lines.append(("Folder", shortened(conversation.folder)))
        if let title = conversation.transcript.title { lines.append(("Conversation", title)) }
        if let id = conversation.session { lines.append(("ID", id)) }
        // As the status bar and the context's popover say it (see `PickerState.shownContext`).
        if let context = state.shownContext(chat) {
            lines.append(("Context", Chat.size(context.total) + (context.window.map { " of " + StatusItem.window($0) } ?? "")))
        }
        let state: String = switch conversation.status {
        case .idle: conversation.active ? "Ready" : "Not running: starts with the next message"
        case .ended(let error): error.map { "Ended: " + $0 } ?? "Ended"
        default: "Working"
        }
        lines.append(("Status", state))
        return lines
    }
}

/// /model: the composer's model menu, as a list.
struct ChatModelPanel: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    let close: () -> Void

    var body: some View {
        let models = ChatModelMenu.models(state, chat)
        ChatPanelCard(symbol: "cube", title: "Model") {
            Text((chat.engine ?? state.engine).name)
        } content: {
            // As the composer's menu: the chat's own model until its engine has said what it has.
            if let words = ChatModelMenu.unlisted(state, chat, models) {
                if !conversation.model.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark").frame(width: 14)
                        Text(conversation.model).font(.callout).lineLimit(1).truncationMode(.middle)
                    }
                    .padding(.vertical, 4)
                }
                ChatPanelNote(text: words)
            }
            ForEach(models) { model in
                Button { choose(model.id) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark").opacity(model.id == conversation.model ? 1 : 0).frame(width: 14)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(model.id).font(.callout).lineLimit(1).truncationMode(.middle)
                            if let line = ChatModelMenu.line(model, conversation, in: state.catalog(of: chat)) {
                                Text(line).font(.caption).foregroundStyle(ChatInk.secondary).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 4).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } foot: {
            Text("For the next message").font(.caption).foregroundStyle(ChatInk.secondary)
            Spacer()
            Button("Done", action: close).keyboardShortcut(.defaultAction)
        }
    }

    private func choose(_ model: String) {
        close()
        Task { await conversation.asked { try await conversation.setModel(model) } }
    }
}

/// /effort: what the effort's button has, as a list.
struct ChatEffortPanel: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    let close: () -> Void

    var body: some View {
        let choices = EffortChoices(state, conversation, chat: chat)
        ChatPanelCard(symbol: EffortButton.symbol, title: "Effort") {
            Text(conversation.model)
        } content: {
            ForEach(choices.rows) { effort in
                row(effort.title, end: effort.note, on: effort.on) { try await conversation.setEffort(effort.id.isEmpty ? nil : effort.id) }
            }
            if let none = choices.none { ChatPanelNote(text: none + ".") }
            if choices.ultracode != nil || choices.needs != nil {
                if !choices.rows.isEmpty { Divider().padding(.vertical, 4) }
                row(ChatEffort.ultracode, note: choices.needs ?? choices.splits, on: choices.ultracode == true) { try await conversation.setUltracode(choices.ultracode != true) }.disabled(choices.needs != nil)
            }
        } foot: {
            if let cost = choices.cost { Text(cost).font(.caption).foregroundStyle(ChatInk.secondary) }
            Spacer()
            Button("Done", action: close).keyboardShortcut(.defaultAction)
        }
    }

    private func row(_ title: String, note: String? = nil, end: String = "", on: Bool, _ choose: @escaping @MainActor () async throws -> Void) -> some View {
        Button {
            close()
            Task { await conversation.asked(choose) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark").opacity(on ? 1 : 0).frame(width: 14)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.callout)
                    if let note { Text(note).font(.caption).foregroundStyle(ChatInk.secondary) }
                }
                Spacer(minLength: 0)
                if !end.isEmpty { Text(end).font(.caption).foregroundStyle(ChatInk.secondary) }
            }
            .padding(.vertical, 4).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// /resume: the project's earlier conversations in this harness, the newest first. One opens as a chat of its own.
struct ChatResumePanel: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    let close: () -> Void
    @State private var chats: [Chat]?

    var body: some View {
        ChatPanelCard(symbol: "clock.arrow.circlepath", title: "Resume") {
            Text(shortened(chat.folder)).truncationMode(.head)
        } content: {
            if let chats {
                if chats.isEmpty { ChatPanelNote(text: "No earlier conversations of \(chat.harness.name) in this project.") }
                ForEach(chats) { earlier in
                    Button { resume(earlier) } label: {
                        HStack(spacing: 8) {
                            Text(earlier.name.isEmpty ? "Untitled" : earlier.name).font(.callout).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(ProjectAge.words(earlier.time)).monospacedDigit().font(.caption).foregroundStyle(ChatInk.secondary)
                            if earlier.tokens > 0 { Text(earlier.size).font(.caption).monospacedDigit().foregroundStyle(ChatInk.secondary) }
                        }
                        .padding(.vertical, 4).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } else {
                ProgressView().controlSize(.small).padding(.vertical, 8)
            }
        } foot: {
            Text("Opens as a chat of its own").font(.caption).foregroundStyle(ChatInk.secondary)
            Spacer()
            Button("Done", action: close).keyboardShortcut(.defaultAction)
        }
        .task {
            let tool = chat.tool, folder = chat.folder, current = conversation.session
            let hidden = state.labels.hidden
            chats = state.labels.noted(await Task.detached { ChatResumePanel.earlier(tool, folder: folder, leaving: current, hidden: hidden) }.value)
        }
    }

    nonisolated static func earlier(_ tool: String, folder: String, leaving current: String?, hidden: Set<String> = []) -> [Chat] {
        let all = tool == Harness.standard ? Sessions.list(for: folder) : Histories.list(tool, for: folder)
        return shown(all, tool, leaving: current, hidden: hidden)
    }
    /// The newest, without the conversation that is on show and without the hidden ones.
    nonisolated static func shown(_ all: [Chat], _ tool: String, leaving current: String?, hidden: Set<String>) -> [Chat] {
        Array(all.filter { $0.id != current && !hidden.contains(tool + "/" + $0.id) }.sorted { $0.time > $1.time }.prefix(30))
    }

    private func resume(_ earlier: Chat) {
        close()
        guard state.path == chat.folder else { state.notice = "Open the project first to resume one of its conversations."; return }
        state.launch("resume", chat: earlier.id, tool: chat.tool, topic: earlier.title)
    }
}

/// /rename: a new name for the conversation.
struct ChatRenamePanel: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    let close: () -> Void
    @State private var name = ""
    @FocusState private var focused: Bool

    var body: some View {
        ChatPanelCard(symbol: "pencil", title: "Rename") {
            EmptyView()
        } content: {
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit(save)
                .padding(.vertical, 6)
        } foot: {
            Text(ChatSessionController.keepsNames.contains(chat.tool) ? "\(chat.harness.name) keeps the name" : "The name shows in \(appName) only").font(.caption).foregroundStyle(ChatInk.secondary)
            Spacer()
            Button("Cancel", action: close)
            Button("Rename", action: save).keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .onAppear {
            name = SidebarWords.own(chat) ?? conversation.transcript.title ?? chat.topic
            focused = true
        }
    }

    private func save() {
        let words = name
        close()
        Task { await conversation.asked { try await state.rename(chat, to: words) } }
    }
}

/// /review: Codex's reviewer, on the uncommitted changes, against a branch, on a commit, or as the person says.
struct ChatReviewPanel: View {
    let state: PickerState
    let conversation: ChatSessionController
    let close: () -> Void
    enum Target: String, CaseIterable, Identifiable {
        case uncommitted = "Uncommitted changes", branch = "Against a branch", commit = "A commit", custom = "Custom instructions"
        var id: String { rawValue }
    }
    @State private var target = Target.uncommitted
    @State private var words = ""

    var body: some View {
        ChatPanelCard(symbol: "list.bullet.indent", title: "Review") {
            EmptyView()
        } content: {
            Picker("Review", selection: $target) {
                ForEach(Target.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.radioGroup).labelsHidden()
            .padding(.vertical, 6)
            if target != .uncommitted {
                TextField(target == .branch ? "Branch, such as main" : target == .commit ? "Commit" : "What to look at", text: $words)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(start)
                    .padding(.bottom, 6)
            }
        } foot: {
            Text("Codex reviews in this conversation").font(.caption).foregroundStyle(ChatInk.secondary)
            Spacer()
            Button("Cancel", action: close)
            Button("Review", action: start).keyboardShortcut(.defaultAction)
                .disabled(target != .uncommitted && words.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    static func target(_ target: Target, _ words: String) -> CodexAppServer.JSON {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        return switch target {
        case .uncommitted: .object(["type": .string("uncommittedChanges")])
        case .branch: .object(["type": .string("baseBranch"), "branch": .string(words)])
        case .commit: .object(["type": .string("commit"), "sha": .string(words)])
        case .custom: .object(["type": .string("custom"), "instructions": .string(words)])
        }
    }

    private func start() {
        let chosen = Self.target(target, words)
        close()
        Task { await conversation.asked { try await conversation.review(chosen) } }
    }
}
