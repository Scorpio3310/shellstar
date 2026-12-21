import SwiftUI

/// What a harness sends a model before the person's first word, its own instructions and its tools' descriptions, and
/// so how much context a model needs for the harness to start at all.
///
/// Measured on 2026-12-21 in the macOS 27 VM: each harness, with no settings of the person's, in an empty folder, asked
/// "say hi" against a fake server that keeps each request, as the app starts it (`EngineRecipes`); the largest request's
/// body, in characters. Claude Code 2.1.353 48,309 (its system prompt 15,480, 12 tools 31,659), Codex 0.179 41,014 (its
/// instructions 21,889, 8 tools 16,738), Mistral Vibe 3.2.4 38,368, Oh My Pi 19.7 37,114, Qwen Code 0.30.3 30,785,
/// OpenCode 1.19.6 30,765, Goose 1.63 17,642 (with its developer extension) and Pi 1.10 5,580. The project's
/// instructions, skills and MCP servers, and the browser for agents, add to it. Copilot CLI needs a GitHub account to
/// start, and Hermes Agent and OpenClaw were not measured: they have no figure, and no note.
enum HarnessStart {
    static let characters: [String: Int] = [
        "claude": 48_309, "codex": 41_014, "vibe": 38_368, "omp": 37_114, "qwen": 30_785, "opencode": 30_765,
        "goose": 17_642, "pi": 5_580,
    ]
    /// The tools' JSON has fewer characters to a token than prose has: 3.5 is on the safe side of both.
    static let perToken = 3.5
    /// Room for the person's first message and the model's first answer.
    static let room = 4096

    /// The context a harness needs to start: its prompt and room for the first exchange, rounded up to whole K.
    static func needs(_ harness: String) -> Int? {
        guard let count = characters[harness] else { return nil }
        let tokens = Int((Double(count) / perToken).rounded(.up)) + room
        return (tokens + 1023) / 1024 * 1024
    }
}

/// A model whose context is smaller than its harness needs to start. The project page says it under the model, and
/// the Chat view over the composer until the first turn; neither stops the chat (`ContextShortNote`, `ChatContextNote`).
struct ContextShortfall: Equatable, Sendable {
    var model: String
    var harness: String
    var context: Int
    var needs: Int
    /// The engine has not said the window yet, as oMLX for a model that is not loaded.
    var estimated = false
    /// Where to choose a larger context: "in oMLX (…)".
    var place: String

    /// "Llama-3-8B holds 8K; Codex needs about 16K. Choose another model, or raise its context in Ollama's settings."
    var text: String {
        (estimated ? "\(model) most likely holds " : "\(model) holds ") + Catalog.size(context) + "; "
            + "\(harness) needs about \(Catalog.size(needs)). Choose another model, or raise its context \(place)."
    }

    static func of(model: String, context: Int?, estimated: Bool = false, harness tool: String, engine: any Engine) -> ContextShortfall? {
        guard let context, context > 0, let needs = HarnessStart.needs(tool), context < needs else { return nil }
        let harness = Harness.named(tool)
        // Under the harness's own floor its row says so already, and the model cannot be chosen once the window is known.
        if let floor = harness.minimum, context < floor { return nil }
        return ContextShortfall(model: model, harness: harness.name, context: context, needs: needs, estimated: estimated,
                                place: place(engine))
    }

    /// The engine's own setting for the context it gives a model, where it has one.
    static func place(_ engine: any Engine) -> String {
        switch engine.kind {
        case .omlx: "in oMLX"
        case .ollama: "in Ollama’s Context length setting"
        case .endpoint:
            switch (engine as? EndpointEngine)?.settings.preset ?? .generic {
            case .lmstudio: "in LM Studio’s Context Length"
            case .llama: "with llama-server’s --ctx-size"
            case .generic: "on the server"
            }
        }
    }
}

/// A model that runs with less context than its chat's harness counts on, as LM Studio may load one again after a while,
/// or Ollama when memory is short. The engine then refuses a longer prompt, or cuts it without a word.
struct ContextGap: Equatable, Sendable {
    var model: String
    var engine: String
    var harness: String
    /// What the engine says it gives the model, and what the harness counts on.
    var given: Int
    var told: Int
    /// What to do about it on this engine.
    var remedy: String

    /// "LM Studio runs qwen3 with 8K of context, but Claude Code counts on 64K, so longer prompts are refused or cut.
    /// Unload the model, then start a new chat."
    var text: String {
        "\(engine) runs \(model) with \(StatusItem.window(given)) of context, but \(harness) counts on \(StatusItem.window(told)), "
            + "so longer prompts are refused or cut. \(remedy)"
    }

    /// Nil when either is not known, and for less than a tenth of difference, which a harness keeps free anyway. The app
    /// loads a model anew with its own window on LM Studio, and reads the one Ollama gives it; the others have a setting.
    static func of(model: Model?, told: Int?, harness: String, engine: any Engine) -> ContextGap? {
        guard let model, model.loaded || model.served, !model.estimated, let given = model.limit, given > 0, let told, given < told / 10 * 9 else { return nil }
        let preset = (engine as? EndpointEngine)?.settings.preset
        return ContextGap(model: model.id, engine: preset?.name ?? engine.name, harness: Harness.named(harness).name, given: given, told: told,
                          remedy: engine.kind == .ollama || preset == .lmstudio ? "Unload the model, then start a new chat." : "Raise its context \(ContextShortfall.place(engine)), then start a new chat.")
    }
}

extension PickerState {
    /// Once a chat in the Chat view has had a reply in this run: whether its model runs with what its harness said it
    /// counts on.
    func contextGap(of chat: OpenChat) -> ContextGap? {
        guard let conversation = chat.conversation, !conversation.busy, let told = conversation.transcript.usage?.window,
              let engine = chat.engine, engine.identity == self.engine.identity else { return nil }
        let id = conversation.model ?? chat.model
        return ContextGap.of(model: catalog.model(id), told: told, harness: chat.tool, engine: engine)
    }

    /// The project's model and harness, before a chat starts.
    var contextShortfall: ContextShortfall? {
        guard let model = chosen, !model.blocked else { return nil }
        return ContextShortfall.of(model: model.id, context: model.limit, estimated: model.estimated, harness: tool, engine: engine)
    }

    /// A chat's model, while it runs on the engine whose models are listed.
    func contextShortfall(of chat: OpenChat) -> ContextShortfall? {
        guard let engine = chat.engine, engine.identity == self.engine.identity else { return nil }
        let id = chat.conversation?.model ?? chat.model
        guard let model = catalog.models.first(where: { $0.id == id || (!$0.alias.isEmpty && $0.alias == id) }), !model.blocked
        else { return nil }
        return ContextShortfall.of(model: model.id, context: model.limit, estimated: model.estimated, harness: chat.tool, engine: engine)
    }
}

/// Under the project's model: its context is smaller than the harness needs to start.
struct ContextShortNote: View {
    let state: PickerState
    var body: some View {
        if let short = state.contextShortfall {
            Label(short.text, systemImage: "exclamationmark.triangle.fill")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Over the composer of a chat in the Chat view that has had no turn yet: the same, with Choose Model…, which opens
/// the model's panel over the composer as `/model` does, and a way to put it away. After a reply, that the model runs
/// with less context than the harness counts on (`ContextGap`).
struct ChatContextNote: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    @State private var dismissed = false
    @State private var gapDismissed = false

    var body: some View {
        if !dismissed, conversation.turns.isEmpty, let short = state.contextShortfall(of: chat) {
            ChatAttachmentNote(symbol: "exclamationmark.triangle.fill", text: short.text, warning: true,
                               choice: ("Choose Model…", { conversation.requestedPanel = .model })) { dismissed = true }
        } else if !gapDismissed, let gap = state.contextGap(of: chat) {
            ChatAttachmentNote(symbol: "exclamationmark.triangle.fill", text: gap.text, warning: true) { gapDismissed = true }
        }
    }
}
