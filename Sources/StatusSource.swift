import Foundation

/// Where a figure of the status bar comes from on an engine, and with that where and when the bar has it. Settings › Status Bar, the
/// bar's own menu and the guide's table of the engines all go by this one answer.
enum StatusSource: Sendable {
    /// The harness says it, or the Mac: the same on every engine.
    case anywhere
    /// The engine says it: in the Chat view and in a terminal, and a speed at the moment it is made.
    case engine
    /// Shellstar counts it from the words as they come, which it sees in the Chat view alone. An estimate, marked with ≈.
    case counted
    /// Shellstar times it, in the Chat view alone: once a reply is over, and only where the harness says how many tokens it read.
    case timed
    /// Shellstar measures what the whole server takes on this Mac (`ServerMeter`).
    case measured
    /// The server is on another computer, where nobody can measure it: what its list says the model's weights are.
    case weights
    /// The same, and its list doesn't say that either. The bar leaves it out.
    case unknown
}

extension StatusItem.Kind {
    /// By what the engine can say and where it runs, never by its name.
    func source(on engine: any Engine) -> StatusSource {
        switch self {
        case .model, .effort, .context, .cpu, .gpu, .memory: .anywhere
        case .speed: engine.has(.livePace) ? .engine : .counted
        case .prefill: engine.has(.livePace) ? .engine : .timed
        case .modelMemory: engine.has(.memory) ? .engine : engine.local ? .measured : engine.has(.details) ? .weights : .unknown
        }
    }
    /// The engines that say it themselves, as a sentence lists them.
    var tellers: String { BrowserSettings.listed(Engines.known.filter { source(on: $0) == .engine }.map(\.called)) }

    /// The small line under the row in Settings: which engines say it, and what there is with the others, or with the one in use where
    /// that is one of them. Nil for what the bar has on every engine.
    func note(on engine: any Engine) -> String? {
        let source = source(on: engine), others = source == .engine ? "others" : engine.called
        switch (self, source) {
        case (.speed, _): return "From \(tellers). With \(others) an estimate, in the Chat view only."
        case (.prefill, _): return "From \(tellers). With \(others) after a reply at most, in the Chat view only."
        case (_, .weights): return "The size of its weights, as \(engine.called) is on another computer."
        case (_, .unknown): return "Not known, as \(engine.called) is on another computer."
        default: return nil
        }
    }
    /// The second line of its switch in the bar's own menu, where the chat's engine doesn't say it.
    func remark(on engine: any Engine, terminal: Bool) -> String? {
        switch source(on: engine) {
        case .anywhere, .engine, .measured: nil
        case .counted: terminal ? "Not from \(engine.called)" : "An estimate with \(engine.called)"
        case .timed: terminal ? "Not from \(engine.called)" : "After a reply at most with \(engine.called)"
        case .weights: "The size of its weights"
        case .unknown: "Not known on another computer"
        }
    }
}

extension Engine {
    /// Its name within a sentence. A custom endpoint goes by the server it was found to be.
    var called: String {
        guard let endpoint = self as? EndpointEngine else { return name }
        return endpoint.settings.preset == .generic ? "your server" : endpoint.settings.preset.name
    }
}

extension Engines {
    /// One of each engine the app knows, for what it can say. None of them is asked anything.
    static let known: [any Engine] = {
        let all = EngineKind.allCases.flatMap { kind -> [any Engine] in
            switch kind {
            case .omlx: [OMLXEngine(cli: "")]
            case .ollama: [OllamaEngine(base: OllamaEngine.address([:]), helper: "", folder: fm.temporaryDirectory)]
            case .splash: [SplashEngine(folder: SplashSite.none.folder, helper: "", given: SplashSite.none)]
            // A server that wasn't recognized comes last.
            case .endpoint: (EndpointPreset.allCases.filter { $0 != .generic } + [.generic])
                .map { EndpointEngine(settings: EndpointSettings(url: "", preset: $0), key: "", helper: "", live: EndpointLive()) }
            }
        }
        // One that the app starts itself and also finds behind an address counts once.
        var seen = Set<String>()
        return all.filter { seen.insert($0.called).inserted }
    }()
}

extension PickerState {
    /// The engine that the bar is about now: the shown chat's, else that of the project in the window.
    var barEngine: any Engine { terminals.shown?.engine ?? engine }
}
