import SwiftUI

/// The one line under the tray of a project's page: what is in the way of its next chat, the worst of it, with the button that
/// helps. How the model is, in memory or not and for how long it loads, its own button in the field says, and nothing here does.
struct ProjectWord: Equatable {
    enum Tone: Equatable { case warning, quiet }
    enum Sign: Equatable {
        /// A spinner.
        case busy
        case symbol(String)
    }
    enum Act: Equatable {
        case start, reload, allow, use(EngineKind), source, firstModel, choose, install, overrides, note(HarnessNote)
        /// An engine's page in the browser, and Settings › Engine.
        case get(EngineKind), settings
    }
    var text: String
    var sign: Sign
    var tone = Tone.quiet
    var button: String?
    var act: Act?
    var help = ""
    /// What goes on after `text`, quietly where that warns: a suggestion is no warning.
    var rest = ""
    /// What VoiceOver calls the button, where its title doesn't say enough.
    var spoken: String?
    /// A second button, where there are two ways.
    var also: Also?
    struct Also: Equatable { var button: String, act: Act }

    /// The chat can begin, and there is nothing to know first.
    static let nothing = ProjectWord(text: "", sign: .symbol(""))
    var isEmpty: Bool { text.isEmpty }

    private static func warning(_ text: String, _ button: String? = nil, _ act: Act? = nil, help: String = "") -> ProjectWord {
        ProjectWord(text: text, sign: .symbol("exclamationmark.triangle.fill"), tone: .warning, button: button, act: act, help: help)
    }

    /// The word for the selected project.
    @MainActor static func of(_ state: PickerState) -> ProjectWord {
        let facts = ChatHeader.Facts(state), engine = state.engine.name, harness = state.harness, catalog = state.catalog
        // Nothing runs without the engine.
        if state.starts, let word = first(state, facts) { return word }
        if let there = state.page.instead { return warning("oMLX is not installed. \(there.name) is.", "Use \(there.name)", .use(there), help: LooseChats.is(state.path) ? "Runs these chats on \(there.name)" : "Runs this project on \(there.name)") }
        if let said = state.firstModel {
            var word = said.model == nil ? warning("\(engine) has no model yet.", "Get a Model…", .source)
                : warning("\(engine) has no model yet.", "Get It…", .firstModel, help: "Says how \(engine) gets it. Nothing is downloaded before you start it there.")
            word.rest = said.model == nil && state.starts ? said.title + " " + said.detail : said.sentence
            word.spoken = said.model == nil ? nil : said.spoken
            return word
        }
        if !catalog.need.isEmpty, catalog.state != .ready {
            return catalog.lacksModel ? warning(catalog.need, "Get a Model…", .source) : warning(catalog.need)
        }
        if facts.engine == .trouble {
            return switch facts.action {
            case .start: warning("\(engine) is stopped", "Start \(engine)", .start, help: facts.help)
            case .reload where catalog.state == .localOnly && state.endpointUnsaid: warning("The endpoint's address isn't confirmed", "Allow…", .allow, help: "Asks you whether chats may go to this computer")
            case .reload: warning(facts.words, "Reload", .reload, help: facts.help)
            case nil: warning(facts.words, help: facts.help)
            }
        }
        if facts.engine == .waiting { return ProjectWord(text: state.starting ? "\(engine) is starting…" : "Checking \(engine)…", sign: .busy, help: facts.help) }
        // Then the harness, and a model for it.
        if !harness.unavailable.isEmpty { return warning("\(harness.name) can't run on \(engine)", "Choose…", .choose, help: harness.unavailable) }
        if !harness.installed {
            var word = warning("\(harness.name) is not installed", "How to Install…", .install,
                               help: "\(engine) does not find it. Install it, or choose another harness.")
            // Nobody has met the word yet.
            if state.starts { (word.text, word.rest) = (word.text + ".", "A harness lets the model work on your files. To choose another, click \(harness.name) above.") }
            return word
        }
        if !catalog.need.isEmpty { return catalog.lacksModel ? warning(catalog.need, "Get a Model…", .source) : warning(catalog.need) }
        guard let model = state.chosen else {
            return warning(state.modelID.isEmpty ? "Choose a model first" : "\(state.modelID) is not on \(engine) any more", "Choose…", .choose)
        }
        if model.blocked { return warning(tooSmall(model, for: harness) ?? model.reason, "Choose…", .choose) }
        // It would begin, and not as the person thinks.
        if !state.starts, state.tool == Harness.standard, let first = state.claudeOverrides.first {
            return warning(first.line, "Show in Finder", .overrides, help: first.effect(engine) + " " + ClaudeOverride.why(engine))
        }
        if let short = state.contextShortfall { return warning(short.text, "Choose…", .choose) }
        if let note = state.harnessNote(nil), note.warns {
            return warning("\(harness.name) " + note.lowered, note.button, .note(note), help: state.harnessNoteHelp(note))
        }
        if let leaves = leaves(state) { return leaves }
        // Of the model's memory only what no loading changes. One that is there, or on its way, has shown that it fits.
        if state.loadable, !model.loaded, !state.loading(model), !state.unloading(model), !catalog.fits(model) {
            return warning("\(model.id) is too large for this Mac's memory", "Choose…", .choose, help: state.explanation(model))
        }
        return nothing
    }

    /// What is wrong with the engine in a window without a project, where nobody has met one before: with what it is and where one is
    /// to be had. Nil where the words of every page do.
    @MainActor private static func first(_ state: PickerState, _ facts: ChatHeader.Facts) -> ProjectWord? {
        guard !state.lacksOnlyOMLX, facts.engine == .trouble else { return nil }
        if state.engine.kind == .endpoint {
            // Its address may wait for a yes. Everything else about it is in Settings.
            guard [.offline, .timeout, .auth, .invalid, .localOnly].contains(state.catalog.state), !(state.catalog.state == .localOnly && state.endpointUnsaid) else { return nil }
            return warning(facts.words, "Settings…", .settings, help: "Opens Settings › Engine, where the endpoint's address and key are")
        }
        guard state.absent, [.offline, .invalid].contains(state.catalog.state) else { return nil }
        var word = warning("No engine is installed.", "Get oMLX", .get(.omlx), help: "Opens its page in your browser. Once an engine is installed, this page goes on by itself.")
        word.rest = "An engine runs the models on this Mac."
        word.also = Also(button: "Get Ollama", act: .get(.ollama))
        return word
    }

    /// That what is written goes to another computer: where the engine passes the model's requests on to, or where the engine
    /// itself is. Nil for a model on this Mac. It is said also where something is in the way.
    @MainActor static func leaves(_ state: PickerState) -> ProjectWord? {
        guard let model = state.chosen else { return nil }
        if let host = model.remote {
            return ProjectWord(text: "In the cloud: what you write leaves this Mac", sign: .symbol("cloud"), help: "Runs at \(host): every prompt, file and reply of a chat goes there")
        }
        return NetEngine.elsewhere(state.engine).map {
            ProjectWord(text: "On another computer: what you write leaves this Mac", sign: .symbol("network"), help: "Runs at \($0): every prompt, file and reply of a chat goes there")
        }
    }

    /// "Claude Code needs 48K, Qwen3-4B has 32K", where that is what keeps the model from being used.
    static func tooSmall(_ model: Model, for harness: Harness) -> String? {
        guard let floor = harness.minimum, let limit = model.limit, limit < floor else { return nil }
        return "\(harness.name) needs \(Catalog.size(floor)), \(model.id) has \(Catalog.size(limit))"
    }
}

extension HarnessNote {
    /// What it says, to go on after the harness's name.
    var lowered: String { text.prefix(1).lowercased() + text.dropFirst() }
}

extension PickerState {
    /// Does what the button of a project's line says. `choose`: opens the panel of the harness or of the model.
    func act(on word: ProjectWord, choose: () -> Void) { act(word.act, choose: choose) }
    func act(_ act: ProjectWord.Act?, choose: () -> Void) {
        switch act {
        case .start: startServer()
        case .reload: perform(.reload)
        case .allow: askEndpoint()
        // Before there is a project it is the engine of new projects.
        case .use(let kind): if starts { setDefaultEngine(kind) } else { pickEngine(kind) }
        case .get(let kind): firstModels.open(engines(kind, store).source)
        case .settings: openSettings(pane: .engine)
        case .firstModel: getFirstModel()
        case .source, nil: break
        case .choose: choose()
        case .install: showInstall(harness)
        case .overrides: if let first = claudeOverrides.first { revealClaudeSettings(first) }
        case .note(let note): self.act(on: note)
        }
    }
}

/// The line as it stands under the tray, with its button.
struct ProjectWordView: View {
    let state: PickerState
    let word: ProjectWord
    let choose: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                sign
                words.lineLimit(word.rest.isEmpty ? 3 : nil).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(word.tone == .warning ? ChatInk.warning : ChatInk.secondary)
            .help(word.help)
            if word.act == .source {
                ModelSourceButton(engine: state.engine, gets: state.splashDesk.knows ? { state.getSplashModels() } : nil).controlSize(.small).fixedSize()
            } else if let button = word.button {
                Button(button) { state.act(on: word, choose: choose) }
                    .controlSize(.small).fixedSize().padding(.vertical, -3)
                    .accessibilityLabel(word.spoken ?? button)
                if let also = word.also { Button(also.button) { state.act(also.act, choose: choose) }.controlSize(.small).fixedSize().padding(.vertical, -3).help(word.help) }
            }
        }
        .foregroundStyle(.primary)
        .accessibilityElement(children: .contain)
    }

    private var words: Text { word.rest.isEmpty ? Text(word.text) : Text("\(Text(word.text)) \(Text(word.rest.keptGB).foregroundStyle(ChatInk.secondary))") }
    @ViewBuilder private var sign: some View { ProjectSignView(sign: word.sign) }
}

/// The spinner or the symbol before a word under the field.
struct ProjectSignView: View {
    let sign: ProjectWord.Sign
    var body: some View {
        switch sign {
        case .busy: ProgressView().controlSize(.mini).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
        case .symbol(let name): Image(systemName: name).font(.system(size: 11)).accessibilityHidden(true)
        }
    }
}

/// How the project's check went the last time one of its open chats ran it, as long as no file has changed since.
struct ProjectCheckWord: Equatable {
    enum State: Equatable { case running, passed, failed }
    var command: String
    var state: State
    /// The chat after whose turn it ran.
    var chat: OpenChat.ID
    var text: String {
        switch state {
        case .running: "\(command) is running"
        case .passed: "\(command) passed"
        case .failed: "\(command) failed"
        }
    }
}

extension PickerState {
    /// Nil in a project without a check, and while nothing is known of how its files do now.
    var checkWord: ProjectCheckWord? {
        guard let check = check(for: path), check.on, check.sound else { return nil }
        let runs = terminals.chats.filter { $0.folder == path }.compactMap { chat in chat.conversation?.checker?.last.map { (chat: chat.id, run: $0.run, stale: $0.stale) } }
        if let now = runs.first(where: { $0.run.running }) { return .init(command: check.command, state: .running, chat: now.chat) }
        guard let last = runs.max(by: { ($0.run.began ?? .distantPast) < ($1.run.began ?? .distantPast) }), !last.stale, last.run.check.command == check.command else { return nil }
        if last.run.clean { return .init(command: check.command, state: .passed, chat: last.chat) }
        return last.run.failed || last.run.contradicted ? .init(command: check.command, state: .failed, chat: last.chat) : nil
    }
}

extension PickerState {
    /// The chat after whose turn a project's check ran, while it is open.
    func checked(_ word: ProjectCheckWord) -> OpenChat? { terminals.chats.first { $0.id == word.chat } }
}
