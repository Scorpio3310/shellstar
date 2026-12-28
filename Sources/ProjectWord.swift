import SwiftUI

/// How a project's next chat would begin, under the field of its page. What is wrong comes first, the worst of it, with the
/// button that helps. How the model or the engine is stands in the line with where the chat works; anything else that is
/// wrong has a line of its own below (`inLine`).
struct ProjectWord: Equatable {
    enum Tone: Equatable { case warning, quiet }
    enum Sign: Equatable {
        /// A green dot, a grey one, or a spinner.
        case ready, asleep, busy
        case symbol(String)
    }
    enum Act: Equatable {
        case start, reload, allow, useOllama, source, firstModel, choose, install, load, overrides, note(HarnessNote)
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
    var inLine: Bool { tone == .quiet || act == .start || act == .reload || act == .allow }

    private static func warning(_ text: String, _ button: String? = nil, _ act: Act? = nil, help: String = "") -> ProjectWord {
        ProjectWord(text: text, sign: .symbol("exclamationmark.triangle.fill"), tone: .warning, button: button, act: act, help: help)
    }

    /// The word for the selected project.
    @MainActor static func of(_ state: PickerState) -> ProjectWord {
        let facts = ChatHeader.Facts(state), engine = state.engine.name, harness = state.harness, catalog = state.catalog
        // Nothing runs without the engine.
        if state.lacksOnlyOMLX { return warning("oMLX is not installed. Ollama is.", "Use Ollama", .useOllama, help: "Runs this project on Ollama") }
        if let said = state.firstModel {
            var word = said.model == nil ? warning("\(engine) has no model yet.", "Get a Model…", .source)
                : warning("\(engine) has no model yet.", "Get It…", .firstModel, help: "Says how \(engine) gets it. Nothing is downloaded before you start it there.")
            word.rest = said.sentence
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
            return warning("\(harness.name) is not installed", "How to Install…", .install,
                           help: "\(engine) does not find it. Install it, or choose another harness for this project.")
        }
        if !catalog.need.isEmpty { return catalog.lacksModel ? warning(catalog.need, "Get a Model…", .source) : warning(catalog.need) }
        guard let model = state.chosen else {
            return warning(state.modelID.isEmpty ? "Choose a model first" : "\(state.modelID) is not on \(engine) any more", "Choose…", .choose)
        }
        if model.blocked { return warning(tooSmall(model, for: harness) ?? model.reason, "Choose…", .choose) }
        // It would begin, and not as the person thinks.
        if state.tool == Harness.standard, let first = state.claudeOverrides.first {
            return warning(first.line, "Show in Finder", .overrides, help: first.effect(engine) + " " + ClaudeOverride.why(engine))
        }
        if let short = state.contextShortfall { return warning(short.text, "Choose…", .choose) }
        if let note = state.harnessNote(nil), note.warns {
            return warning("\(harness.name) " + note.lowered, note.button, .note(note), help: state.harnessNoteHelp(note))
        }
        if let leaves = leaves(state) { return leaves }
        if state.loading(model) { return ProjectWord(text: "", sign: .busy, help: ModelStatus.help(state, model)) }
        if state.unloading(model) { return ProjectWord(text: "Unloading…", sign: .busy) }
        if model.loaded { return ProjectWord(text: "Model loaded", sign: .ready, help: ModelStatus.help(state, model)) }
        // An engine that loads a model by itself, once it is asked for it, and one of one model, which has it ready.
        guard state.loadable else {
            return ProjectWord(text: model.served ? model.availability : "Loads first", sign: model.served ? .ready : .asleep, help: ModelStatus.help(state, model))
        }
        if !catalog.fits(model) { return warning("\(model.id) is too large for this Mac's memory", "Choose…", .choose, help: state.explanation(model)) }
        let wait = catalog.loadTime(model).flatMap { $0 >= 1 ? ", about \(PickerState.seconds($0))" : nil } ?? ""
        return ProjectWord(text: "Loads first" + wait, sign: .asleep, button: "Load Now", act: .load, help: ModelStatus.help(state, model))
    }

    /// That what is written goes to another computer: where the engine passes the model's requests on to, or where the engine
    /// itself is. Nil for a model on this Mac. It stands in the line also where something else is said below.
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
    /// A wait as a line names it: in steps of five seconds, or in minutes.
    static func seconds(_ time: TimeInterval) -> String {
        time < 55 ? "\(max(1, Int((time / 5).rounded(.up))) * 5) s" : "\(Int((time / 60).rounded())) min"
    }
    /// Does what the button of a project's line says. `choose`: opens the panel of the harness or of the model.
    func act(on word: ProjectWord, choose: () -> Void) {
        switch word.act {
        case .start: startServer()
        case .reload: perform(.reload)
        case .allow: askEndpoint()
        case .useOllama: pickEngine(.ollama)
        case .firstModel: getFirstModel()
        case .source, nil: break
        case .choose: choose()
        case .install: showInstall(harness)
        case .load: if let chosen { toggleLoaded(chosen.id) }
        case .overrides: if let first = claudeOverrides.first { revealClaudeSettings(first) }
        case .note(let note): act(on: note)
        }
    }
}

/// The line as it stands under the field, with its button.
struct ProjectWordView: View {
    let state: PickerState
    let word: ProjectWord
    let choose: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                sign
                // The estimate counts down, so the line is drawn again every second.
                if let model = state.chosen, word.text.isEmpty {
                    TimelineView(.periodic(from: .now, by: 1)) { context in Text(state.progress(model, at: context.date)).monospacedDigit() }
                } else {
                    words.lineLimit(word.rest.isEmpty ? 3 : nil).fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(word.tone == .warning ? ChatInk.warning : ChatInk.secondary)
            .help(word.help)
            if word.act == .source {
                ModelSourceButton(engine: state.engine).controlSize(.small).fixedSize()
            } else if let button = word.button {
                Button(button) { state.act(on: word, choose: choose) }
                    .controlSize(.small).fixedSize().padding(.vertical, -3)
                    .accessibilityLabel(word.spoken ?? button)
                    .disabled(word.act == .load && state.chosen.map(state.canChange) != true)
            }
        }
        .foregroundStyle(.primary)
        .accessibilityElement(children: .contain)
    }

    private var words: Text { word.rest.isEmpty ? Text(word.text) : Text("\(Text(word.text)) \(Text(word.rest.keptGB).foregroundStyle(ChatInk.secondary))") }
    @ViewBuilder private var sign: some View { ProjectSignView(sign: word.sign) }
}

/// The dot, the spinner or the symbol before a word under the field.
struct ProjectSignView: View {
    let sign: ProjectWord.Sign
    var body: some View {
        switch sign {
        case .ready: dot(.green)
        case .asleep: dot(Color.secondary.opacity(0.6))
        case .busy: ProgressView().controlSize(.mini).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
        case .symbol(let name): Image(systemName: name).font(.system(size: 11)).accessibilityHidden(true)
        }
    }
    private func dot(_ colour: Color) -> some View {
        Circle().fill(colour).frame(width: 7, height: 7).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }.accessibilityHidden(true)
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

struct ProjectCheckView: View {
    let state: PickerState
    let word: ProjectCheckWord
    /// A long command keeps its end, which says how it went.
    static let widest: CGFloat = 220

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Button(action: show) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    switch word.state {
                    case .running: ProjectSignView(sign: .busy)
                    case .passed: Image(systemName: "checkmark").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.green)
                    case .failed: Image(systemName: "xmark").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(ChatInk.warning)
                    }
                    Text(word.text).lineLimit(1).truncationMode(.head).frame(maxWidth: Self.widest).fixedSize()
                        .foregroundStyle(word.state == .failed ? ChatInk.warning : ChatInk.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if word.state == .failed { Button("Show", action: show).controlSize(.small).fixedSize().padding(.vertical, -3) }
        }
        .help("Shows the chat after whose turn it ran")
        .accessibilityElement(children: .combine)
    }
    private func show() { if let chat = state.terminals.chats.first(where: { $0.id == word.chat }) { state.show(chat, focus: true) } }
}
