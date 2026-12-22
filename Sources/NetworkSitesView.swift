import SwiftUI

// Your Sites on a chat's Network page and in its project's sheet: one list, one switch a site, and Add Site….

extension NetworkWords {
    /// What a site's switch does now, and whose word it is. `above`: the site that is off and has this one under it. With the
    /// internet blocked a site that is on isn't listed: it would read as one that can be reached.
    static func site(_ site: OwnSite, above: String? = nil, blocked: Bool, from: String? = nil) -> String {
        let now = if blocked { "Blocked, as everything else is" }
            else if !site.on { "Blocked, with everything under it" }
            else if let above { "Blocked with \(above)" }
            else { "Not blocked now" }
        return [now, from].compactMap { $0 }.joined(separator: " · ")
    }
    /// Whose word a site is: the project's only once it is stored as that.
    static func from(_ project: String?, _ keeping: NetworkBook.Keeping) -> String {
        guard let project else { return "this chat" }
        return switch keeping {
        case .kept: project
        case .waiting: "this chat, storing it for \(project)…"
        case .unkept: "\(project), only until \(appName) quits"
        }
    }
    static func noSites(blocked: Bool) -> String {
        blocked ? "A site you block here stays blocked when Block Internet is off." : "Block a site here while the rest stays open."
    }
    /// What the first blocked site costs a chat that runs.
    static func costs(_ harness: String) -> String {
        "\(harness) starts again for it, once it isn’t replying. From then on, ssh and a few other programs have no internet in this chat."
    }
    /// What blocking a site does not do, said wherever one is blocked: some providers answer for one site in a connection to
    /// another, and what is in it nobody here sees.
    static let limits = "A program that sets out to can find a way round. Only Block Internet stops everything."
    /// Under the list: what doesn't hold yet, or what no longer works. Nil when there is nothing to say.
    static func held(_ chat: ChatSites, enclosed: Bool, holds: Bool, wait: NetworkWait?, blocked: Bool, over: Bool) -> String? {
        if over || blocked { return nil }
        if !holds { return "Most programs can’t reach a blocked site any more. ssh and a few others still can, until " + (wait?.ends == true ? "the reply has ended." : "the chat starts again.") }
        if !chat.off.isEmpty { return "While a site is blocked, ssh and a few other programs have no internet in this chat." }
        return enclosed ? "ssh and a few other programs have no internet until this chat starts again." : nil
    }
    static let doubt = (title: "This list may have been changed outside Shellstar",
                        text: "Shellstar’s own copy of it in the Keychain is missing or can’t be read. Until you decide, only what it blocks counts.")
}

/// One switch with a line that says what being on or off means.
struct NetworkSwitch: View {
    let title: String, line: String
    var help = ""
    var grey = false
    let on: Bool
    /// Beside a switch that waits: what makes it count at once.
    var now: (title: String, help: String, act: () -> Void)? = nil
    let set: (Bool) -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13)).lineLimit(1).truncationMode(.middle).foregroundStyle(grey ? AnyShapeStyle(ChatInk.secondary) : AnyShapeStyle(.primary))
                Text(line).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityHidden(true)
            Spacer(minLength: 0)
            if let now {
                Button(now.title, action: now.act).controlSize(.small).fixedSize().help(now.help)
                    .accessibilityLabel(now.title == "Now" ? "Restart Now" : now.title)
            }
            Toggle(title, isOn: Binding(get: { on }, set: set)).toggleStyle(.switch).controlSize(.mini).labelsHidden()
                .accessibilityHint(line).help(help)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}
extension View {
    /// The quiet ground that a group of switches stands on.
    func networkGroup() -> some View { background(Color(nsColor: .quaternarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous)) }
}

/// The person's sites, with the way to add one.
struct YourSites: View {
    struct Row: Equatable, Identifiable {
        var site: OwnSite
        var line: String
        var id: String { site.name }
    }
    struct Choice { let title: String; var destructive = false; let act: () -> Void }

    let rows: [Row]
    /// The internet is blocked, so that none of them counts.
    var rest = false
    var blocked = false
    let set: (OwnSite, Bool) -> Void
    let choices: (OwnSite) -> [Choice]
    let sheet: () -> AddSite
    @State private var adding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Self.heading
                Spacer(minLength: 8)
                Button("Add Site…") { adding = true }.controlSize(.small)
                    .panel(isPresented: $adding, arrowEdge: .bottom) { sheet() }
            }
            .padding(.horizontal, 4)
            if rows.isEmpty {
                Text(NetworkWords.noSites(blocked: blocked)).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).padding(.horizontal, 4)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        if row.id != rows.first?.id { Divider().padding(.leading, 12) }
                        NetworkSwitch(title: row.site.name, line: row.line, help: row.site.on ? "Block \(row.site.name)" : "Let \(row.site.name) be reached", grey: rest, on: row.site.on) { set(row.site, $0) }
                            .disabled(rest)
                            .contentShape(Rectangle())
                            .contextMenu {
                                ForEach(choices(row.site), id: \.title) { choice in Button(choice.title, role: choice.destructive ? .destructive : nil, action: choice.act) }
                            }
                    }
                }
                .networkGroup()
            }
        }
    }
    static var heading: some View {
        Text("Your Sites").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(ChatInk.secondary).accessibilityAddTraits(.isHeader)
    }
}

/// Add Site…: one field, which says as one types what it makes of it, and for whom the site is blocked.
struct AddSite: View {
    /// The project that Always is said for. Nil where there is no choice: in the project's own sheet, and in a chat without one.
    var project: String?
    /// What it costs, when it costs anything.
    var costs: String?
    /// The sites that are blocked already.
    var blocked: Set<String> = []
    let add: (String, _ always: Bool) -> Void
    @State private var text: String
    @State private var always = false
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss

    init(project: String? = nil, costs: String? = nil, blocked: Set<String> = [], text: String = "", add: @escaping (String, Bool) -> Void) {
        self.project = project
        self.costs = costs
        self.blocked = blocked
        self.add = add
        _text = State(initialValue: text)
    }

    private var typed: NetSite.Typed { NetSite.typed(text) }
    private var site: String? { if case .site(let name) = typed { name } else { nil } }
    private var wrong: Bool { if case .no = typed { true } else { false } }
    /// Under the field.
    static func words(_ typed: NetSite.Typed, blocked: Set<String>) -> String {
        switch typed {
        case .empty: "Such as youtube.com"
        case .site(let name) where blocked.contains(name): "\(name) is blocked already."
        case .site(let name): "Blocks \(name) and everything under it, such as www.\(name)."
        case .unfinished(let words), .no(let words): words
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Add a Site").font(.headline).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 4) {
                TextField("Site", text: $text, prompt: Text("youtube.com")).textFieldStyle(.roundedBorder).labelsHidden()
                    .autocorrectionDisabled().focused($typing).onSubmit(block)
                Text(Self.words(typed, blocked: blocked)).font(.system(size: 11.5)).foregroundStyle(wrong ? ChatInk.critical : ChatInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let project {
                Picker("Blocked in", selection: $always) {
                    Text("This chat").tag(false)
                    Text("Always in \(project)").tag(true)
                }
                .pickerStyle(.radioGroup).labelsHidden()
            }
            Text([NetworkWords.limits, costs].compactMap { $0 }.joined(separator: " ")).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Block", action: block).keyboardShortcut(.defaultAction).disabled(site.map(blocked.contains) ?? true)
            }
        }
        .padding(16).frame(width: 332)
        .onAppear { typing = true }
    }
    private func block() {
        guard let site, !blocked.contains(site) else { return }
        add(site, always)
        dismiss()
    }
}

/// A list that may be another program's: what counts of it until the person says.
struct SitesDoubt: View {
    let settle: (_ trust: Bool) -> Void
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(ChatInk.warning).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(NetworkWords.doubt.title).font(.system(size: 13, weight: .semibold))
                Text(NetworkWords.doubt.text).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary)
                HStack(spacing: 8) {
                    Button("Keep Them Blocked") { settle(false) }.help("Takes the list with all its sites switched off")
                    Button("Use This List") { settle(true) }.help("Takes the list as it stands now")
                }
                .controlSize(.small).padding(.top, 5)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12).networkGroup()
    }
}

/// Project Settings… › Network: what the project's new chats start with. Each switch counts as it is switched.
struct NetworkSheet: View {
    let state: PickerState
    let path: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let book = state.networks, known = book.of(path), wanted = book.doubted(path), network = wanted ?? known.network
        let blocked = known.network.blocked ?? state.network.newChat.blocked, quiet = known.network.quiet ?? state.network.newChat.quiet
        let name = URL(fileURLWithPath: ProjectInstructions.owner(path)).lastPathComponent
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Network").font(.title2.bold())
                Spacer()
                Text(name).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            if known.doubted { SitesDoubt { book.settle(path, trust: $0) } }
            VStack(alignment: .leading, spacing: 0) {
                NetworkSwitch(title: "Block Internet", line: blocked ? known.network.lan == true ? "New chats reach only this Mac, the model on it and your network." : "New chats reach only this Mac and the model on it." : "New chats can use the internet.", help: NetworkWords.blockHelp, on: blocked) { on in
                    book.save(path) { $0.blocked = on == state.network.newChat.blocked ? nil : on }
                }
                Divider().padding(.leading, 12)
                if blocked {
                    NetworkSwitch(title: "Local Network", line: NetworkWords.lan(on: known.network.lan == true, blocked: true), help: NetworkWords.lanHelp, on: known.network.lan == true) { on in
                        book.save(path) { $0.lan = on ? true : nil }
                    }
                    Divider().padding(.leading, 12)
                }
                NetworkSwitch(title: NetworkWords.skip, line: NetworkWords.skip(on: quiet, wait: nil, blocked: blocked, harness: state.tool, name: state.harness.name), help: NetworkWords.skipHelp, on: quiet) { on in
                    book.save(path) { $0.quiet = on == state.network.newChat.quiet ? nil : on }
                }
            }
            .networkGroup().disabled(known.doubted)
            YourSites(rows: network.list.filter { !blocked || !$0.on }.map { site in
                let above = network.off.first { site.name.hasSuffix("." + $0) }
                return .init(site: site, line: NetworkWords.site(site, above: above, blocked: blocked))
            }, rest: blocked || known.doubted, blocked: blocked) { site, on in
                book.save(path) { $0.set(site.name, on: on) }
            } choices: { site in
                [.init(title: "Remove", destructive: true) { book.save(path) { $0.remove(site.name) } }]
            } sheet: {
                AddSite(costs: Self.costs(state.tool), blocked: network.off) { site, _ in book.save(path) { $0.set(site, on: false) } }
            }
            .disabled(known.doubted)
            Text("Counts for new chats. What you change in one chat stays in that chat, until you choose Always in \(name) there.")
                .font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.closesSheet { dismiss() }
            }
        }
        .padding(18).frame(width: 432)
    }
    /// What a blocked site costs the project's new chats.
    static func costs(_ tool: String) -> String {
        guard let why = PickerState.sitesRefused(tool) else { return "While one is blocked, ssh and a few other programs have no internet in new chats." }
        return "New \(Harness.named(tool).name) chats don’t start here while one is blocked. " + why
    }
}
