import SwiftUI

// How the model on a button is: in memory, not loaded, on its way, somewhere else, or not to be had. A sign before its name
// says it, and a quiet word after the name where the sign alone would leave a question.

struct ModelWord: Equatable {
    enum Sign: Equatable {
        /// In memory: a green dot. It is also that of an engine that says nothing of loading, whose model is there while it runs.
        case ready
        /// Not loaded: a ring.
        case asleep
        /// It loads, or the engine starts or is being asked.
        case busy
        /// Not on this Mac: in a cloud, or on another computer.
        case cloud, away
        /// It can't run as it is, or none is chosen.
        case trouble
        /// Nothing is claimed of it.
        case unknown

        /// The least it takes before the name. A model that loads and is loaded then keeps its name where it was.
        var width: CGFloat {
            switch self {
            case .cloud, .away: 15
            case .trouble: 13
            case .unknown: 0
            default: 11
            }
        }
    }
    /// A load that goes on: since when, and how long the model usually takes. Each is nil where nobody said.
    struct Loads: Equatable {
        var since: Date?
        var usual: TimeInterval?
        /// "loading, about 15 s left", in the words of `PickerState.left`, and never a share of the whole.
        func words(at date: Date = Date()) -> String {
            let left = PickerState.left(elapsed: since.map { date.timeIntervalSince($0) } ?? 0, usual: usual)
            return ["loading", left].compactMap { $0 }.joined(separator: ", ")
        }
        /// The same as a row of the panel says it.
        func line(at date: Date = Date()) -> String { PickerState.progress(elapsed: since.map { date.timeIntervalSince($0) } ?? 0, usual: usual) }
        /// The longest it comes to say, whose room it keeps: nothing beside it moves while it counts down.
        var longest: [String] { (usual ?? 0) >= 1 ? ["loading, about 55 s left", "loading, longer than usual"] : ["loading"] }
    }
    var sign: Sign
    /// After the name.
    var word: String?
    var loads: Loads?
    /// The name is in the ink of a warning: another model has to be chosen.
    var warns = false
    /// In a sentence, for the pointer.
    var help = ""

    /// The word as it is at a moment.
    func said(at date: Date = Date()) -> String? { loads?.words(at: date) ?? word }
    /// How wide its words can get.
    @MainActor var width: CGFloat { (loads?.longest ?? [word].compactMap { $0 }).map(ChatMenuLabel.wide).max() ?? 0 }

    /// Of the selected project's model, or of a chat's.
    @MainActor static func of(_ state: PickerState, _ chat: OpenChat?) -> ModelWord {
        let target = chat?.engine ?? state.engine, name = target.name
        let facts = state.facts(under: chat), catalog = chat.map(state.catalog(of:)) ?? state.catalog
        let id = chat.map { $0.conversation?.model ?? $0.model } ?? state.chosen?.id ?? state.modelID
        switch facts.engine {
        case .waiting, .unknown:
            let starting = facts.short == "Starting…"
            return ModelWord(sign: .busy, word: starting ? "\(name) starts" : nil, help: starting ? "\(name) is starting" : "Asking \(name)…")
        case .trouble:
            // "Stopped" and "not answering" need the engine's name, and a key or an address is the same without it.
            let short = facts.words == facts.status ? facts.short.lowercased() : facts.words
            return ModelWord(sign: .trouble, word: short, warns: id.isEmpty, help: facts.help)
        case .running: break
        }
        if id.isEmpty { return ModelWord(sign: .trouble, warns: true, help: "Choose a model") }
        // It runs, and its list isn't here yet: nothing is said to be missing from it.
        if ![.ready, .empty].contains(catalog.state) { return ModelWord(sign: .busy, help: "Asking \(name)…") }
        guard let model = catalog.model(id) else {
            // A harness may have a name of its own for the model that answers in its chat.
            guard chat?.conversation?.running != true else { return ModelWord(sign: .unknown) }
            return ModelWord(sign: .trouble, warns: true, help: "\(id) is not on \(name) any more")
        }
        if let host = model.remote { return ModelWord(sign: .cloud, word: Model.elsewhere, warns: chat == nil && model.blocked, help: "Runs at \(host): every prompt, file and reply of a chat goes there") }
        // A chat that runs with a small window says that in its badge.
        if chat == nil, model.blocked { return ModelWord(sign: .trouble, warns: true, help: ProjectWord.tooSmall(model, for: state.harness) ?? model.reason) }
        if let host = NetEngine.elsewhere(target) { return ModelWord(sign: .away, word: "on another computer", help: "Runs at \(host): every prompt, file and reply of a chat goes there") }
        let about = state.explanation(model, on: target, in: catalog)
        if state.loading(model, on: target) { return ModelWord(sign: .busy, loads: state.loadTimes(model, on: target, in: catalog), help: about) }
        if state.unloading(model, on: target) { return ModelWord(sign: .busy, word: "unloading", help: about) }
        if model.loaded || model.served { return ModelWord(sign: .ready, help: model.served ? "Available" : about) }
        if !catalog.fits(model) { return ModelWord(sign: .trouble, warns: true, help: "\(id) is too large for this Mac’s memory. " + about) }
        return ModelWord(sign: .asleep, word: "not loaded", help: "The first message loads it" + (PickerState.usual(model, in: catalog).map { ", in " + $0 } ?? "") + ". " + about)
    }

    /// For VoiceOver, which has no use for a dot.
    var spoken: String { said() ?? (sign == .ready ? help == "Available" ? "available" : "in memory" : help) }
}

/// The sign itself.
struct ModelSignView: View {
    let sign: ModelWord.Sign
    var body: some View {
        Group {
            switch sign {
            case .ready: Circle().fill(.green).frame(width: 7, height: 7)
            case .asleep: Circle().strokeBorder(Color.primary.opacity(0.45), lineWidth: 1.3).frame(width: 7, height: 7)
            case .busy: ProgressView().controlSize(.mini).scaleEffect(0.85)
            case .cloud: Image(systemName: "cloud").font(.system(size: 11)).foregroundStyle(.primary)
            case .away: Image(systemName: "network").font(.system(size: 11)).foregroundStyle(.primary)
            case .trouble: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10.5)).foregroundStyle(ChatInk.warning)
            case .unknown: EmptyView()
            }
        }
        .frame(width: sign.width).accessibilityHidden(true)
    }
}
