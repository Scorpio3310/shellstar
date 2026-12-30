import Foundation

/// Which program serves the models. oMLX is the one a person who never chose gets.
enum EngineKind: String, CaseIterable, Sendable {
    case omlx, ollama, splash, endpoint
    static let standard = EngineKind.omlx
    /// What the app calls it wherever it speaks of the program that serves the models.
    var name: String {
        switch self {
        case .omlx: "oMLX"
        case .ollama: "Ollama"
        case .splash: "Splash"
        case .endpoint: "Custom Endpoint"
        }
    }
}

/// What an engine can tell or do beyond a list of models. Where one is missing, the window leaves out
/// the figure or the button that depends on it, as it does when oMLX does not answer.
struct EngineCapabilities: OptionSet, Sendable, Hashable {
    let rawValue: Int
    /// The context window and the memory of each model, before it is loaded.
    static let details = EngineCapabilities(rawValue: 1 << 0)
    /// Models can be loaded and unloaded on request.
    static let loadUnload = EngineCapabilities(rawValue: 1 << 1)
    /// What the loaded models take, and the limit set for them.
    static let memory = EngineCapabilities(rawValue: 1 << 2)
    /// How many requests it is answering, so that an unload can warn first.
    static let busy = EngineCapabilities(rawValue: 1 << 3)
    /// How fast a model writes at this moment.
    static let livePace = EngineCapabilities(rawValue: 1 << 4)
    /// A history of how fast each model has been.
    static let history = EngineCapabilities(rawValue: 1 << 5)
    /// How long a load usually takes.
    static let loadTiming = EngineCapabilities(rawValue: 1 << 6)
    /// The app can start its server.
    static let start = EngineCapabilities(rawValue: 1 << 7)
    /// Claude Code's tier models are set in the engine.
    static let tiers = EngineCapabilities(rawValue: 1 << 8)
}

/// One program that serves models on this Mac, as the window, the Terminal menu and the helper see it.
///
/// Every engine is driven through a command with the interface of oMLX's own `omlx-cli`: `start`,
/// `launch list`, and `launch <harness> --model <id> [options] [-- words]`. For oMLX that is `omlx-cli`
/// itself. For every other engine it is this app's helper, which sets the harness up for the engine
/// and then becomes it. The Terminal menu runs whichever it is told, and so a chat is started the same
/// way on every engine. A harness that oMLX has no integration for is started by the helper on oMLX too,
/// as `Launcher --run omlx`.
protocol Engine: Sendable {
    var kind: EngineKind { get }
    var name: String { get }
    var capabilities: EngineCapabilities { get }
    /// Where it is to be had.
    var source: URL { get }
    /// The command with `omlx-cli`'s interface.
    var runner: [String] { get }
    /// What tells this engine from another of the same kind: its address.
    var identity: String { get }
    /// Whether its program is on this Mac, where that can be told.
    func present() -> Bool
    func catalog(for tool: String) async -> Catalog
    /// Whether it answers at all, asked with more patience than the model list. See `ChatWatch`.
    func health() async -> Catalog.State
    func change(_ change: Catalog.Change, _ id: String) async -> Outcome
    /// Loads a model for a chat that is about to start, for as long as the engine keeps one it loads itself: not
    /// the person's Load, which keeps it until they unload it.
    func prepare(_ id: String) async -> Outcome
    /// Requests it is answering or holding. Nil when it does not say.
    func activity() async -> Int?
    /// Whether it has a model in memory, by any of the names it may go by. Nil when it doesn't say, or says it otherwise, as oMLX does.
    func holds(_ names: [String]) async -> Bool?
    /// How many requests it answers at once, for chats that take turns (see `ChatTurns`). Nil when it does not say.
    func places() async -> Int?
    /// How fast each model works at this moment. Nil when it does not say.
    func pace() async -> [String: Pace]?
    /// How fast each model has been over the last week, and over the last hours.
    func speeds() -> [String: Speed]
    func recent() -> [String: Speed]
    /// The port it listens on, so that the browser does not take it for a dev server.
    func port() -> Int?
    /// What the app's own recipes tell a harness of it. Nil when there is nothing to tell. oMLX's own launcher sets up
    /// the harnesses it has an integration for, and the recipes start only the others there.
    var target: Recipe.Target? { get }
    /// Whether it runs on this Mac. Only a custom endpoint can be on another computer.
    var local: Bool { get }
}

extension Engine {
    func has(_ capability: EngineCapabilities) -> Bool { capabilities.contains(capability) }
    var target: Recipe.Target? { nil }
    var local: Bool { true }
    func places() async -> Int? { nil }
    func holds(_ names: [String]) async -> Bool? { nil }
    func prepare(_ id: String) async -> Outcome { await change(.load, id) }
}

/// oMLX, through its own HTTP API and its own `omlx-cli`.
struct OMLXEngine: Engine {
    /// Where `omlx-cli` is.
    let cli: String
    /// The settings to go by in the place of oMLX's own: those of a chat's door (`EngineDoor`).
    var door: LocalSettings? = nil
    var kind: EngineKind { .omlx }
    var name: String { kind.name }
    var capabilities: EngineCapabilities { [.details, .loadUnload, .memory, .busy, .livePace, .history, .loadTiming, .start, .tiers] }
    var source: URL { URL(string: "https://github.com/jundot/omlx")! }
    var runner: [String] { [cli] }
    var identity: String { kind.rawValue }
    /// Where `omlx-cli` is looked for: `SHELLSTAR_OMLX_CLI`, then `OMLX_CLI` from the config, then inside the app.
    static func tool(_ store: Store) -> String {
        env["SHELLSTAR_OMLX_CLI"] ?? store.config["OMLX_CLI"] ?? "/Applications/oMLX.app/Contents/MacOS/omlx-cli"
    }
    func present() -> Bool { fm.isExecutableFile(atPath: cli) }
    private var settings: LocalSettings? { door ?? (try? LocalSettings.load()) }
    func catalog(for tool: String) async -> Catalog { await Catalog.fetch(tool, settings: settings) }
    func health() async -> Catalog.State { await Catalog.health() }
    func change(_ change: Catalog.Change, _ id: String) async -> Outcome { await Catalog.change(change, id) }
    func activity() async -> Int? { await Catalog.activity() }
    func pace() async -> [String: Pace]? { await Catalog.pace() }
    func speeds() -> [String: Speed] { Usage.speeds() }
    func recent() -> [String: Speed] { Usage.recent() }
    func port() -> Int? { settings?.port }
    /// For a harness that `omlx-cli` does not set up: oMLX's address and key, from its settings as `omlx-cli` reads
    /// them. Nil when those cannot be read. The harnesses it does set up never get here (see `EngineRun.refusal`).
    var target: Recipe.Target? {
        guard let settings else { return nil }
        return Recipe.Target(base: settings.address, name: name, key: settings.token)
    }
}

enum Engines {
    /// The engine of this kind, as the settings folder and the environment describe it.
    static func make(_ kind: EngineKind, store: Store) -> any Engine {
        switch kind {
        case .ollama: OllamaEngine.make(store: store)
        case .splash: SplashEngine.make(store: store)
        case .endpoint: EndpointEngine.make(store: store)
        case .omlx: OMLXEngine(cli: OMLXEngine.tool(store))
        }
    }
    /// This app's own program, which stands in for `omlx-cli` for every engine but oMLX. The checks and
    /// the Terminal menu's tests name another with `SHELLSTAR_HELPER`.
    static var helper: String {
        if let named = env["SHELLSTAR_HELPER"], named.hasPrefix("/") { return named }
        return Bundle.main.executablePath ?? CommandLine.arguments[0]
    }
}
