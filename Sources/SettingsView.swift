import SwiftUI
import AppKit

/// Which pane the Settings window shows, and what its search field holds. The pane is kept between starts.
@MainActor @Observable
final class SettingsNavigation {
    static let key = "settingsPane"
    var pane: SettingsPane {
        didSet { if pane != oldValue { UserDefaults.standard.set(pane.rawValue, forKey: Self.key) } }
    }
    /// The section that the pane goes to as it is shown, where someone asked for that and not for the pane alone.
    var section: String?
    /// What is typed in the sidebar's search field.
    var search = ""
    /// Whether that field has the keyboard. ⌘F in the window sets it.
    var searching = false

    init() {
        // What was the pane Terminal is in Appearance now.
        let kept = UserDefaults.standard.string(forKey: Self.key) ?? ""
        pane = kept == "terminal" ? .appearance : SettingsPane(rawValue: kept) ?? .general
    }
    /// The search as it is looked up. Blanks alone are no search.
    var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Shows a pane, in place of any search.
    func show(_ pane: SettingsPane, section: String? = nil) {
        self.pane = pane
        self.section = section
        search = ""
    }
}

@MainActor
enum SettingsWindow {
    /// The name the window keeps its place and size under between starts.
    static let autosave = "ShellstarSettings"

    static func make(state: PickerState) -> NSWindow {
        let window = LauncherWindow.make(root: SettingsView(state: state), size: LauncherLayout.settingsNow,
                                         minimum: LauncherLayout.settingsMinimum, oneWidth: true)
        // A window beside the app's own, never a full screen of its own. It has one width, which every row fits, as System Settings
        // has it. As Apple's guidelines ask of a settings window, its minimize and zoom buttons are dimmed: ⌘, brings it back, so it
        // needs no place in the Dock, and a pane scrolls where it is longer than the window.
        window.collectionBehavior.insert(.fullScreenNone)
        window.styleMask.remove(.miniaturizable)
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        window.center()
        window.setFrameAutosaveName(autosave)
        // The Mac's colour picker, open for one of Your Own's, goes with it. The window is kept when it closes, so its views don't hear of that.
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated { InkPanel.shared.leave() }
        }
        return window
    }
}

/// The content of the Settings window: the panes in a sidebar with a search field over them, and beside it the pane
/// or what the search found. Changes apply as they are made, so there is nothing to confirm.
struct SettingsView: View {
    let state: PickerState
    /// The sidebar always shows. There is no button to hide it.
    @State private var columns = NavigationSplitViewVisibility.all
    /// The list of panes has the keyboard. The window opens so: else the arrow keys went to the tiles of Reading, where they choose.
    @FocusState private var listed: Bool

    var body: some View {
        @Bindable var navigation = state.settingsNavigation
        let query = navigation.query
        NavigationSplitView(columnVisibility: $columns) {
            // Given here, as one width. A range whose ends are the same, given inside, left the column narrower.
            sidebar(query)
                .navigationSplitViewColumnWidth(LauncherLayout.settingsSidebar)
        } detail: {
            Group {
                if query.isEmpty {
                    // A pane of its own for each, so that the next one starts at its top, not where the last was scrolled.
                    SettingsPaneView(state: state, pane: navigation.pane).id(navigation.pane)
                } else {
                    SettingsResults(state: state, query: query)
                }
            }
            .navigationTitle(query.isEmpty ? navigation.pane.title : "Results for “\(query)”")
            .safeAreaBar(edge: .bottom) { SettingsNoticeBar(state: state) }
        }
        .modifier(NativeSearch(text: $navigation.search, focused: $navigation.searching, placement: .sidebar,
                               prompt: "Search Settings"))
        // A toolbar, if only of space. Without one, macOS 26 starts the sidebar under the title bar, the window's
        // buttons above it; with one, the sidebar runs the window's full height with the buttons in it, as System
        // Settings has it, and the pane's title sits beside the sidebar.
        .toolbar { ToolbarSpacer(.flexible) }
        // Once the window has chosen a view of its own for them. `defaultFocus` came too early for a list.
        .task {
            try? await Task.sleep(for: .milliseconds(50))
            listed = true
        }
    }

    private func sidebar(_ query: String) -> some View {
        let navigation = state.settingsNavigation
        // While a search is shown no pane is, so that a click on any of them, the last one shown too, goes to it.
        let selection = Binding<SettingsPane?>(get: { query.isEmpty ? navigation.pane : nil },
                                               set: { if let pane = $0 { navigation.show(pane) } })
        let found = Set(SettingsCatalog.search(query).map(\.pane))
        return List(selection: selection) {
            ForEach(SettingsPane.allCases) { pane in
                Label { Text(pane.title) } icon: { PaneTile(pane: pane) }
                    // A pane where the search found nothing steps back.
                    .opacity(query.isEmpty || found.contains(pane) ? 1 : 0.4)
                    .tag(pane)
            }
        }
        .listStyle(.sidebar)
        .focused($listed)
        .toolbar(removing: .sidebarToggle)
    }
}

/// A pane's symbol on a small coloured tile, as System Settings draws its panes.
struct PaneTile: View {
    let pane: SettingsPane

    var body: some View {
        // Every symbol fits the same box in the middle of the tile. At one point size they came out at their own
        // widths and heights, the hammer and the terminal far larger than the gear.
        Image(systemName: pane.symbol)
            .resizable()
            .scaledToFit()
            .fontWeight(.semibold)
            .foregroundStyle(.white)
            .frame(width: 12, height: 12)
            .frame(width: 20, height: 20)
            .background(Self.colour(pane).gradient, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .accessibilityHidden(true)
    }

    static func colour(_ pane: SettingsPane) -> Color {
        switch pane {
        case .general: Color(white: 0.55)
        case .engine: .indigo
        case .chats: .blue
        case .appearance: .pink
        case .harnesses: .orange
        case .statusBar: .green
        case .browser: .teal
        // The orange of the app's mark.
        case .about: Color(red: 0.93, green: 0.42, blue: 0.27)
        }
    }
}

extension PickerState {
    /// Whether a row has anything to choose now.
    func offers(_ row: SettingText) -> Bool { row.id != Store.turns || offersTurns }
}

/// One pane: its sections, each a group of rows under a small heading, with a footer where a rule needs explaining.
struct SettingsPaneView: View {
    let state: PickerState
    let pane: SettingsPane

    var body: some View {
        let sections = SettingsCatalog.sections(in: pane)
        Form {
            ForEach(sections) { section in
                Section {
                    let note = section.note(on: state.defaultEngine)
                    if !note.isEmpty {
                        Text(note).font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    let rows = section.rows.filter(state.offers)
                    ForEach(rows) { row in
                        SettingsRow(state: state, text: row)
                            .background { if row.id == rows.first?.id { SettingsMark(navigation: state.settingsNavigation, section: section.title, rows: rows.count) } }
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 0) {
                        if pane == .about && section == sections.first { AboutHero().padding(.bottom, 20) }
                        if section.showsHeading { SettingsHeading(title: section.title) }
                    }
                } footer: {
                    // The pane's hint goes under its last section.
                    let hint = section == sections.last ? SettingsCatalog.hints[pane] : nil
                    if !section.footer.isEmpty || hint != nil { SettingsFooter(text: section.footer, hint: hint) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// Behind a section's first row: brings the section into view where someone asked for it (`SettingsNavigation.section`). A grouped
/// form of rows with controls doesn't follow a `ScrollViewReader`.
private struct SettingsMark: NSViewRepresentable {
    let navigation: SettingsNavigation
    let section: String
    let rows: Int

    final class Mark: NSView {
        var asked: @MainActor () -> Bool = { false }, found: @MainActor () -> Void = {}
        var rows = 1
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); look() }
        func look() { DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.show() } } }
        private func show() {
            guard asked(), let window, enclosingScrollView != nil else { return }
            found()
            window.contentView?.layoutSubtreeIfNeeded()
            // Its heading over it, and the rows under it.
            let below = CGFloat(rows - 1) * 64 + 12
            scrollToVisible(CGRect(x: 0, y: -below, width: bounds.width, height: below + bounds.height + 44))
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Mark { Mark() }
    func updateNSView(_ view: Mark, context: Context) {
        view.rows = rows
        view.asked = { [weak navigation, section] in navigation?.section == section }
        view.found = { [weak navigation] in navigation?.section = nil }
        if navigation.section == section { view.look() }
    }
}

/// What a search found, by pane, each row with its own control: a change made here is made.
struct SettingsResults: View {
    let state: PickerState
    let query: String

    var body: some View {
        let found = SettingsCatalog.search(query).compactMap { group in
            let rows = group.rows.filter(state.offers)
            return rows.isEmpty ? nil : (pane: group.pane, rows: rows)
        }
        if found.isEmpty {
            ContentUnavailableView.search(text: query)
        } else {
            Form {
                ForEach(found, id: \.pane) { group in
                    Section {
                        ForEach(group.rows) { SettingsRow(state: state, text: $0) }
                    } header: {
                        SettingsHeading(title: group.pane.title)
                    }
                }
            }
            .formStyle(.grouped)
        }
    }
}

/// A section's heading, as a grouped form on the Mac draws one, in System Settings too.
struct SettingsHeading: View {
    let title: String

    var body: some View {
        Text(title).accessibilityAddTraits(.isHeader)
    }
}

/// Under a section: the rule it follows, and under the last one of a pane, where to choose what the pane does not have.
struct SettingsFooter: View {
    let text: String
    var hint: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !text.isEmpty { Text(text) }
            if let hint { Text(hint) }
        }
        .font(.subheadline).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A row's look, as System Settings has it: its title, the line on what a change does under it in smaller grey
/// type, and the control at the trailing end.
/// A row that cannot be used now is drawn faint, control and all. The longer text shows when the pointer rests on it.
struct SettingLine<Control: View>: View {
    let text: SettingText
    var enabled = true
    /// Said in place of the catalog's line, where the row has more to show than words, such as a path. It keeps
    /// to one line: a long path gives up its middle.
    var detail: Text?
    /// Said under `detail`, whole, however many lines it takes.
    var finding = ""
    /// False where the control explains itself: a help text around it would take the place of its own.
    var explainsControl = true
    @ViewBuilder var control: Control

    var body: some View {
        // The words take all the width the control leaves, so that the line stays one line beside a wide menu.
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(text.title)
                Group {
                    if let detail {
                        detail.lineLimit(1).truncationMode(.middle)
                        if !finding.isEmpty { Text(finding).fixedSize(horizontal: false, vertical: true) }
                    } else {
                        Text(text.detail).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            .opacity(enabled ? 1 : 0.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(text.help)
            if explainsControl {
                control.disabled(!enabled).fixedSize().help(text.help)
            } else {
                control.disabled(!enabled).fixedSize()
            }
        }
    }
}

/// A row of the Settings window with its live control. A pane and a search's results show the same row.
struct SettingsRow: View {
    let state: PickerState
    let text: SettingText

    var body: some View {
        switch text.pane {
        case .general: general
        case .engine: engine
        case .chats: chats
        case .appearance: looks
        case .harnesses: harnesses
        case .statusBar: statusBar
        case .browser: browser
        case .about: about
        }
    }

    /// One of the switches of Settings › Chats, in its Network section.
    private func networkBinding(_ choice: WritableKeyPath<NetworkPolicy, Bool>) -> Binding<Bool> {
        Binding(get: { state.network.policy[keyPath: choice] }, set: { on in
            var policy = state.network.policy
            policy[keyPath: choice] = on
            state.setNetworkPolicy(policy)
        })
    }

    /// A switch, labelled with the row's title for whoever cannot see the row.
    private func toggle(_ isOn: Binding<Bool>, enabled: Bool = true) -> some View {
        SettingLine(text: text, enabled: enabled) {
            Toggle(text.title, isOn: isOn).labelsHidden()
        }
    }

    @ViewBuilder private var general: some View {
        switch text.id {
        case "first-steps":
            SettingLine(text: text) {
                Button("Show Again…") { state.showFirstStepsAgain() }.fixedSize()
                    .disabled(!state.opensFirstSteps && state.firstStep == nil).help(state.opensFirstSteps || state.firstStep != nil ? text.help : "Answer what the main window asks first")
            }
        case "interface":
            SettingLine(text: text) {
                Picker(text.title, selection: Binding(get: { state.terminal }, set: state.setMode)) {
                    Text("Project Window").tag(false)
                    Text("Terminal Menu").tag(true)
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
        case "restore-chats":
            toggle(Binding(get: { state.restoresChats }, set: state.setRestoresChats))
        case ShortcutRow.text.id: ShortcutRow(keeper: state.shortcut)
        default:
            toggle(Binding(get: { state.menuBar }, set: state.setMenuBar))
        }
    }

    @ViewBuilder private var engine: some View {
        switch text.id {
        case Store.engine:
            SettingLine(text: text, detail: state.splashFinding.isEmpty ? nil : Text(state.splashFinding)) {
                if state.defaultEngine == .splash, !state.splashThere { Link("Get Splash", destination: state.engine(.splash).source).help("Opens its page in your browser") }
                Picker(text.title, selection: Binding(get: { state.defaultEngine }, set: state.setDefaultEngine)) {
                    ForEach(EngineKind.allCases, id: \.self) { Text(state.engineTitle($0)).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
        case Store.turns:
            toggle(Binding(get: { state.takesTurns(state.defaultEngine) }, set: { state.setTakesTurns(state.defaultEngine, $0) }))
        case EndpointSettings.file:
            // Once there is an address, the line is the address, and under it what the server was found to be.
            let found = state.endpoint.map { state.endpointUnsaid ? EndpointControl.unsaid : !state.endpointFinding.isEmpty ? state.endpointFinding : $0.wires.isEmpty ? "" : $0.preset.name } ?? ""
            SettingLine(text: text, detail: state.endpoint.map { Text($0.url) }, finding: found, explainsControl: false) { EndpointControl(state: state) }
                .help(state.endpointHarnesses.isEmpty ? "" : "Starts \(Phrase.list(state.endpointHarnesses)) on it")
        default:
            SettingLine(text: text, enabled: state.endpoint != nil, explainsControl: false) { EndpointKeyControl(state: state) }
        }
    }

    @ViewBuilder private var chats: some View {
        switch text.id {
        case "chats":
            SettingLine(text: text) {
                Picker(text.title, selection: Binding(get: { state.chatPlace }, set: state.setChatPlace)) {
                    ForEach(ChatPlace.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
        case "new-chats":
            SettingLine(text: text) {
                Picker(text.title, selection: Binding(get: { state.newChats }, set: state.setNewChats)) {
                    Text("Chat View").tag(ChatSurface.chat)
                    Text("Terminal").tag(ChatSurface.terminal)
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
        case ClaudeKeeping.row.id: KeepChatsRow(state: state, text: text)
        case "stuck-chats":
            toggle(Binding(get: { state.noticesStuck }, set: state.setNoticesStuck))
        case "undo-copies":
            UndoCopiesLine(text: text, keeps: Binding(get: { state.undoKept }, set: state.setUndoKept), size: state.undoSize, delete: state.deleteUndoCopies)
                .task { await state.measureUndo() }
        case "search-inside-chats":
            ChatSearchSetting(search: state.inside, text: text) { state.settingsSay($0) }
        case "network-watch":
            toggle(networkBinding(\.watch))
        case "network-history":
            // Clear… works while nothing is watched too: what was kept before stays until it goes.
            SettingLine(text: text) {
                HStack(spacing: 12) {
                    NetworkClearControl(state: state)
                    Toggle(text.title, isOn: networkBinding(\.keepHistory)).labelsHidden().disabled(!state.network.policy.watch)
                }
            }
        case "network-quiet":
            toggle(networkBinding(\.quietNewChats))
        case "network-block":
            // While the Keychain can't say how it was, new chats begin blocked, and so it shows.
            toggle(Binding(get: { state.network.newChat.blocked }, set: { on in
                var policy = state.network.policy
                policy.blockNewChats = on
                state.setNetworkPolicy(policy, saysNewChats: true)
            }))
        default:
            toggle(Binding(get: { state.notifications }, set: state.setNotifications))
        }
    }

    @ViewBuilder private var looks: some View {
        switch text.id {
        case "appearance":
            SettingLine(text: text) {
                Picker(text.title, selection: Binding(get: { state.appearance }, set: state.setAppearance)) {
                    ForEach(Appearance.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            }
        case ReadingSettings.file: ReadingSettingLine(state: state, text: text)
        case AsterSettings.shows, AsterSettings.agents, AsterSettings.moves:
            AsterSettingLine(state: state, text: text)
        case "font-family":
            SettingLine(text: text) {
                Picker(text.title, selection: Binding(get: { state.terminals.fontFamily }, set: state.setFontFamily)) {
                    Text("System Monospaced").tag(TerminalFont.system)
                    Divider()
                    // A font that was chosen and has been removed since stays in the list, and says so.
                    let chosen = state.terminals.fontFamily, families = state.fontFamilies
                    if chosen != TerminalFont.system && !families.contains(chosen) {
                        Text(TerminalFont.usable(chosen) ? chosen : chosen + " (not installed)").tag(chosen)
                    }
                    ForEach(families, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
        default:
            SettingLine(text: text) {
                HStack(spacing: 6) {
                    Text("\(state.terminals.fontSize) pt").monospacedDigit().foregroundStyle(.secondary)
                    Stepper(text.title, value: Binding(get: { state.terminals.fontSize }, set: state.setFontSize),
                            in: TerminalFont.sizes)
                        .labelsHidden()
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private var harnesses: some View {
        switch text.id {
        case "harness":
            SettingLine(text: text) {
                Picker(text.title, selection: Binding(get: { state.fallbackTool }, set: state.setDefaultHarness)) {
                    let all = state.harnesses, standard = state.harness(state.fallbackTool)
                    ForEach(all.filter(\.usable)) { Text($0.name).tag($0.id) }
                    if !standard.usable {
                        Text(standard.name + (standard.unavailable.isEmpty ? " (not installed)" : " (not available)")).tag(standard.id)
                    }
                    // Those the engine can't run are named, so that none seems to be missing.
                    HarnessesUnavailable(state: state, except: standard.id)
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
        case "benchmark":
            // After a first result, the line says what it found.
            SettingLine(text: text, detail: state.benchmarkVerdict.isEmpty ? nil : Text(state.benchmarkVerdict), explainsControl: false) {
                Button("Open…") { state.openBenchmark() }
            }
        default:
            toggle(Binding(get: { state.updateChecks }, set: state.setUpdateChecks))
        }
    }

    @ViewBuilder private var statusBar: some View {
        if let kind = SettingsCatalog.item(text.id) {
            // The bar's facts can be chosen only while it shows. One that the engine in use doesn't tell can be chosen too: another
            // project may have another engine.
            let note = kind.note(on: state.barEngine)
            SettingLine(text: text, enabled: state.statusBar, detail: note.map { _ in Text(text.detail) }, finding: note ?? "") {
                Toggle(text.title, isOn: Binding(get: { state.statusItems.contains(kind) }, set: { state.setStatusItem(kind, $0) })).labelsHidden()
            }
        } else {
            toggle(Binding(get: { state.statusBar }, set: state.setStatusBar))
        }
    }

    @ViewBuilder private var browser: some View {
        // Scripts, asking, dev servers, taking over and any site mean nothing while the browser is off. They keep what was chosen.
        let on = state.browsers.policy.enabled
        switch text.id {
        case "browser":
            toggle(Binding(get: { state.browsers.policy.enabled },
                           set: { value in BrowserSettings.change(state) { $0.enabled = value } }))
        case "browser-scripts":
            toggle(Binding(get: { state.browsers.policy.scripts },
                           set: { value in BrowserSettings.change(state) { $0.scripts = value } }), enabled: on)
        case "browser-unasked":
            toggle(Binding(get: { state.browsers.policy.unasked },
                           set: { value in BrowserSettings.change(state) { $0.unasked = value } }), enabled: on)
        case "browser-dev-servers":
            toggle(Binding(get: { state.browsers.policy.devServers },
                           set: { value in BrowserSettings.change(state) { $0.devServers = value } }), enabled: on)
        case "browser-ask-take-over":
            toggle(Binding(get: { state.browsers.policy.askBeforeTakeOver },
                           set: { value in BrowserSettings.change(state) { $0.askBeforeTakeOver = value } }), enabled: on)
        case "browser-any-site":
            toggle(Binding(get: { state.browsers.policy.anySite },
                           set: { value in BrowserSettings.change(state) { $0.anySite = value } }), enabled: on)
        case "browser-hermes":
            // The skill is in Hermes's folder, not in the app's settings: the switch shows what is there. It is added
            // while the browser is on and Hermes is installed, and can be removed at any time. One of the person's own
            // by the same name is left alone.
            let theirs = state.browsers.hermesSkill == .theirs, ours = state.browsers.hermesSkill == .ours
            SettingLine(text: text, enabled: !theirs && (ours || on && state.harness(HermesBrowser.tool).installed),
                        detail: theirs ? Text(BrowserSettings.hermesTheirs) : nil) {
                Toggle(text.title, isOn: Binding(get: { ours }, set: state.browsers.setHermesSkill))
                    .labelsHidden()
            }
            .onAppear { state.browsers.readHermesSkill() }
        case "website-data":
            SettingLine(text: text, explainsControl: false) { WebsiteDataControl(state: state) }
        default:
            SettingLine(text: text, explainsControl: false) { AllowedSitesControl(state: state) }
        }
    }

    @ViewBuilder private var about: some View {
        switch text.id {
        case Store.appUpdates:
            toggle(Binding(get: { state.updates.automatic }, set: state.setAutomaticUpdates))
        case Store.updateChannel:
            // A copy that is a prerelease itself gets prereleases whatever is chosen, and its line says so.
            let shown = UpdateChannel.widening(state.updates.channel, running: state.updates.running).map {
                SettingText(id: text.id, pane: text.pane, section: text.section, title: text.title, detail: $0, help: text.help, keywords: text.keywords)
            } ?? text
            SettingLine(text: shown) {
                Picker(text.title, selection: Binding(get: { state.updates.channel }, set: state.setUpdateChannel)) {
                    ForEach(UpdateChannel.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
        case "check-updates":
            // The line says what the last look found. Until there is one, it says what the button does.
            SettingLine(text: text, detail: state.updates.line.map { Text($0) }, explainsControl: false) {
                UpdateCheckControl(updates: state.updates)
            }
        case "settings-folder":
            let path = shortened(state.store.dir.path)
            // A folder named with SHELLSTAR_CONFIG_DIR can be long. Its start and its end say the most.
            let shown = path.count > 28 ? String(path.prefix(8)) + "…" + String(path.suffix(19)) : path
            SettingLine(text: text, detail: Text("\(Text(shown).monospaced()). \(text.detail)"), explainsControl: false) {
                Button("Show in Finder") { state.revealSettingsFolder() }
                    .help("Opens \(path) in Finder")
            }
        default:
            SettingLine(text: text) { ResetControl(state: state) }
        }
    }
}

/// The trailing end of the custom endpoint's Address row: Check asks the server again, and Set… or Change… opens the sheet
/// where the address and the key are typed.
struct EndpointControl: View {
    let state: PickerState
    @State private var editing = false

    var body: some View {
        HStack(spacing: 8) {
            if state.examining {
                ProgressView().controlSize(.small).accessibilityLabel("Checking the endpoint")
            } else if state.endpointUnsaid {
                Button("Allow…") { state.askEndpoint(settings: true) }
                    .help("Asks you whether chats may go to this computer")
            } else if state.endpoint != nil {
                Button("Check") { state.checkEndpoint() }
                    .help("Asks the server again which harnesses it can serve")
            }
            Button(state.endpoint == nil ? "Set…" : "Change…") { editing = true }
                .help("The endpoint's address, and its key if it needs one")
        }
        .sheet(isPresented: $editing) { EndpointSheet(state: state, done: { editing = false }) }
        .modifier(OutsideConfirmation(state: state, settings: true))
    }
    static let unsaid = "Not allowed yet. Nothing is sent there."
}

/// The trailing end of the API Key row. The key is never shown again: the row says only whether there is one.
struct EndpointKeyControl: View {
    let state: PickerState
    @State private var editing = false
    /// The Keychain hasn't answered for longer than one that is open takes.
    @State private var waited = false

    var body: some View {
        HStack(spacing: 8) {
            if let said = Self.said(state.endpointKey, long: waited) { Text(said).foregroundStyle(.secondary) }
            switch state.endpointKey {
            case .asking:
                ProgressView().controlSize(.small)
                    .task { if (try? await Task.sleep(for: .milliseconds(700))) != nil { waited = true } }
                    .onDisappear { waited = false }
            case .saved:
                Button("Remove") { state.setEndpointKey("") }
                    .help("Removes the key from the Keychain")
            case .refused:
                Button("Try Again") { state.askForEndpointKey() }
                    .help("Asks the Keychain once more. Until then chats go on without a key")
                Button("Add…") { editing = true }
                    .help("Keeps a key for this address in the Keychain")
            case .none:
                Button("Add…") { editing = true }
                    .help("Keeps a key for this address in the Keychain")
            }
        }
        .sheet(isPresented: $editing) { EndpointSheet(state: state, done: { editing = false }) }
    }
    static func said(_ key: PickerState.EndpointKeyed, long: Bool) -> String? {
        switch key {
        case .none: "None"
        case .asking: long ? EndpointKeyWord.asking.trouble : nil
        case .saved: "In the Keychain"
        case .refused: "The Keychain can’t be read"
        }
    }
}

/// The custom endpoint's address and key. Saving asks the server what it is. An address on another computer is
/// asked about first, in words that say where the chats then go, and nothing is sent there before a yes.
struct EndpointSheet: View {
    let state: PickerState
    let done: () -> Void
    @State private var address = ""
    @State private var key = ""
    @FocusState private var field: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Custom Endpoint").font(.title2.bold()).padding([.top, .horizontal], 18)
            Form {
                TextField("Address", text: $address, prompt: Text("http://127.0.0.1:8080"))
                    .autocorrectionDisabled().focused($field)
                    .onSubmit(save)
                SecureField("API Key", text: $key, prompt: Text(state.endpointKeyed ? "Saved in the Keychain" : "Optional"))
                    .onSubmit(save)
                Text("A server that lists its models at /v1/models, such as llama-server, LM Studio, mlx-lm or vLLM. "
                     + "The key is kept in the Keychain, for this address alone, and goes to chats in this window: Claude Code, Pi, Oh My Pi and Mistral Vibe ask for it, "
                     + "and other harnesses get it in their environment, where your other programs can read it.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .formStyle(.columns).padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 16)
            Divider()
            HStack {
                if state.endpoint != nil {
                    Button("Remove Endpoint") { state.setEndpoint(address: "", key: ""); done() }
                        .help("Forgets the address. Its key stays in the Keychain until you remove it.")
                }
                Spacer()
                Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction)
                    .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
            }.padding(16)
        }
        .frame(width: 540)
        .onAppear { address = state.endpoint?.url ?? ""; field = true }
        .alert("Send Chats to \(state.endpointQuestion?.host ?? "")?", isPresented: Binding(
            get: { state.endpointQuestion != nil }, set: { if !$0 { state.endpointQuestion = nil } })) {
            Button("Send Chats There") { state.confirmEndpoint(); done() }
            Button("Cancel", role: .cancel) { state.endpointQuestion = nil }
        } message: {
            Text(EndpointSettings.question(state.endpointQuestion))
        }
    }
    private func save() {
        if state.setEndpoint(address: address, key: key) { done() }
    }
}

/// The trailing end of Reset to Defaults: a button that asks first, and says what goes back and what stays.
struct ResetControl: View {
    let state: PickerState
    @State private var asking = false

    static let question = "Reset Settings to Their Defaults?"
    static let message = "The choices in \(SettingsCatalog.resetPanes) go back to how they were at first, and so does Update Channel. "
        + "Among them, Block Internet and Skip Statistics and Updates are off again for new chats, and so is Search Inside Chats, whose index is deleted. The theme chosen for Your Own is as Colour again; its file as it was is kept in the folder \(ThemeFolder.aside) beside it. "
        + "Your projects, pins, recent chats, models, each project's engine, harness and launch options, the custom endpoint, the website data of each project, allowed sites and open chats stay as they are."

    var body: some View {
        Button("Reset…") { asking = true }
            .alert(Self.question, isPresented: $asking) {
                Button("Reset", role: .destructive) { state.resetSettings() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(Self.message)
            }
    }
}

/// Beside Keep Network History: a button that asks before the history goes.
struct NetworkClearControl: View {
    let state: PickerState
    @State private var asking = false

    static let question = "Clear Network History?"
    static let message = "Every chat's connections that \(appName) kept on this Mac go, with their day totals. Running chats go on being watched."

    var body: some View {
        Button("Clear…") { asking = true }
            .alert(Self.question, isPresented: $asking) {
                Button("Clear", role: .destructive) { state.clearNetworkHistory() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(Self.message)
            }
    }
}

/// The app itself, over the About pane's rows.
struct AboutHero: View {
    /// "Version 1.0.0 (7)", and "Version 1.0.0 beta 1 (8)" for a prerelease. A build outside the app's bundle has no number.
    static var line: String {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        return "Version \(AppVersion.words(version))" + (build.map { " (\($0))" } ?? "")
    }

    var body: some View {
        HStack(spacing: 16) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().interpolation(.high)
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(appName).font(.title2.weight(.bold)).foregroundStyle(.primary)
                Text(Self.line).font(.subheadline).foregroundStyle(.secondary)
                Text(SettingsCatalog.tagline).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .textCase(nil)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A change that could not be saved, at the foot of the window, until the next change is saved or it is dismissed.
struct SettingsNoticeBar: View {
    let state: PickerState

    var body: some View {
        if !state.settingsNotice.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                Text(state.settingsNotice).lineLimit(2).help(state.settingsNotice)
                Spacer(minLength: 8)
                Button("Dismiss") { state.dismissSettingsNotice() }
            }
            .font(.callout)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 20).padding(.bottom, 16)
            .accessibilityElement(children: .contain)
        }
    }
}
