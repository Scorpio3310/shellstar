import SwiftUI

/// One thing a chat needs before it can start, and what there is of it.
struct Requirement: Identifiable, Equatable {
    enum Kind: String, CaseIterable { case server, harness, models, settings }
    /// What the window can offer when it is missing. `reveal`: Claude Code's settings files that send chats
    /// elsewhere, each with a way to it.
    /// `configure`: Settings › Engine, where the custom endpoint's address and key are.
    /// `model`: where the engine's models are to be had (`ModelSource`).
    enum Remedy: Equatable { case none, start, download, install, configure, model, reveal([ClaudeOverride]) }
    let kind: Kind
    var id: Kind { kind }
    /// What there is of it, in a few words.
    let text: String
    let met: Bool
    var remedy = Remedy.none
    /// The engine's name, for the row that is about it.
    var engine = EngineKind.standard.name

    var title: String {
        switch kind {
        case .server: engine
        case .harness: "Harness"
        case .models: "Models"
        case .settings: "Claude Code Settings"
        }
    }
    var symbol: String {
        switch kind {
        case .server: "server.rack"
        case .harness: "terminal"
        case .models: "cube"
        case .settings: "doc.badge.gearshape"
        }
    }
    /// `listed` is what the engine found of the harnesses, nil until it has said. `standard` is the one a
    /// project starts with. `absent` says that the engine's own tool is not where it is looked for. `overrides` are
    /// Claude Code's settings files that send its chats elsewhere: a fourth check, only when there are any.
    /// `startable`: the app can start the engine's server.
    static func list(catalog: Catalog, starting: Bool = false, absent: Bool = false, listed: [Harness]?,
                     standard: Harness, overrides: [ClaudeOverride] = [], startable: Bool = true) -> [Requirement] {
        var server: Requirement
        let engine = catalog.engine
        switch catalog.state {
        case .ready, .empty, .loading:
            server = Requirement(kind: .server, text: "Running", met: true)
        case .offline where starting, .checking where starting:
            server = Requirement(kind: .server, text: "Starting…", met: false)
        case .checking:
            server = Requirement(kind: .server, text: "Checking…", met: false)
        // Something else that listens at the port answers in words that aren't the engine's.
        case .offline, .invalid where absent:
            server = absent ? Requirement(kind: .server, text: "Not installed", met: false, remedy: .download)
                // A server of the person's own is not the app's to start: its address may be wrong too, and is in Settings.
                : Requirement(kind: .server, text: engine == EngineKind.endpoint.name ? "Does not answer" : "Not running", met: false,
                              remedy: engine == EngineKind.endpoint.name ? .configure : startable ? .start : .none)
        case .timeout, .auth, .invalid, .localOnly:
            server = Requirement(kind: .server, text: catalog.message, met: false,
                                 remedy: engine == EngineKind.endpoint.name ? .configure : .none)
        }
        server.engine = engine

        let harness: Requirement
        if let listed {
            let installed = listed.filter(\.usable)
            if let own = listed.first(where: { $0.id == standard.id }), !own.unavailable.isEmpty {
                // The engine cannot start the harness new projects start with: another has to be chosen.
                harness = Requirement(kind: .harness, text: "\(standard.name) can't run on \(engine)", met: false,
                                      remedy: installed.isEmpty ? .none : .install)
            } else if installed.isEmpty {
                harness = Requirement(kind: .harness, text: "None installed", met: false, remedy: .install)
            } else if installed.contains(where: { $0.id == standard.id }) {
                harness = Requirement(kind: .harness, text: installed.count == 1 ? standard.name
                                      : "\(standard.name) and \(installed.count - 1) more", met: true)
            } else {
                harness = Requirement(kind: .harness, text: "\(standard.name) is not installed", met: false, remedy: .install)
            }
        } else {
            // The engine has not said, and it is the engine's launcher that finds them.
            harness = absent ? Requirement(kind: .harness, text: "Needs \(engine)", met: false)
                : Requirement(kind: .harness, text: standard.name, met: true)
        }

        let models: Requirement
        switch catalog.state {
        case .ready:
            let usable = catalog.models.filter { !$0.blocked }, loaded = usable.filter(\.loaded).count
            models = Requirement(kind: .models, text: usable.isEmpty ? "None that fit"
                                 : "\(usable.count) available" + (loaded > 0 ? " · \(loaded) loaded" : ""), met: !usable.isEmpty,
                                 remedy: usable.isEmpty && catalog.lacksModel ? .model : .none)
        case .empty:
            models = Requirement(kind: .models, text: "None yet", met: false, remedy: .model)
        default:
            models = Requirement(kind: .models, text: "Waiting for \(engine)", met: false)
        }
        guard standard.id == Harness.standard, let first = overrides.first else { return [server, harness, models] }
        let settings = Requirement(kind: .settings, text: first.line, met: false, remedy: .reveal(overrides))
        return [server, harness, models, settings]
    }
}

extension Catalog {
    /// Why there is no model to chat with and what to do about it, in a sentence or two, wherever a model is chosen.
    /// Empty while there is one, and while the engine does not answer, which its own row says.
    var need: String {
        // What the engine's own answer explains goes first, such as one tier model that is too small for all.
        if !issue.isEmpty { return issue }
        let harness = Harness.named(tool), floor = harness.minimum.map(Catalog.size)
        switch state {
        case .empty:
            let enough = floor.map { " \(harness.name) needs one with a context window of \($0) or more." } ?? ""
            return switch engine {
            case EngineKind.ollama.name: "Ollama lists no chat model. Download one in its app, or with “ollama pull” and its name in the Terminal app.\(enough)"
            case EngineKind.splash.name: "Splash has no model on this Mac yet. “splash serve --model” with a model's name downloads one in the Terminal app and starts it.\(enough)"
            case EngineKind.endpoint.name: "The endpoint's server lists no chat model. Load one there, and it shows up here.\(enough)"
            default: "\(engine) lists no chat model. Download one in \(engine).\(enough)"
            }
        case .ready:
            guard let floor, !models.isEmpty, models.allSatisfy(\.blocked) else { return "" }
            let most = models.compactMap(\.limit).max().map { ", and the longest here is \(Catalog.size($0))" } ?? ""
            let raise = switch engine {
            case EngineKind.ollama.name: "Download a model with more"
            // Splash gives a model as much as this Mac's memory holds.
            case EngineKind.splash.name: "Choose a smaller model, which leaves more memory for it"
            case EngineKind.endpoint.name: "Start the server with a longer one"
            default: "Download a model with more, raise the window in \(engine)'s settings"
            }
            return "\(harness.name) needs a context window of \(floor)\(most). \(raise), or choose another harness."
        default: return ""
        }
    }
    /// Whether another model would help: there is none, or all are too small in themselves. Ollama's window, and a
    /// server that does not say its own, are the same for every model.
    var lacksModel: Bool { state == .empty || state == .ready && models.allSatisfy(\.blocked) && (issue.isEmpty || engine == EngineKind.omlx.name) }
}

/// Where an engine's models are to be had: its own app where it has one, else its page of models.
enum ModelSource {
    /// oMLX's app, found from its tool, which is inside it. Nil when `OMLX_CLI` names one that is in no app.
    static func app(_ engine: any Engine) -> URL? {
        guard engine.kind == .omlx, let tool = engine.runner.first else { return nil }
        var url = URL(fileURLWithPath: tool)
        while url.path != "/" {
            if url.pathExtension == "app" { return fm.fileExists(atPath: url.path) ? url : nil }
            url.deleteLastPathComponent()
        }
        return nil
    }
    /// Ollama's list of models, each with the command that downloads it.
    static let ollama = URL(string: "https://ollama.com/search")!
    /// Splash's own, with what each needs of a Mac.
    static let splash = URL(string: "https://github.com/incoai/splash#models")!
}

/// The way to a first model, or to one that fits.
struct ModelSourceButton: View {
    let engine: any Engine
    /// Opens the sheet of models for Splash, where the installed one can fetch them.
    var gets: (() -> Void)?
    var body: some View {
        switch engine.kind {
        case .omlx:
            if let app = ModelSource.app(engine) {
                Button("Open oMLX") { NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration()) }
                    .help("Opens oMLX, where models are downloaded and set up")
            }
        case .ollama:
            Link("Browse Models", destination: ModelSource.ollama)
                .help("Opens Ollama's list of models in your browser, each with the command that downloads it")
        case .splash:
            if let gets { Button("Get a Model…", action: gets).help("What Splash suggests for this Mac, with the size of each") } else {
            Link("How to Get One", destination: ModelSource.splash)
                .help("Opens Splash's list of models in your browser, each with the name that its command takes")
            }
        case .endpoint: EmptyView()
        }
    }
}

extension PickerState {
    /// The engine is oMLX, which is not on this Mac, and another one is.
    var lacksOnlyOMLX: Bool { page.lacksOnlyOMLX }
}
