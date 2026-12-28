import SwiftUI

/// One thing a chat needs before it can start, and what there is of it. The window lists them
/// where a project would be, until a folder is chosen: that is all a first start has to show.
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
            case EngineKind.ollama.name: "Ollama lists no chat model. Download one in its app, or with “ollama pull” and its name in Terminal.\(enough)"
            case EngineKind.endpoint.name: "The endpoint's server lists no chat model. Load one there, and it shows up here.\(enough)"
            default: "\(engine) lists no chat model. Download one in \(engine).\(enough)"
            }
        case .ready:
            guard let floor, !models.isEmpty, models.allSatisfy(\.blocked) else { return "" }
            let most = models.compactMap(\.limit).max().map { ", and the longest here is \(Catalog.size($0))" } ?? ""
            let raise = switch engine {
            case EngineKind.ollama.name: "Download a model with more"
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
}

/// The way to a first model, or to one that fits.
struct ModelSourceButton: View {
    let engine: any Engine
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
        case .endpoint: EmptyView()
        }
    }
}

extension PickerState {
    /// The engine is oMLX, which is not on this Mac, and Ollama is.
    var lacksOnlyOMLX: Bool { engine.kind == .omlx && absent && ollamaThere && [.offline, .invalid].contains(catalog.state) }
}

/// What the welcome screen says about notifications: the app's own switch and macOS's leave together. Nil where
/// the app cannot tell, as in the checks.
struct NotificationStatus: Equatable {
    enum Remedy: Equatable { case none, allow, systemSettings, turnOn }
    /// What there is, in a word or two. Empty where the button says it all.
    let text: String
    let on: Bool
    let remedy: Remedy

    static func of(_ leave: PickerState.NotificationLeave, appOn: Bool) -> NotificationStatus? {
        switch (leave, appOn) {
        case (.unknown, _): nil
        // Turned off in Settings › Chats: the person's own choice, which one click undoes.
        case (_, false): NotificationStatus(text: "Off", on: false, remedy: .turnOn)
        case (.allowed, true): NotificationStatus(text: "On", on: true, remedy: .none)
        case (.notAsked, true): NotificationStatus(text: "", on: false, remedy: .allow)
        case (.denied, true): NotificationStatus(text: "Off in System Settings", on: false, remedy: .systemSettings)
        }
    }
}

/// The detail area while no project is chosen. On a first start it says what a chat needs and what
/// of it is there, so that whatever is missing is seen before a chat fails to start.
struct GetStarted: View {
    let state: PickerState
    /// The room for a row's symbol.
    static let icons: CGFloat = 18

    var body: some View {
        Form {
            Section {
                engineChoice
                ForEach(state.requirements) { item in
                    // With a harness to choose from, the row is the choice of the one a project starts with.
                    if item.kind == .harness, item.met || item.remedy == .install && state.harnesses.contains(where: \.usable) {
                        harnessChoice
                    } else if case .reveal(let found) = item.remedy {
                        // The same rows as in a project's details: each file, what it sets, and a way to it.
                        ForEach(found) { ClaudeOverrideRow(state: state, item: $0) }
                    } else {
                        row(item)
                    }
                }
                // Why there is no model to use, and what to do about it: a first one that fits this Mac, else the sentence for that.
                if let said = state.firstModel {
                    FirstModelRow(state: state, said: said)
                } else if state.catalog.state == .empty, state.catalog.issue.isEmpty {
                    // In the lines of a suggestion: the row above has the warning, and nothing moves when one takes its place.
                    let need = FirstModel.lines(state.catalog.need)
                    Self.titled(need.first, need.second, "info.circle").accessibilityElement(children: .combine)
                } else if state.requirements.contains(where: { $0.kind == .models && !$0.met }) { TierIssue(text: state.catalog.need) }
                // Neither engine is there: what one is, and that either will do.
                if state.engine.kind == .omlx, !state.ollamaThere, state.requirements.contains(where: { $0.remedy == .download }) {
                    Label {
                        Text("An engine runs the models on this Mac. Install oMLX, or [Ollama](https://ollama.com), and this page goes on by itself.")
                    } icon: { Image(systemName: "info.circle") }
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                identity
            } footer: {
                VStack(spacing: 8) {
                    Text("Each project keeps its own engine, harness and model. You can change them at any time.")
                        .frame(maxWidth: .infinity, alignment: .center)
                    if compares {
                        HStack(spacing: 4) {
                            Text("Not sure which harness suits your model?")
                            Button("Compare Harnesses…") { state.openBenchmark() }
                                .buttonStyle(.link).controlSize(.small)
                                .help("Opens the Harness Benchmark, which gives each harness the same tasks on your model")
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                    Feedback(state: state)
                }
            }
            // On a first start, what the app does while you work, each with its choice: before the first chat asks.
            if state.projects.isEmpty {
                Section {
                    if let status = NotificationStatus.of(state.notificationLeave, appOn: state.notifications) {
                        notificationsRow(status)
                    }
                    updatesRow
                }
            }
        }
        .formStyle(.grouped)
        .labelReservedIconWidth(GetStarted.icons)
        .safeAreaBar(edge: .bottom) {
            HStack {
                Text(LooseChats.need(state.requirements) ?? "Or drop a folder on this window.").foregroundStyle(.secondary)
                Spacer()
                Button(CheckSetupWindow.menuTitle) { state.openCheckSetup(nil, nil, nil) }
                    .help("Checks the engine, the model, the harnesses and this Mac (⇧⌘K)")
                JustChatButton(state: state)
                Button("Open Folder…") { state.chooseFolder() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .help("Choose the folder of your first project (N)")
            }
            .controlSize(.large).padding(.horizontal, 20).padding(.bottom, 20).padding(.top, 8)
        }
    }

    private var identity: some View {
        VStack(spacing: 5) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().interpolation(.high).scaledToFit()
                .frame(width: 92, height: 92).accessibilityHidden(true)
            Text(state.projects.isEmpty ? "Welcome to \(appName)" : "Open a Project")
                .font(.title.bold()).foregroundStyle(.primary)
            // What a harness is, once: the word is everywhere after this.
            Text("A coding harness, such as Claude Code, lets a model work on your files. Choose a folder, and it starts on a model that "
                 + (state.engine.kind == .endpoint ? "your endpoint serves."
                    // oMLX, the engine of everyone who chooses none, is named first, and the others it can be.
                    : state.engine.kind == .omlx ? "oMLX, Ollama or another local server runs."
                    : "\(state.engine.name) runs on this Mac."))
                .font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.bottom, 14)
        .textCase(nil)
    }

    private func row(_ item: Requirement) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                Image(systemName: item.met ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(item.met ? .green : .orange).accessibilityHidden(true)
                // Whole, on two lines where one has no room: it says what to do.
                Text(item.text).lineLimit(nil).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true).layoutPriority(1)
                switch item.remedy {
                case .none: EmptyView()
                case .start:
                    Button("Start \(state.engine.name)") { state.startServer() }
                        .help("Starts the \(state.engine.name) server, as its own app does")
                case .download where state.lacksOnlyOMLX:
                    // Ollama is there already: one click, and nothing to download.
                    Button("Use Ollama") { state.setDefaultEngine(.ollama) }
                        .help("Ollama is on this Mac. New projects run on it, as the Engine row above then says.")
                case .model: ModelSourceButton(engine: state.engine)
                case .download:
                    Link("Get \(state.engine.name)", destination: state.engine.source)
                        .help("Opens \(state.engine.name)'s page in your browser. It serves the models\(state.engine.kind == .omlx ? " and sets up each harness" : "").")
                case .install: installMenu
                case .configure:
                    Button("Settings…") { state.openSettings(pane: .engine) }
                        .help("Opens Settings › Engine, where the endpoint's address and key are")
                case .reveal: EmptyView()
                }
            }
        } label: {
            Label(item.title, systemImage: item.symbol)
        }
        .accessibilityValue(item.text + (item.met ? "" : ", needs attention"))
    }

    /// Two harnesses or more and a model to give them: the benchmark can say which does best on it.
    private var compares: Bool {
        state.harnesses.filter(\.usable).count > 1 && state.requirements.contains { $0.kind == .models && $0.met }
    }

    /// A row with a line under its title, as in Settings.
    static func titled(_ title: String, _ detail: String, _ symbol: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fixedSize(horizontal: false, vertical: true)
                Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: symbol)
        }
    }

    /// Whether a chat that waits, finishes or stops can say so while you are elsewhere, and how to let it.
    private func notificationsRow(_ status: NotificationStatus) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                if status.on {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
                }
                if !status.text.isEmpty { Text(status.text) }
                switch status.remedy {
                case .none: EmptyView()
                case .allow:
                    Button("Allow…") { state.askNotifications() }
                        .help("macOS asks whether \(appName) may show notifications")
                case .systemSettings:
                    Button("Open System Settings…") { state.openNotificationSettings() }
                        .help("Notifications for \(appName) are off in System Settings › Notifications")
                case .turnOn:
                    Button("Turn On") { state.setNotifications(true) }
                        .help("Turns on Settings › Chats › Notify When a Chat Is Waiting")
                }
            }
        } label: {
            Self.titled("Notifications", "When a chat waits for you, finishes or stops while you are elsewhere.", "bell")
        }
        .accessibilityValue(status.on ? "On" : status.remedy == .allow ? "Not allowed yet" : status.text)
    }

    /// The app's own updates: the same switch as in Settings › About, shown before GitHub is first asked.
    private var updatesRow: some View {
        LabeledContent {
            Toggle("Check for Updates Automatically", isOn: Binding(get: { state.updates.automatic }, set: state.setAutomaticUpdates))
                .labelsHidden().toggleStyle(.switch)
        } label: {
            Self.titled("Check for Updates Automatically", "Once a day, asks GitHub if a newer \(appName) is out.", "arrow.down.circle")
        }
        .help("Once a day, asks GitHub whether a newer version of \(appName) has been released. The request names the repository and \(appName)'s version, and nothing else. Nothing is installed until you choose Install and Relaunch.")
    }

    /// The engine new projects run on. The checks below are that engine's.
    private var engineChoice: some View {
        Picker(selection: Binding(get: { state.defaultEngine }, set: state.setDefaultEngine)) {
            ForEach(EngineKind.allCases, id: \.self) { Text(state.engineTitle($0)).tag($0) }
        } label: {
            Label("Engine", systemImage: "square.stack.3d.up")
        }
        .pickerStyle(.menu)
        .help("What runs the models of a new project. Each project can use another.")
    }

    /// The harness a project starts with, among those that are installed.
    private var harnessChoice: some View {
        let all = state.harnesses, standard = state.harness(state.fallbackTool)
        return Picker(selection: Binding(get: { state.fallbackTool }, set: state.setDefaultHarness)) {
            ForEach(all.filter(\.usable)) { Text($0.name).tag($0.id) }
            if !standard.usable {
                Text(standard.name + (standard.unavailable.isEmpty ? " (not installed)" : " (not available)")).tag(standard.id)
            }
            let missing = all.filter { !$0.installed && $0.unavailable.isEmpty && $0.id != standard.id }
            if !missing.isEmpty {
                Divider()
                Section("Not Installed") {
                    ForEach(missing) { harness in
                        Button(harness.name + "…") { state.showInstall(harness) }
                    }
                }
            }
            HarnessesUnavailable(state: state, except: standard.id)
        } label: {
            Label("Harness", systemImage: "terminal")
        }
        .pickerStyle(.menu)
        .lineLimit(1).truncationMode(.middle)
        .help("What a new project starts with. Each project can use another.")
    }

    /// With no harness at all, how each one is installed.
    private var installMenu: some View {
        Menu("How to Install") {
            ForEach(state.harnesses) { harness in
                Button(harness.name + "…") { state.showInstall(harness) }
            }
        }
        .fixedSize()
        .help("Shows the command that installs a harness. \(state.engine.kind == .omlx ? "oMLX finds" : "\(appName) finds") it once it is on your PATH.")
    }
}
