import SwiftUI

// Your Sites on a chat's Network page and in its project's sheet: one list, one switch a site, and Add Site….

extension NetworkWords {
    /// What is so of a site now, and whose word it is. `above`: the blocked site that has this one under it. `harness`: for one that
    /// is let through for it alone.
    static func site(_ stand: SiteStand, above: String? = nil, blocked: Bool, from: String? = nil, harness: String) -> String {
        if stand.here { return "On this Mac, always reached" }
        let now = switch stand.word {
        case .blocked: "Blocked"
        case _ where above != nil: "Blocked with \(NetName.cut(above ?? ""))"
        case .unsaid: blocked ? "Blocked, as everything else is" : "Not blocked now"
        case .allowed where !blocked: "Not blocked now"
        case .allowed(let whom): "Allowed" + (whom.isEmpty ? " for the browser" : whom.allSatisfy(\.commands) ? " for commands" : whom.contains(where: \.commands) ? "" : " for \(harness)") + (stand.shares ? ", with others at its provider" : "")
        }
        return [now, from].compactMap { $0 }.joined(separator: " · ")
    }
    /// Whose word a site is: the project's only once it is stored as that.
    /// `passes`: it is let through, which is kept nowhere but in the Keychain.
    static func from(_ project: String?, _ keeping: NetworkBook.Keeping, passes: Bool = false) -> String {
        guard let project else {
            guard passes else { return "this chat" }
            return switch keeping {
            case .kept: "this chat"
            case .waiting: "this chat, stored once your Keychain is open"
            case .unkept: "this chat, only until \(appName) quits"
            }
        }
        return switch keeping {
        case .kept: project
        case .waiting: "this chat, storing it for \(project)…"
        case .unkept: "\(project), only until \(appName) quits"
        }
    }
    static func noSites(blocked: Bool) -> String {
        blocked ? "None yet. Allow a site here while the rest stays blocked." : "None yet. Block a site here while the rest stays open."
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
    /// Under Block Internet in a project's sheet.
    static func project(blocked: Bool, lan: Bool, allowed: Int, shares: Bool = false) -> String {
        guard blocked else { return "New chats can use the internet." }
        guard allowed > 0 else { return lan ? "New chats reach only this Mac, the model on it and your network." : "New chats reach only this Mac and the model on it." }
        return "New chats reach \(shares ? "" : "only ")this Mac, its model" + (lan ? ", your network" : "") + " and \(allowed == 1 ? "the site" : "the \(allowed) sites") you allowed."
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
                // In this order: a tooltip takes the place of a hint before it, and the words under the switch would never be said.
                .help(help).accessibilityHint([line, help].filter { !$0.isEmpty }.joined(separator: " "))
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}
extension View {
    /// The quiet ground that a group of switches stands on.
    func networkGroup() -> some View { background(Color(nsColor: .quaternarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous)) }
}

extension SiteStand {
    var allowed: Bool { if case .allowed = word { true } else { false } }
    /// Whether it can be reached, which is what its switch says, whether the internet is blocked or not.
    func reached(blocked: Bool, above: String?) -> Bool {
        if here { return true }
        return switch word {
        case .blocked: false
        case .allowed: above == nil
        case .unsaid: !blocked && above == nil
        }
    }
}

/// The person's sites as a card, with the way to add one: a sign, what is so now, and a switch that is on for what can be
/// reached. Where a switch could do nothing there is none, and the words say why.
struct YourSites: View {
    struct Choice { let title: String; var destructive = false; let act: () -> Void }

    let stands: [SiteStand]
    /// The internet is blocked: a switch lets its site through, once the person has answered what that costs.
    let blocked: Bool
    /// Says of each whether it is the chat's or the project's.
    var whose = true
    var project: String? = nil
    let harness: String
    /// The blocked sites, which take the names under them with them.
    var off: Set<String> = []
    let set: (SiteStand, Bool) -> Void
    let question: (SiteStand, _ close: @escaping () -> Void) -> NetQuestion
    let choices: (SiteStand) -> [Choice]
    let sheet: () -> AddSite
    @State private var adding = false
    @State private var asked: String?
    @State private var over: String?

    var body: some View {
        // By name, so that none moves as it is switched, and what is always reached last.
        let rows = stands.filter { !$0.here } + stands.filter(\.here)
        VStack(alignment: .leading, spacing: 6) {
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
                    ForEach(rows) { stand in
                        if stand.id != rows.first?.id { Divider().padding(.leading, 38) }
                        row(stand)
                    }
                }
                .networkGroup()
            }
        }
    }
    private func above(_ stand: SiteStand) -> String? { off.filter { stand.name.hasSuffix("." + $0) }.max { $0.count < $1.count } }
    private func row(_ stand: SiteStand) -> some View {
        let above = above(stand), on = stand.reached(blocked: blocked, above: above), choices = choices(stand)
        let line = NetworkWords.site(stand, above: above, blocked: blocked, from: stand.here || !whose && stand.keeping == .kept ? nil : NetworkWords.from(stand.always ? project : nil, stand.keeping, passes: stand.allowed), harness: harness)
        // A name of this Mac that the person blocked needs no more than to be unblocked: nothing of it goes out.
        let asks = blocked && !LocalNames.here(stand.name)
        // Switched on it would stay blocked with the site above it, or can't be let through at all.
        let switches = !stand.here && (on || above == nil && (!asks || !NetAllowance.both(stand.name).isEmpty))
        return HStack(spacing: 10) {
            Image(systemName: stand.here ? "laptopcomputer" : on ? "checkmark.circle.fill" : "nosign").font(.system(size: stand.here ? 12 : 14))
                .foregroundStyle(on && blocked && !stand.here ? AnyShapeStyle(.tint) : AnyShapeStyle(ChatInk.secondary)).frame(width: 16).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(NetName.shown(stand.name)).font(.system(size: 13)).lineLimit(1).truncationMode(.head)
                Text(line).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
            }
            // The switch says both; without one the words speak for themselves.
            .accessibilityElement(children: .combine).accessibilityHidden(switches)
            Spacer(minLength: 0)
            if !choices.isEmpty {
                Menu { menu(choices) } label: { Image(systemName: "ellipsis").font(.system(size: 12)).frame(width: 18, height: 18).contentShape(Rectangle()) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(ChatInk.secondary).fixedSize()
                    .opacity(over == stand.id ? 1 : 0).accessibilityLabel("More for \(stand.name)")
            }
            if switches {
                let does = on ? "Block \(stand.name)" : asks ? "Allow \(stand.name)…" : "Unblock \(stand.name)"
                Toggle(stand.name, isOn: Binding(get: { on }, set: { on in if on, asks { asked = stand.id } else { set(stand, on) } })).toggleStyle(.switch).controlSize(.mini).labelsHidden()
                    .help(does).accessibilityHint("\(line). \(does)")
                    .panel(isPresented: Binding(get: { asked == stand.id }, set: { if !$0 { asked = nil } }), arrowEdge: .bottom) { question(stand) { asked = nil } }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .contentShape(Rectangle())
        .onHover { if $0 { over = stand.id } else if over == stand.id { over = nil } }
        .contextMenu { menu(choices) }
    }
    private func menu(_ choices: [Choice]) -> some View {
        ForEach(choices, id: \.title) { choice in Button(choice.title, role: choice.destructive ? .destructive : nil, action: choice.act) }
    }
    static var heading: some View {
        Text("Your Sites").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(ChatInk.secondary).accessibilityAddTraits(.isHeader)
    }
}

/// Add Site…: one field, which says as one types what it makes of it, whether the site is to be let through or blocked, and for whom.
struct AddSite: View {
    /// What it takes to let a site through, where the internet is blocked.
    struct Allows {
        /// Nothing can be blocked here, as for Codex.
        var only = false
        var harness: String
        /// Those that are let through already.
        var allowed: Set<String> = []
        var keeps = true
        let tryOut: (String) async -> NetTry
    }
    /// The project that Always is said for. Nil where there is no choice: in the project's own sheet, and in a chat without one.
    var project: String?
    /// What it costs, when it costs anything.
    var costs: String?
    /// The sites that are blocked already.
    var blocked: Set<String> = []
    /// Nil where nothing is to be let through: the internet is open.
    var allows: Allows?
    let add: (String, _ always: Bool) -> Void
    let allow: (String, _ always: Bool, _ shares: Bool) -> Void
    @State private var text: String
    @State private var always = false
    @State private var letting: Bool
    /// The person pressed Allow: the question goes on from there.
    @State private var trying = false
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss

    init(project: String? = nil, costs: String? = nil, blocked: Set<String> = [], allows: Allows? = nil, text: String = "",
         allow: @escaping (String, Bool, Bool) -> Void = { _, _, _ in }, add: @escaping (String, Bool) -> Void) {
        self.project = project
        self.costs = costs
        self.blocked = blocked
        self.allows = allows
        self.allow = allow
        self.add = add
        _text = State(initialValue: text)
        _letting = State(initialValue: allows != nil)
    }

    private var typed: NetSite.Typed { NetSite.typed(text) }
    private var site: String? { if case .site(let name) = typed { name } else { nil } }
    private var wrong: Bool { if case .no = typed { true } else { false } }
    /// Whether the button can be pressed: there is a site, and something changes.
    private var ready: Bool {
        guard let site else { return false }
        return letting ? !LocalNames.here(site) && !NetAllowance.both(site).isEmpty && allows?.allowed.contains(site) == false : !blocked.contains(site)
    }
    /// Under the field. `letting`: the site is to be let through.
    static func words(_ typed: NetSite.Typed, blocked: Set<String>, letting: Bool = false, allowed: Set<String> = []) -> String {
        switch typed {
        case .empty: letting ? "Such as github.com" : "Such as youtube.com"
        case .site(let name) where letting && LocalNames.here(name): "\(name) is on this Mac, so it is always reached."
        case .site(let name) where letting && allowed.contains(name): "\(name) is allowed already."
        case .site(let name) where letting && NetAllowance.both(name).isEmpty: "\(name) can’t be allowed by its name. For a device on your network, use Local Network."
        case .site(let name) where letting: "Allows \(name), with or without www. before it, and no other name under it."
        case .site(let name) where blocked.contains(name): "\(name) is blocked already."
        case .site(let name): "Blocks \(name) and everything under it, such as www.\(name)."
        case .unfinished(let words), .no(let words): words
        }
    }

    var body: some View {
        if trying, let site, let allows {
            NetQuestion(site: site, whom: NetAllowance.both(site), harness: allows.harness, project: project, keeps: allows.keeps, tryOut: allows.tryOut,
                        allow: { scope, shares in allow(site, scope == .always, shares) }, close: { dismiss() }, moment: .tries(always ? .always : .chat))
        } else { form }
    }
    private var form: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Add a Site").font(.headline).accessibilityAddTraits(.isHeader)
            if let allows, !allows.only {
                Picker("What to do with it", selection: $letting) {
                    Text("Allow").tag(true)
                    Text("Block").tag(false)
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            VStack(alignment: .leading, spacing: 4) {
                TextField("Site", text: $text, prompt: Text(letting ? "github.com" : "youtube.com")).textFieldStyle(.roundedBorder).labelsHidden()
                    .autocorrectionDisabled().focused($typing).onSubmit(act)
                Text(Self.words(typed, blocked: blocked, letting: letting, allowed: allows?.allowed ?? [])).font(.system(size: 11.5)).foregroundStyle(wrong ? ChatInk.critical : ChatInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let project {
                Picker(letting ? "Allowed in" : "Blocked in", selection: $always) {
                    Text("This chat").tag(false)
                    Text("Always in \(project)").tag(true)
                }
                .pickerStyle(.radioGroup).labelsHidden()
            }
            Text(letting ? "Anything the chat can read could be sent there. It counts " + (allows?.keeps == false ? "only until \(appName) quits." : "until you take it back.") : [NetworkWords.limits, costs].compactMap { $0 }.joined(separator: " ")).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(letting ? "Allow" : "Block", action: act).keyboardShortcut(.defaultAction).disabled(!ready)
            }
        }
        .padding(16).frame(width: 332)
        .onAppear { typing = true }
    }
    private func act() {
        guard ready, let site else { return }
        if letting { trying = true; return }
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
        let name = URL(fileURLWithPath: ProjectInstructions.owner(path)).lastPathComponent, stands = state.stands(project: path)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Network").font(.title2.bold())
                Spacer()
                Text(name).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            if known.doubted { SitesDoubt { book.settle(path, trust: $0) } }
            VStack(alignment: .leading, spacing: 0) {
                NetworkSwitch(title: "Block Internet", line: NetworkWords.project(blocked: blocked, lan: known.network.lan == true, allowed: stands.count(where: \.allowed), shares: stands.contains(where: \.shares)), help: NetworkWords.blockHelp, on: blocked) { on in
                    book.save(path) { $0.blocked = on == state.network.newChat.blocked ? nil : on }
                }
                Divider().padding(.leading, 12)
                // As on a chat's page: with the internet blocked there is nothing to skip.
                if blocked {
                    NetworkSwitch(title: "Local Network", line: NetworkWords.lan(on: known.network.lan == true, blocked: true), help: NetworkWords.lanHelp, on: known.network.lan == true) { on in
                        book.save(path) { $0.lan = on ? true : nil }
                    }
                } else {
                    NetworkSwitch(title: NetworkWords.skip, line: NetworkWords.skip(on: quiet, wait: nil, blocked: false, harness: state.tool, name: state.harness.name), help: NetworkWords.skipHelp, on: quiet) { on in
                        book.save(path) { $0.quiet = on == state.network.newChat.quiet ? nil : on }
                    }
                }
            }
            .networkGroup().disabled(known.doubted)
            YourSites(stands: stands, blocked: blocked, whose: false, project: name, harness: Harness.named(state.tool).name, off: network.off) { stand, on in
                book.save(path) { $0.set(stand.name, on: on) }
            } question: { stand, close in
                NetQuestion(site: stand.name, whom: NetAllowance.both(stand.name), harness: Harness.named(state.tool).name, project: name, projectOnly: true, keeps: book.keepingChats != .unkept, tryOut: state.tryOut,
                            allow: { _, shares in state.allow(NetAllowance.both(stand.name), project: path, shares: shares) }, close: close)
            } choices: { stand in
                [.init(title: "Remove", destructive: true) { state.takeBack(stand.name, project: path) }]
            } sheet: {
                let allows = AddSite.Allows(harness: Harness.named(state.tool).name, allowed: Set(stands.filter(\.allowed).map(\.name)), keeps: book.keepingChats != .unkept, tryOut: state.tryOut)
                return AddSite(costs: Self.costs(state.tool), blocked: network.off, allows: blocked ? allows : nil,
                               allow: { site, _, shares in state.allow(NetAllowance.both(site), project: path, shares: shares) },
                               add: { site, _ in book.save(path) { $0.set(site, on: false) } })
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
