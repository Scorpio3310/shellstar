import SwiftUI
import AppKit

// The views of clearing website data: the site button at the start of the address field and its popover, the
// line that says what went, the question before the agent clears a site beyond this Mac, the View menu's item,
// and Settings › Browser for Agents › Website Data.

/// The button at the start of the address field, where Safari has its page menu: what this project's browser keeps,
/// and Clear Website Data… in a popover. While the chat's agent may open any site, the button is a globe in the
/// agent's colour, and the popover says so first, with Ask Again.
struct BrowserSiteButton: View {
    let hub: BrowserHub
    let chat: OpenChat
    let page: URL?
    /// Opens Settings at Browser for Agents, from the popover.
    var settings: (() -> Void)? = nil
    /// What a clear removed, for the banner under the toolbar.
    let done: (String) -> Void
    @State private var open = false

    static let title = "Website Data"
    static func help(_ page: URL?) -> String {
        let site = BrowserClearPopover.Model.site(of: page)
        return "What this project's browser keeps for \(site ?? "this project"), and Clear Website Data…"
    }
    /// The help while the agent may open any site: in this chat (`chat`) or in every chat.
    static func anySiteHelp(_ harness: String, chat: Bool) -> String {
        (chat ? "\(harness) may open any site until this chat closes" : "Agents may open any site, as Settings says")
            + ". What this project's browser keeps, \(chat ? "Ask Again" : "the setting") and Clear Website Data… are here"
    }

    var body: some View {
        let chatWide = hub.anySite.contains(chat.id), settingWide = hub.policy.anySite
        let anySite = chatWide || settingWide
        Button { open.toggle() } label: {
            Label(Self.title, systemImage: anySite ? "globe" : "info.circle").labelStyle(.iconOnly)
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(BrowserChromeButtonStyle(on: anySite, small: true))
        .tint(AgentTint.color)
        .help(anySite ? Self.anySiteHelp(chat.harness.name, chat: chatWide) : Self.help(page))
        .accessibilityValue(anySite ? BrowserAnySiteNotice.title : "")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                if anySite {
                    BrowserAnySiteNotice(harness: chat.harness.name, chat: chatWide, settings: settingWide,
                                         stop: { hub.stopAnySite(chat.id) },
                                         openSettings: settings.map { open in { self.open = false; open() } })
                        .padding(14).frame(width: 300, alignment: .leading)
                    Divider()
                }
                BrowserClearPopover(hub: hub, chat: chat, page: page) { words in
                    open = false
                    if let words { done(words) }
                }
            }
            .background(BrowserPopoverEscape { open = false })
        }
        // View › Clear Website Data… opens the same popover.
        .onChange(of: hub.clearAsked.contains(chat.id), initial: true) { _, asked in
            guard asked else { return }
            hub.clearAsked.remove(chat.id)
            open = true
        }
    }
}

/// Clear Website Data: this site or every site of the project, and what to clear. The popover is the confirmation.
struct BrowserClearPopover: View {
    let hub: BrowserHub
    let chat: OpenChat
    let page: URL?
    /// The sentence of what went, or nil for Cancel.
    let finish: (String?) -> Void
    @State private var sites: [BrowserSiteData]?
    @State private var everySite = false
    @State private var kinds = Set(WebsiteDataKind.allCases)
    @State private var clearing = false

    /// What the popover offers, apart from drawing it.
    struct Model: Equatable {
        let site: String?
        let sites: [BrowserSiteData]
        let project: String
        /// The record the page's data is filed under, if it keeps any.
        var record: String? { site.flatMap { BrowserHub.record(for: $0, among: sites.map(\.name)) } }
        var siteEnabled: Bool { site != nil }
        func canClear(everySite: Bool, kinds: Set<WebsiteDataKind>) -> Bool {
            guard !kinds.isEmpty else { return false }
            let chosen = everySite ? sites : sites.filter { $0.name == record }
            return chosen.contains { !$0.kinds.isDisjoint(with: kinds) }
        }
        /// What the scope keeps, beside it.
        var siteKept: String { sites.first { $0.name == record }?.kept ?? "Nothing" }
        var allKept: String {
            switch sites.count {
            case 0: "Nothing"
            case 1 ... 2: sites.map(\.name).joined(separator: ", ")
            default: "\(sites[0].name), \(sites[1].name) and \(sites.count - 2) more"
            }
        }
        func footnote(everySite: Bool) -> String {
            let name = URL(fileURLWithPath: project).lastPathComponent
            let pages = everySite ? "Its open pages reload." : record.map { "Its pages of \($0) reload." } ?? "Its open pages reload."
            return "Every chat of \(name) shares this data. " + pages
        }
        /// The popover opens on the page's site when that site keeps something, else on every site.
        static func startsWithEverySite(page: URL?, sites: [BrowserSiteData], project: String) -> Bool {
            Model(site: site(of: page), sites: sites, project: project).record == nil
        }
        /// The site of a page that has website data of its own: none for a file or a blank page.
        static func site(of page: URL?) -> String? {
            guard let page, ["http", "https"].contains(page.scheme?.lowercased() ?? "") else { return nil }
            return page.host(percentEncoded: false)?.lowercased()
        }
    }

    var model: Model {
        Model(site: Model.site(of: page), sites: sites ?? [], project: chat.folder)
    }

    var body: some View {
        let model = model
        VStack(alignment: .leading, spacing: 10) {
            Text("Clear Website Data").font(.headline)
            if sites == nil {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            } else if model.sites.isEmpty {
                Text("This project's browser keeps no website data.").foregroundStyle(.secondary)
            } else {
                Picker("Clear", selection: $everySite) {
                    scope(model.record ?? model.site ?? "This site", kept: model.siteKept,
                          line: model.record.map { "Every port, and every name under \($0)." }).tag(false)
                        .disabled(!model.siteEnabled)
                    scope("All sites of this project (\(model.sites.count))", kept: model.allKept, line: nil).tag(true)
                }
                .pickerStyle(.radioGroup).labelsHidden()
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(WebsiteDataKind.allCases, id: \.self) { kind in
                        Toggle(isOn: Binding(get: { kinds.contains(kind) }, set: { if $0 { kinds.insert(kind) } else { kinds.remove(kind) } })) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(kind.title).frame(width: 60, alignment: .leading)
                                Text(kind.line).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                Text(model.footnote(everySite: everySite || model.record == nil)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { finish(nil) }.keyboardShortcut(.cancelAction)
                // Not the default button: Return is the terminal's.
                if clearing {
                    ProgressView().controlSize(.small)
                    Text("Clearing…").foregroundStyle(.secondary)
                } else {
                    Button("Clear", role: .destructive) { clear(model) }
                        .disabled(!model.canClear(everySite: everySite || model.record == nil, kinds: kinds))
                }
            }
        }
        .padding(14)
        .frame(width: 300)
        .task {
            let found = await hub.websiteData(of: chat.folder)
            sites = found
            // From the list just found: the state set above is not read back until the next update.
            everySite = Model.startsWithEverySite(page: page, sites: found, project: chat.folder)
        }
    }

    private func scope(_ title: String, kept: String, line: String?) -> some View {
        // What is kept goes under the title, not beside it: beside it, in the popover's width, it cut the title short.
        VStack(alignment: .leading, spacing: 1) {
            Text(title).lineLimit(1).truncationMode(.middle)
            Text(kept).font(.caption).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if let line { Text(line).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func clear(_ model: Model) {
        clearing = true
        let all = everySite || model.record == nil
        let scope: BrowserHub.DataScope = all ? .all : .site(model.record ?? "")
        Task {
            let cleared = await hub.clearData(of: chat.folder, scope, kinds: kinds, by: .person)
            clearing = false
            finish(cleared.sentence(site: all ? nil : model.record))
        }
    }
}

/// A banner under the toolbar about what was done, which goes by itself after a few seconds.
struct BrowserNotice: View {
    let text: String
    let dismiss: () -> Void

    var body: some View {
        BrowserBanner(symbol: "checkmark", colour: .green, dismiss: dismiss) {
            Text(text).lineLimit(3).help(text)
        } action: {
            EmptyView()
        }
        .task(id: text) {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { dismiss() }
        }
    }
}

/// The question before the agent clears the data of a site beyond this Mac, under the page.
struct BrowserClearBar: View {
    let state: PickerState
    let chat: OpenChat
    @Environment(\.browserHub) private var standIn

    var body: some View {
        let hub = standIn ?? state.browsers
        if let question = hub.clearQuestions[chat.id] {
            BrowserClearQuestionView(question: question, harness: chat.harness.name) { hub.decideClear(chat.id, $0) }
        }
    }
}

/// The question itself, apart from the hub.
struct BrowserClearQuestionView: View {
    let question: BrowserClearQuestion
    let harness: String
    let answer: (Bool) -> Void

    var sites: String { BrowserSettings.listed(question.sites) }
    var line: String { "\(harness) wants to clear the \(WebsiteDataKind.words(question.kinds)) of \(sites) in this project." }
    /// Cookies and storage hold sign-ins; the cache alone does not.
    var consequence: String {
        question.kinds.contains(.cookies) || question.kinds.contains(.storage)
            ? "You would have to sign in to \(sites) again here." : "Sign-ins stay. Its pages load their files anew."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "eraser").foregroundStyle(.tint).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Text(harness).bold()) wants to clear the \(WebsiteDataKind.words(question.kinds)) of \(Text(sites).bold()) in this project.")
                        .fixedSize(horizontal: false, vertical: true)
                    Text(consequence).font(.caption).foregroundStyle(.secondary)
                }
            }
            // No button answers Return: the keyboard belongs to the terminal beside the pane.
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Don't Clear") { answer(false) }.help("\(harness) leaves the data of \(sites) as it is, and is told that you said no")
                Button("Clear") { answer(true) }.help("Removes the data of \(sites) from this project's browser")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

/// View › Clear Website Data…, for the chat shown.
@MainActor final class BrowserDataMenu: NSObject, NSMenuItemValidation {
    static let title = "Clear Website Data…"
    private let state: @MainActor () -> PickerState?
    init(state: @escaping @MainActor () -> PickerState?) { self.state = state }

    @objc func clear(_ sender: NSMenuItem) { state()?.askClearData() }
    func validateMenuItem(_ item: NSMenuItem) -> Bool { state()?.clearDataEnabled == true }
}

extension PickerState {
    /// Clear Website Data…, for the chat shown, by the rules of the window's other commands.
    var clearDataEnabled: Bool { closeRequest == nil && screen == .projects && canToggleBrowser }
    /// Shows the pane and its popover.
    func askClearData() {
        guard clearDataEnabled, let chat = terminals.shown else { return }
        network.tabs.remove(chat.id)
        browsers.shown.insert(chat.id)
        browsers.clearAsked.insert(chat.id)
    }
    /// The folders the app knows, to name the stores `stores.json` does not.
    var knownFolders: [String] {
        projects.map(\.path) + Array(missing) + terminals.chats.map(\.folder) + Array(browsers.policy.sites.keys)
    }
}

// MARK: Settings

/// The trailing end of the Website Data row: Manage…, which opens the sheet.
struct WebsiteDataControl: View {
    let state: PickerState
    @State private var managing = false

    nonisolated static let help = "Lists the projects whose browser keeps cookies, storage or cache, and the sites of each. Remove clears what you select, a project whose folder is gone included, and Remove All… every project's. Safari and your other browsers keep theirs."

    var body: some View {
        Button("Manage…") { managing = true }
            .help("What each project's browser keeps, by site")
            .sheet(isPresented: $managing) { WebsiteDataSheet(hub: state.browsers, known: state.knownFolders) { managing = false } }
    }
}

/// What each project's browser keeps, by site, in the style of Safari's Manage Website Data. A project whose folder
/// is gone is listed too, and can be removed whole.
struct WebsiteDataSheet: View {
    let hub: BrowserHub
    let known: [String]
    let done: () -> Void
    @State private var entries: [BrowserStoreEntry]?
    @State private var selection: Set<String> = []
    @State private var search = ""
    @State private var asking = false
    @State private var working = false
    /// What Remove All… removed.
    @State private var result: String?

    static let question = "Clear Website Data for All Projects?"
    static let message = "Every project's browser forgets its cookies, storage and cache, and you will have to sign in again there. Open pages reload. Safari and your other browsers keep theirs."

    /// A row: a project, or one of its sites.
    struct Row: Identifiable, Hashable {
        let id: String
        let name: String
        let note: String
        let kept: String
        var children: [Row]?
    }

    static func rows(_ entries: [BrowserStoreEntry], search: String) -> [Row] {
        let words = search.trimmingCharacters(in: .whitespaces).lowercased()
        return entries.compactMap { entry in
            let matches = words.isEmpty || entry.name.lowercased().contains(words) || entry.note.lowercased().contains(words)
            let sites = entry.sites.filter { matches || $0.name.lowercased().contains(words) }
            guard matches || !sites.isEmpty else { return nil }
            let kinds = entry.sites.reduce(into: Set<WebsiteDataKind>()) { $0.formUnion($1.kinds) }
            // The sites of a project whose folder is not known cannot be cleared one by one: that project goes whole.
            let rows = entry.folder == nil ? nil : sites.map { Row(id: entry.id.uuidString + "/" + $0.name, name: $0.name, note: "", kept: $0.kept, children: nil) }
            return Row(id: entry.id.uuidString, name: entry.name, note: entry.note, kept: kinds.sorted().map(\.title).joined(separator: ", "),
                       children: rows)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Website Data").font(.headline)
                Spacer()
                TextField("Search", text: $search).textFieldStyle(.roundedBorder).frame(width: 180)
            }
            if let entries {
                if entries.isEmpty {
                    Text("No project's browser keeps website data.").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Table(Self.rows(entries, search: search), children: \.children, selection: $selection) {
                        TableColumn("Name") { row in
                            HStack(spacing: 6) {
                                Text(row.name).lineLimit(1).layoutPriority(1)
                                if !row.note.isEmpty { Text(row.note).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                            }
                            .help(row.note.isEmpty ? row.name : row.name + " — " + row.note)
                        }
                        .width(min: 240, ideal: 420)
                        TableColumn("Kept", value: \.kept).width(min: 110, ideal: 150, max: 220)
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                Button("Remove") { remove() }.disabled(selection.isEmpty || working)
                Button("Remove All…") { asking = true }.disabled(entries?.isEmpty ?? true || working)
                if working { ProgressView().controlSize(.small) }
                if let result { Text(result).foregroundStyle(.secondary).lineLimit(1) }
                Spacer()
                Button("Done", action: done).keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 640, minHeight: 380)
        .task { await load() }
        .alert(Self.question, isPresented: $asking) {
            Button("Clear All", role: .destructive) {
                run { result = await hub.clearAllProjects().allProjects }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(Self.message)
        }
    }

    private func load() async { entries = await hub.storeEntries(known: known) }
    private func run(_ work: @escaping @MainActor () async -> Void) {
        working = true
        Task {
            await work()
            selection = []
            await load()
            working = false
        }
    }
    /// A project goes whole; a site of one goes with all it keeps.
    private func remove() {
        result = nil
        let chosen = selection, list = entries ?? []
        run {
            for item in chosen {
                let parts = item.split(separator: "/", maxSplits: 1).map(String.init)
                guard let id = UUID(uuidString: parts[0]), let entry = list.first(where: { $0.id == id }) else { continue }
                if parts.count == 2 {
                    if chosen.contains(parts[0]) { continue }
                    guard let folder = entry.folder else { continue }
                    _ = await hub.clearData(of: folder, .site(parts[1]), kinds: Set(WebsiteDataKind.allCases), by: .person)
                } else {
                    await hub.removeStore(id)
                }
            }
        }
    }
}

/// Escape closes the popover it is in. Its window does not take the keys, which stay with the window under it, as
/// macOS keeps them for a popover with no field to type in: Escape went to the page there, which then asked the person
/// whether to take over, and the popover stayed.
struct BrowserPopoverEscape: NSViewRepresentable {
    let close: () -> Void
    func makeNSView(context: Context) -> Watcher { Watcher(close) }
    func updateNSView(_ view: Watcher, context: Context) { view.close = close }

    final class Watcher: NSView {
        var close: () -> Void
        private var monitor: Any?
        init(_ close: @escaping () -> Void) {
            self.close = close
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { nil }

        /// Watches the keys while the popover is up, and stops when it goes.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { self?.closes(event) ?? false } ? nil : event
            }
        }
        private func closes(_ event: NSEvent) -> Bool {
            guard window?.isVisible == true, Self.escape(event) else { return false }
            close()
            return true
        }
        /// Escape alone: with a modifier it is someone else's.
        static func escape(_ event: NSEvent) -> Bool {
            event.keyCode == 53 && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        }
    }
}
