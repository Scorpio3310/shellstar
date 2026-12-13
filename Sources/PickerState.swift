import SwiftUI
import AppKit

enum Screen { case projects, models, chats, preferences }

@MainActor
final class PickerState: ObservableObject {
    let store: Store
    private let handoff: @MainActor ([String]) throws -> Void
    private let chatSource: @Sendable (String) -> [Chat]
    init(store: Store = Store(), handoff: @escaping @MainActor ([String]) throws -> Void = { args in
        try Terminal.open(args)
        NSApp.terminate(nil)
    }, chats: @escaping @Sendable (String) -> [Chat] = { Sessions.list(for: $0) }) {
        self.store = store
        self.handoff = handoff
        chatSource = chats
    }
    @Published var projects: [Project] = []
    @Published var saved: [String:String] = [:]
    @Published var catalog = Catalog(state: .checking)
    @Published var path = "" {
        didSet { if path != oldValue { loadChats() } }
    }
    @Published var chats: [Chat] = []
    @Published var highlightedChat = ""
    @Published var chatSearch = "" {
        didSet { if chatSearch != oldValue && screen == .chats { filterChanged() } }
    }
    @Published var chatSearching = false
    @Published var highlightedModel = ""
    @Published var screen = Screen.projects
    @Published var terminal = false
    @Published private(set) var appearance = Appearance.current
    var onAppearanceChange: ((Appearance) -> Void)?
    @Published var notice = ""
    @Published var search = "" {
        didSet { if search != oldValue && screen == .projects { filterChanged() } }
    }
    @Published var searching = false
    @Published var modelSearch = "" {
        didSet { if modelSearch != oldValue && screen == .models { filterChanged() } }
    }
    @Published var modelSearching = false
    @Published var tool = "claude"
    @Published var fallback = ""
    @Published var starting = false
    private var requestedMode: String?
    private var requestedChat: String?
    private var chatsPath = ""
    private var loading: Task<Void, Never>?
    var pendingLaunch: Bool { requestedMode != nil }
    private var pendingPath: String?
    private var retrieving = false
    private var staged: Project?
    private var removed: (Project, Int)?

    var selected: Project? { projects.first { $0.path == path } }
    var modelID: String { saved[path] ?? fallback }
    var chosen: Model? { catalog.model(modelID) }
    var filter: String { search.trimmingCharacters(in: .whitespaces) }
    var matches: [Project] {
        projects.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter)
            || shortened($0.path).localizedCaseInsensitiveContains(filter) }
    }
    var options: [Model] {
        let query = modelSearch.trimmingCharacters(in: .whitespaces)
        return catalog.models.filter { query.isEmpty || $0.id.localizedCaseInsensitiveContains(query)
            || $0.alias.localizedCaseInsensitiveContains(query) }
    }
    var chatOptions: [Chat] {
        let query = chatSearch.trimmingCharacters(in: .whitespaces)
        return chats.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
            || $0.model.localizedCaseInsensitiveContains(query) || $0.branch.localizedCaseInsensitiveContains(query) }
    }
    /// A chat that has outgrown the selected model has to be compacted before it can continue.
    func oversized(_ chat: Chat) -> Bool {
        guard let limit = chosen?.limit else { return false }
        return chat.tokens > limit
    }
    func begin() {
        terminal = store.terminal
        reload()
        Task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(nanoseconds: catalog.state == .loading || starting ? 1_500_000_000 : 6_000_000_000)
            }
        }
    }
    func reload() {
        do {
            projects = try store.projects()
            if let staged, !projects.contains(where: { $0.path == staged.path }) { projects.insert(staged, at: 0) }
            saved = try store.assignments()
            tool = store.tool
            fallback = store.config["MODEL"] ?? ""
            if selected == nil { path = matches.first?.path ?? "" }
        } catch { notice = "Could not read project history or model preferences." }
        loadChats()
    }
    /// Transcripts can be large, so read them away from the main thread.
    func loadChats() {
        loading?.cancel()
        let target = path, source = chatSource
        if chatsPath != target { chats = []; chatsPath = target }
        guard tool == "claude", !target.isEmpty else { chats = []; return }
        loading = Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { source(target) }.value
            guard let self, !Task.isCancelled, self.path == target else { return }
            if self.chats != found { self.chats = found }
            if self.screen == .chats && !self.chatOptions.contains(where: { $0.id == self.highlightedChat }) {
                self.highlightedChat = self.chatOptions.first?.id ?? ""
            }
        }
    }
    func refresh() async {
        guard !retrieving else { return }
        retrieving = true
        let result = await Catalog.fetch(tool)
        retrieving = false
        if result.state == .ready && notice == catalog.message { notice = "" }
        catalog = result
        if let dropped = pendingPath, dropped == path, result.state == .ready {
            pendingPath = nil
            launch("new")
        }
        if screen == .models && !options.contains(where: { $0.id == highlightedModel && !$0.blocked }) {
            highlightedModel = options.first(where: { !$0.blocked })?.id ?? ""
        }
    }
    func show(_ next: Screen) {
        if [.models, .chats].contains(next) && selected == nil { chooseFolder(); return }
        notice = ""
        searching = false
        modelSearching = false
        modelSearch = ""
        chatSearching = false
        chatSearch = ""
        requestedMode = nil
        requestedChat = nil
        pendingPath = nil
        screen = next
        if next == .chats { highlightedChat = chats.first?.id ?? "" }
        if next == .models {
            if let chosen, !chosen.blocked { highlightedModel = chosen.id }
            else { highlightedModel = options.first(where: { !$0.blocked })?.id ?? "" }
        }
    }
    func select(_ project: Project) {
        if screen != .projects { show(.projects) }
        path = project.path
        notice = ""
        pendingPath = nil
        searching = false
    }
    func choose(_ path: String, launch: Bool = false) {
        guard printable(path), folder(path) else { notice = LauncherError.missing.rawValue; return }
        show(.projects)
        search = ""
        staged = Project(path: path)
        reload()
        self.path = path
        if launch {
            if catalog.state == .ready { self.launch("new") }
            else if [.loading,.checking].contains(catalog.state) { pendingPath = path }
        }
    }
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose Project"
        panel.directoryURL = homeURL.appendingPathComponent("Sites")
        if panel.runModal() == .OK, let url = panel.url { choose(url.path) }
    }
    func setMode(_ next: Bool) {
        do { try store.setTerminal(next); terminal = next; notice = "" }
        catch { notice = "Could not save your preference." }
    }
    func setAppearance(_ style: Appearance) {
        appearance = style
        UserDefaults.standard.set(style.rawValue, forKey: Appearance.key)
        onAppearanceChange?(style)
    }
    func edit(_ project: Project, remove: Bool) {
        do {
            let index = projects.filter(\.pinned).firstIndex(of: project) ?? -1
            try store.edit(project.path, operation: remove ? "remove" : "toggle")
            if remove {
                if staged?.path == project.path { staged = nil }
                self.removed = (project,index)
                notice = "Removed from history. Press U to undo."
            } else { path = project.path; notice = "" }
            reload()
        } catch { notice = "Could not update project history." }
    }
    func undo() {
        guard let (project,index) = removed else { return }
        do {
            try store.edit(project.path, operation: "restore", restore: (project.time,index))
            removed = nil
            notice = ""
            path = project.path
            reload()
        } catch { notice = "Could not restore project." }
    }
    func pickModel(_ id: String) {
        guard let model = catalog.models.first(where: { $0.id == id }), !model.blocked else { return }
        assign(model)
    }
    private func assign(_ model: Model) {
        guard !model.blocked, selected != nil else { notice = model.reason; return }
        do {
            try store.assign(path, model: model.id)
            saved[path] = model.id
            let mode = requestedMode, chat = requestedChat
            show(.projects)
            if let mode { launch(mode, chat: chat) }
        } catch { notice = "Could not save this model." }
    }
    func resume(_ chat: Chat) {
        // The list may still belong to the project that was selected a moment ago.
        guard chatsPath == path, chats.contains(chat) else { return }
        if screen != .projects { show(.projects) }
        launch("resume", chat: chat.id)
    }
    /// `chat` resumes that session. Without it, "resume" opens Claude Code's own picker.
    func launch(_ mode: String, chat: String? = nil) {
        guard let project = selected else { chooseFolder(); return }
        guard folder(project.path) else { notice = LauncherError.missing.rawValue; return }
        guard catalog.state == .ready else { notice = catalog.message; Task { await refresh() }; return }
        guard let model = chosen, !model.blocked else {
            let missing = !modelID.isEmpty
            show(.models)
            requestedMode = mode
            requestedChat = chat
            notice = missing ? "Saved model unavailable. Choose another to launch." : "Choose a model to launch this project."
            return
        }
        do {
            if let chat, UUID(uuidString: chat) == nil { throw LauncherError.invalid }
            try handoff(["--native", mode, project.path, model.id] + (chat.map { [$0] } ?? []))
        } catch { notice = error.localizedDescription }
    }
    func openTerminal() {
        do { try handoff([]) }
        catch { notice = error.localizedDescription }
    }
    func startServer() {
        guard !starting else { return }
        starting = true
        let process = Process()
        let cli = env["OCL_OMLX_CLI"] ?? store.config["OMLX_CLI"] ?? "/Applications/oMLX.app/Contents/MacOS/omlx-cli"
        process.executableURL = URL(fileURLWithPath: cli)
        process.arguments = ["start"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] task in
            Task { @MainActor in
                guard let self else { return }
                self.starting = false
                await self.refresh()
                if task.terminationStatus != 0 && self.catalog.state == .offline { self.notice = "Start oMLX in Applications, then retry." }
            }
        }
        do { try process.run() }
        catch { starting = false; notice = "Open oMLX in Applications." }
    }
    private func filterChanged() {
        if screen == .models { highlightedModel = options.first(where: { !$0.blocked })?.id ?? "" }
        else if screen == .chats { highlightedChat = chatOptions.first?.id ?? "" }
        else if screen == .projects && !matches.contains(where: { $0.path == path }) { path = matches.first?.path ?? "" }
    }
    func move(_ step: Int) {
        let ids: [String], current: String
        switch screen {
        case .models: ids = options.filter { !$0.blocked }.map(\.id); current = highlightedModel
        case .chats: ids = chatOptions.map(\.id); current = highlightedChat
        default: ids = matches.map(\.path); current = path
        }
        guard !ids.isEmpty else { return }
        let i = ((ids.firstIndex(of: current) ?? 0) + step + ids.count) % ids.count
        switch screen {
        case .models: highlightedModel = ids[i]
        case .chats: highlightedChat = ids[i]
        default: path = ids[i]; pendingPath = nil
        }
    }
    func key(_ event: NSEvent) -> Bool {
        let key = event.charactersIgnoringModifiers?.lowercased()
        let typing = event.window?.firstResponder is NSTextView
        let inSearch = (screen == .models ? modelSearching : screen == .chats ? chatSearching : searching) || typing
        if event.modifierFlags.contains(.command) {
            switch key {
            case "," where screen == .projects: show(.preferences)
            case "f" where screen == .models: modelSearching = true
            case "f" where screen == .chats: chatSearching = true
            case "f" where screen == .projects: searching = true
            case "o" where screen == .projects: chooseFolder()
            case "r" where screen == .projects: reload(); Task { await refresh() }
            case "w":
                if screen == .projects { NSApp.terminate(nil) } else { show(.projects) }
            default: return false
            }
            return true
        }
        if event.keyCode == 53 {
            if screen == .models && (inSearch || !modelSearch.isEmpty) {
                modelSearching = false; modelSearch = ""
            } else if screen == .chats && (inSearch || !chatSearch.isEmpty) {
                chatSearching = false; chatSearch = ""
            } else if screen == .projects && (inSearch || !search.isEmpty) {
                searching = false; search = ""
            } else if screen != .projects { show(.projects) }
            else { NSApp.terminate(nil) }
            return true
        }
        if screen == .preferences { return false }
        switch event.keyCode {
        case 125: move(1); return true
        case 126: move(-1); return true
        case 36,76:
            if screen == .models {
                if let item = options.first(where: { $0.id == highlightedModel }) { assign(item) }
            } else if screen == .chats {
                if let chat = chatOptions.first(where: { $0.id == highlightedChat }) { resume(chat) }
            } else if !matches.isEmpty || search.isEmpty { launch("new") }
            return true
        default: break
        }
        guard !inSearch, event.modifierFlags.intersection([.option, .control]).isEmpty else { return false }
        if key == "/" {
            if screen == .models { modelSearching = true }
            else if screen == .chats { chatSearching = true }
            else { searching = true }
            return true
        }
        // Chats have no number shortcuts: a stray digit must not reopen an old conversation.
        if screen != .chats, let key, let n = Int(key), (1...9).contains(n) {
            if screen == .projects && n <= matches.count { select(matches[n-1]); launch("new") }
            if screen == .models && n <= options.count { assign(options[n-1]) }
            return true
        }
        guard screen == .projects else { return false }
        switch key {
        case "m": show(.models)
        case "c" where tool == "claude": launch("continue")
        case "r" where tool == "claude": show(.chats)
        case "n": chooseFolder()
        case "f": if let project = selected { edit(project, remove: false) }
        case "u": undo()
        case "o": if let project = selected { NSWorkspace.shared.open(URL(fileURLWithPath: project.path)) }
        case ",": show(.preferences)
        default: return false
        }
        return true
    }
}
