import SwiftUI

// Your Sites on a chat's Network page, in its project's sheet and in the popover on the project's page: one list, one switch a
// site, and Add Site….

extension NetworkWords {
    /// What is so of a site now, and whose word it is. `above`: the blocked site that has this one under it. `harness`: for one that
    /// is let through for it alone.
    /// `blocks`: single sites can be blocked there, a name of this Mac too.
    static func site(_ stand: SiteStand, above: String? = nil, blocked: Bool, from: String? = nil, harness: String, blocks: Bool = true) -> String {
        if stand.here, above == nil { return blocks ? "On this Mac, not blocked" : "On this Mac, always reached" }
        let now = switch stand.word {
        case .blocked where stand.own: "Blocked by its name"
        // Also one that is blocked itself: it is why its switch isn't there.
        case _ where above != nil: "Blocked with \(NetName.cut(above ?? ""))"
        case .blocked: "Blocked"
        case .unsaid: blocked ? "Blocked, as everything else is" : "Not blocked now"
        case .allowed where !blocked: "Not blocked now"
        case .allowed(let whom): "Allowed" + only(whom, harness) + (stand.shares ? ", with others at its provider" : "")
        }
        return [now, from].compactMap { $0 }.joined(separator: " · ")
    }
    /// For whom a site is let through, where that isn't everybody.
    static func only(_ whom: Set<NetAllowance>, _ harness: String) -> String {
        whom.isEmpty ? " for the browser" : whom.allSatisfy(\.commands) ? " for commands" : whom.contains(where: \.commands) ? "" : " for \(harness)"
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
    static func limits(_ site: String?) -> String { site.map(LocalNames.leads) == true ? limitsHere : limits }
    static let limits = "A program that sets out to can find a way round. Only Block Internet stops everything."
    /// The same for a name of this Mac: its server is on this Mac, which neither shuts, and `/etc/hosts` is read by every program.
    static let limitsHere = "Only by its name: a program that asks for 127.0.0.1 still gets there, with Block Internet too."
    /// Under the list: what doesn't hold yet, or what no longer works. Nil when there is nothing to say.
    /// `enclosed`: the chat's programs run in the sandbox with nothing left to hold them there.
    static func held(_ chat: ChatSites, enclosed: Bool, holds: Bool, wait: NetworkWait?, blocked: Bool, over: Bool) -> String? {
        if over || blocked { return nil }
        if !holds { return "Most programs can’t reach a blocked site any more. ssh and a few others still can, until " + (wait?.ends == true ? "the reply has ended." : "the chat starts again.") }
        if !chat.off.isEmpty { return "While a site is blocked, ssh and a few other programs have no internet in this chat." }
        guard enclosed else { return nil }
        return wait == nil ? "Nothing is blocked any more, but ssh and a few other programs need a restart to get online."
            : "Nothing is blocked any more. ssh and a few other programs get online " + (wait?.ends == true ? "from the next message on." : "once the chat starts again.")
    }
    /// Under Block Internet in a project's sheet.
    static func project(blocked: Bool, lan: Bool, allowed: Int, shares: Bool = false) -> String {
        guard blocked else { return "New chats can use the internet." }
        guard allowed > 0 else { return lan ? "New chats reach only this Mac, the model on it and your network." : "New chats reach only this Mac and the model on it." }
        return "New chats reach \(shares ? "" : "only ")this Mac, its model" + (lan ? ", your network" : "") + " and \(allowed == 1 ? "the site" : "the \(allowed) sites") you allowed."
    }
    static let closed = "Off. Keep to This Folder closes the internet all the same."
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
    /// What lets another address in its place through: for the same ones as this one, and no one else. Nil where this one isn't let
    /// through, and for a name of this Mac, which needs no word.
    func pass(for name: String, shares: Bool) -> SitePass? {
        guard case .allowed(let whom) = word, !LocalNames.leads(name) else { return nil }
        return SitePass(commands: whom.contains(where: \.commands), harness: whom.contains { !$0.commands }, browser: whom.isEmpty, shares: shares)
    }
    var allowed: Bool { if case .allowed = word { true } else { false } }
    /// Whether it can be reached, which is what its switch says, whether the internet is blocked or not.
    func reached(blocked: Bool, above: String?) -> Bool {
        if here { return above == nil }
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
    /// `asks`: the question comes first, at the row.
    struct Choice { let title: String; var destructive = false; var asks = false; let act: () -> Void }

    let stands: [SiteStand]
    /// The internet is blocked: a switch lets its site through, once the person has answered what that costs.
    let blocked: Bool
    /// Says of each whether it is the chat's or the project's.
    var whose = true
    var project: String? = nil
    let harness: String
    /// The blocked sites, which take the names under them with them.
    var off: Set<String> = []
    /// In a popover: the names with their switches alone, on its own ground. The menu and Add Site… are in the project's sheet.
    var flat = false
    /// Single sites can be blocked: one that is reached has a switch, and not only one that was let through.
    var blocks = true
    /// Blocking one asks first, as the chat starts again for it.
    var asksBlock = false
    /// The switch. Off, a site that is let through beside Block Internet is let through no longer, and that is all.
    let set: (SiteStand, Bool) -> Void
    /// Block in the menu: the site is blocked for itself, whatever Block Internet says.
    var block: ((SiteStand) -> Void)?
    /// `always`: it is to be let through in the project's other chats too, and not only here.
    let question: (SiteStand, _ always: Bool, _ close: @escaping () -> Void) -> NetQuestion
    let choices: (SiteStand) -> [Choice]
    /// Change Address…: the field of Add Site… with the site in it.
    var change: ((SiteStand) -> AddSite)?
    let sheet: () -> AddSite
    @State private var adding = false
    @State private var asked: Asked?
    struct Asked: Equatable { var id: String; var always = false }
    @State private var changing: String?
    @State private var over: String?
    /// How often a name server on this Mac has said where one of these leads.
    @State private var looked = 0

    var body: some View {
        let _ = looked
        // By name, so that none moves as it is switched, and this Mac's last.
        let rows = stands.filter { !$0.own } + stands.filter(\.own)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Self.heading
                Spacer(minLength: 8)
                if !flat {
                    Button("Add Site…") { adding = true }.controlSize(.small)
                        .panel(isPresented: $adding, arrowEdge: .bottom) { sheet() }
                }
            }
            .padding(.horizontal, flat ? 14 : 4)
            if rows.isEmpty {
                Text(flat ? "None yet" : NetworkWords.noSites(blocked: blocked)).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).padding(.horizontal, flat ? 14 : 4)
            } else if flat {
                VStack(alignment: .leading, spacing: 0) { ForEach(rows) { row($0) } }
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
        .task(id: stands.map(\.name)) { for name in stands.map(\.name) where LocalNames.asks(name) { await LocalNames.look(name); looked += 1 } }
    }
    private func above(_ stand: SiteStand) -> String? { off.filter { stand.name.hasSuffix("." + $0) }.max { $0.count < $1.count } }
    private func row(_ stand: SiteStand) -> some View {
        let above = above(stand), on = stand.reached(blocked: blocked, above: above), choices = choices(stand)
        let line = NetworkWords.site(stand, above: above, blocked: blocked, from: stand.here || !whose && stand.keeping == .kept ? nil : NetworkWords.from(stand.always ? project : nil, stand.keeping, passes: stand.allowed), harness: harness, blocks: blocks)
        // A name of this Mac that the person blocked needs no more than to be unblocked: nothing of it goes out.
        let asks = blocked && !LocalNames.leads(stand.name)
        // Switched on it would stay blocked with the site above it, or can't be let through at all.
        let switches = on ? blocks || stand.allowed && blocked : above == nil && (!asks || !NetAllowance.both(stand.name).isEmpty)
        let turn = { (on: Bool) in if on, asks { asked = Asked(id: stand.id) } else { set(stand, on) } }
        // In the words of the rows under Stopped and Went Out. Where the switch only takes back what was allowed, Block is there beside it.
        let step = !switches || on && blocks ? nil : Choice(title: on ? "Block Again" : asks ? "Allow…" : "Unblock") { turn(!on) }
        let bars = !blocks || !switches || stand.word == .blocked ? nil : Choice(title: asksBlock ? "Block…" : "Block") { (block ?? { set($0, false) })(stand) }
        let items = flat ? [] : [step, bars, change == nil ? nil : Choice(title: "Change Address…") { changing = stand.id }].compactMap { $0 } + choices
        return HStack(spacing: 10) {
            if !flat { Image(systemName: stand.here && on ? "laptopcomputer" : on ? "checkmark.circle.fill" : "nosign").font(.system(size: stand.here ? 12 : 14))
                .foregroundStyle(on && blocked && !stand.here ? AnyShapeStyle(.tint) : AnyShapeStyle(ChatInk.secondary)).frame(width: 16).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: 1) {
                Text(NetName.shown(stand.name)).font(.system(size: 13)).lineLimit(1).truncationMode(.head)
                Text(line).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
            }
            // The switch says both; without one the words speak for themselves.
            .accessibilityElement(children: .combine).accessibilityHidden(switches)
            Spacer(minLength: 0)
            if !items.isEmpty {
                Menu { menu(items, stand) } label: { Image(systemName: "ellipsis").font(.system(size: 12)).frame(width: 18, height: 18).contentShape(Rectangle()) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).foregroundStyle(ChatInk.secondary).fixedSize()
                    .opacity(over == stand.id || changing == stand.id || asked == Asked(id: stand.id, always: true) ? 1 : 0).accessibilityLabel("More for \(stand.name)")
                    .panel(isPresented: Binding(get: { changing == stand.id }, set: { if !$0 { changing = nil } }), arrowEdge: .bottom) { change?(stand) }
                    // On a view of its own: of two on one view only one may open.
                    .background(Color.clear.panel(isPresented: Binding(get: { asked == Asked(id: stand.id, always: true) }, set: { if !$0 { asked = nil } }), arrowEdge: .bottom) { question(stand, true) { asked = nil } })
            }
            if switches {
                let does = on ? blocked && stand.allowed ? "Block \(stand.name) Again" : "Block \(stand.name)" : asks ? "Allow \(stand.name)…" : "Unblock \(stand.name)"
                Toggle(stand.name, isOn: Binding(get: { on }, set: turn)).toggleStyle(.switch).controlSize(.mini).labelsHidden()
                    .help(does).accessibilityHint("\(line). \(does)")
                    .panel(isPresented: Binding(get: { asked == Asked(id: stand.id) }, set: { if !$0 { asked = nil } }), arrowEdge: .bottom) { question(stand, false) { asked = nil } }
            }
        }
        .padding(.horizontal, flat ? 14 : 12).padding(.vertical, flat ? 6 : 8)
        .contentShape(Rectangle())
        .onHover { if $0 { over = stand.id } else if over == stand.id { over = nil } }
        .contextMenu { menu(items, stand) }
    }
    @ViewBuilder private func menu(_ items: [Choice], _ stand: SiteStand) -> some View {
        ForEach(items.filter { !$0.destructive }, id: \.title) { choice in Button(choice.title) { if choice.asks { asked = Asked(id: stand.id, always: true) } else { choice.act() } } }
        Divider()
        ForEach(items.filter(\.destructive), id: \.title) { choice in Button(choice.title, role: .destructive, action: choice.act) }
    }
    static var heading: some View {
        Text("Your Sites").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(ChatInk.secondary).accessibilityAddTraits(.isHeader)
    }
}

/// Another address for a site of the list. The person's word on it goes with it: blocked or not, or let through, and for whom.
@MainActor struct SiteChange {
    let stand: SiteStand
    /// The whole list: two sites don't become one, and names under a blocked one are blocked with it.
    var stands: [SiteStand] = []
    /// The internet is blocked.
    var blocked = false
    let act: (_ name: String, _ always: Bool, _ shares: Bool) -> Void

    var whom: Set<NetAllowance>? { if case .allowed(let whom) = stand.word { whom } else { nil } }
    /// The new address is let through, so it is asked about and tried like any other.
    func asks(_ name: String) -> Bool { whom != nil && !LocalNames.leads(name) }
    private func above(_ name: String) -> String? { stands.filter { $0.word == .blocked && $0.name != stand.name && name.hasSuffix("." + $0.name) }.map(\.name).max { $0.count < $1.count } }
    /// The sites that the old address kept shut with it, although they are let through.
    private func freed(_ name: String) -> [String] {
        guard blocked, stand.word == .blocked else { return [] }
        return stands.filter { $0.allowed && $0.name.hasSuffix("." + stand.name) && !$0.name.hasSuffix("." + name) && above($0.name) == nil }.map(\.name)
    }
    /// Why an address can't take the old one's place. Nil when it can.
    func problem(_ name: String, refuses: (String) -> Bool) -> String? {
        if name == stand.name { return "This is the address as it is now." }
        if stands.contains(where: { $0.name == name }) { return "\(NetName.cut(name)) is in the list already." }
        guard asks(name) else { return nil }
        return AddSite.refused(name, above: above(name), refuses: refuses)
    }
    /// Under the field: what becomes of the new address, and of the old one, which the person's word no longer holds for.
    func words(_ name: String, harness: String) -> String {
        let old = NetName.cut(stand.name), new = NetName.cut(name), own = LocalNames.leads(name)
        switch stand.word {
        case .blocked:
            let freed = freed(name), again = freed.isEmpty ? nil : freed.count == 1 ? "\(NetName.cut(freed[0])) is allowed again." : "\(freed.count) sites under it are allowed again."
            return ["Blocks \(new) and everything under it.", blocked && !stand.own ? "\(old) is then blocked by Block Internet alone." : "\(old) is no longer blocked.", again].compactMap { $0 }.joined(separator: " ")
        case .allowed(let whom):
            return (own ? "\(new) is on this Mac, so it is reached without being allowed." : "Allows \(new)\(NetworkWords.only(whom, harness)), with or without www. before it, and no other name under it.") + " \(old) is no longer allowed."
        case .unsaid:
            return "Takes the place of \(old). " + (above(name).map { "It is blocked with \(NetName.cut($0))." } ?? (own ? "It is on this Mac, and not blocked." : blocked ? "It is blocked, as everything else is." : "It is not blocked."))
        }
    }
}

/// Add Site…: one field, which says as one types what it makes of it, whether the site is to be let through or blocked, and for whom.
/// Change Address… is the same field, with a site of the list in it.
struct AddSite: View {
    /// What it takes to let a site through, where the internet is blocked.
    struct Allows {
        /// Nothing can be blocked here, as for Codex.
        var only = false
        var harness: String
        /// Those that are let through already.
        var allowed: Set<String> = []
        var keeps = true
        /// A site that no chat is let through to: a cloud model runs there.
        var refuses: (String) -> Bool = { _ in false }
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
    var change: SiteChange?
    let add: (String, _ always: Bool) -> Void
    let allow: (String, _ always: Bool, _ shares: Bool) -> Void
    @State private var text: String
    @State private var always = false
    @State private var letting: Bool
    /// The person pressed Allow: the question goes on from there.
    @State private var trying = false
    @State private var looked = 0
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss

    init(project: String? = nil, costs: String? = nil, blocked: Set<String> = [], allows: Allows? = nil, change: SiteChange? = nil, text: String? = nil,
         allow: @escaping (String, Bool, Bool) -> Void = { _, _, _ in }, add: @escaping (String, Bool) -> Void) {
        self.project = project
        self.costs = costs
        self.blocked = blocked
        self.allows = allows
        self.change = change
        self.allow = allow
        self.add = add
        _text = State(initialValue: text ?? change?.stand.name ?? "")
        _always = State(initialValue: project != nil && change?.stand.always == true)
        _letting = State(initialValue: change == nil && allows != nil)
    }

    private var typed: NetSite.Typed { NetSite.typed(text) }
    private var site: String? { _ = looked; return if case .site(let name) = typed { name } else { nil } }
    private var wrong: Bool { if case .no = typed { true } else { false } }
    /// Whether the button can be pressed: there is a site, and something changes.
    private var ready: Bool {
        guard let site else { return false }
        if let change { return change.problem(site, refuses: refuses) == nil }
        return letting ? !LocalNames.leads(site) && allows?.allowed.contains(site) == false && Self.refused(site, above: above(site), refuses: refuses) == nil : !blocked.contains(site)
    }
    private var refuses: (String) -> Bool { allows?.refuses ?? { _ in false } }
    private func above(_ name: String) -> String? { blocked.filter { name.hasSuffix("." + $0) }.max { $0.count < $1.count } }
    /// Why a site can't be let through, whatever is said to the question. Nil when it can.
    static func refused(_ name: String, above: String?, refuses: (String) -> Bool) -> String? {
        if NetAllowance.both(name).isEmpty { return "\(NetName.cut(name)) can’t be allowed by its name. For a device on your network, use Local Network." }
        if let above { return NetworkWords.under(above) }
        return refuses(name) ? NetworkWords.cloud : nil
    }
    private var said: String {
        if let change { return if let site { change.problem(site, refuses: refuses) ?? change.words(site, harness: allows?.harness ?? "") } else if typed == .empty { "Its new address, such as example.com" } else { Self.words(typed, blocked: []) } }
        return Self.words(typed, blocked: blocked, letting: letting, allowed: allows?.allowed ?? [], refuses: refuses)
    }
    /// Under the field. `letting`: the site is to be let through.
    static func words(_ typed: NetSite.Typed, blocked: Set<String>, letting: Bool = false, allowed: Set<String> = [], refuses: (String) -> Bool = { _ in false }) -> String {
        let above = { (name: String) in blocked.filter { name.hasSuffix("." + $0) }.max { $0.count < $1.count } }
        return switch typed {
        case .empty: letting ? "Such as github.com" : "Such as youtube.com"
        case .site(let name) where letting && LocalNames.leads(name): "\(name) is on this Mac" + (blocked.contains(name) || above(name) != nil ? ", and you blocked it. Its switch in the list lets it go." : ", so it is reached without being allowed.")
        case .site(let name) where letting && allowed.contains(name): "\(name) is allowed already."
        case .site(let name) where letting: refused(name, above: above(name), refuses: refuses) ?? "Allows \(name), with or without www. before it, and no other name under it."
        case .site(let name) where blocked.contains(name): "\(name) is blocked already."
        case .site(let name): "Blocks \(name) and everything under it, such as www.\(name)."
        case .unfinished(let words), .no(let words): words
        }
    }

    var body: some View {
        if trying, let site, let change, let whom = change.whom, let allows {
            NetQuestion(site: site, browser: whom.isEmpty, whom: Set(whom.compactMap { NetAllowance(host: site, commands: $0.commands) }), harness: allows.harness, project: project, keeps: allows.keeps, tryOut: allows.tryOut,
                        allow: { scope, shares in change.act(site, scope == .always, shares) }, close: { dismiss() }, moment: .tries(always ? .always : .chat))
        } else if trying, let site, let allows {
            NetQuestion(site: site, whom: NetAllowance.both(site), harness: allows.harness, project: project, keeps: allows.keeps, tryOut: allows.tryOut,
                        allow: { scope, shares in allow(site, scope == .always, shares) }, close: { dismiss() }, moment: .tries(always ? .always : .chat))
        } else { form }
    }
    private var form: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(change == nil ? "Add a Site" : "Change Address").font(.headline).accessibilityAddTraits(.isHeader)
            if change == nil, let allows, !allows.only {
                Picker("What to do with it", selection: $letting) {
                    Text("Allow").tag(true)
                    Text("Block").tag(false)
                }
                .pickerStyle(.segmented).labelsHidden()
            }
            VStack(alignment: .leading, spacing: 4) {
                TextField("Site", text: $text, prompt: Text(letting ? "github.com" : "youtube.com")).textFieldStyle(.roundedBorder).labelsHidden()
                    .autocorrectionDisabled().focused($typing).onSubmit(act)
                Text(said).font(.system(size: 11.5)).foregroundStyle(wrong ? ChatInk.critical : ChatInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let project {
                Picker(change != nil ? "Changed in" : letting ? "Allowed in" : "Blocked in", selection: $always) {
                    Text("This chat").tag(false)
                    Text("Always in \(project)").tag(true)
                }
                .pickerStyle(.radioGroup).labelsHidden()
            }
            if let foot { Text(foot).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(sends ? "Allow" : change != nil ? "Change" : "Block", action: act).keyboardShortcut(.defaultAction).disabled(!ready)
            }
        }
        .padding(16).frame(width: 332)
        .onAppear { typing = true }
        .task(id: site) { if let site, LocalNames.asks(site) { await LocalNames.look(site); looked += 1 } }
    }
    /// The button lets something out: the question goes on from there.
    private var sends: Bool { change.map { change in site.map(change.asks) ?? (change.whom != nil) } ?? letting }
    /// What it costs. A block that only moves costs nothing new.
    private var foot: String? {
        if sends { return "Anything the chat can read could be sent there. It counts " + (allows?.keeps == false ? "only until \(appName) quits." : "until you take it back.") }
        if let change { return change.stand.word == .blocked && site.map(LocalNames.leads) == true ? NetworkWords.limitsHere : nil }
        return [NetworkWords.limits(site), costs].compactMap { $0 }.joined(separator: " ")
    }
    private func act() {
        guard ready, let site else { return }
        if sends { trying = true; return }
        if let change { change.act(site, always, false) } else { add(site, always) }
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

/// The switches of a project's new chats: Block Internet, and what goes with it. Each counts as it is switched. In the project's
/// sheet, and in the popover on its page (`flat`), which has a ground of its own.
struct ProjectSwitches: View {
    let state: PickerState
    let path: String
    var flat = false

    var body: some View {
        let book = state.networks, known = book.of(path), stands = state.stands(project: path)
        let blocked = known.network.blocked ?? state.network.newChat.blocked, quiet = known.network.quiet ?? state.network.newChat.quiet
        // Codex kept to its folder has no internet either way: then the lines say so, as the tray does.
        let closed = !blocked && ProjectSetting.closed(state, path)
        let both = VStack(alignment: .leading, spacing: 0) {
            NetworkSwitch(title: "Block Internet", line: closed ? NetworkWords.closed : NetworkWords.project(blocked: blocked, lan: known.network.lan == true, allowed: stands.count(where: \.allowed), shares: stands.contains(where: \.shares)), help: NetworkWords.blockHelp, on: blocked) { on in
                book.save(path) { $0.blocked = on == state.network.newChat.blocked ? nil : on }
            }
            if !flat { Divider().padding(.leading, 12) }
            // As on a chat's page: with the internet blocked there is nothing to skip.
            if blocked {
                NetworkSwitch(title: "Local Network", line: NetworkWords.lan(on: known.network.lan == true, blocked: true), help: NetworkWords.lanHelp, on: known.network.lan == true) { on in
                    book.save(path) { $0.lan = on ? true : nil }
                }
            } else {
                NetworkSwitch(title: NetworkWords.skip, line: NetworkWords.skip(on: quiet, wait: nil, blocked: false, closed: closed, harness: state.tool, name: state.harness.name), help: NetworkWords.skipHelp, on: quiet) { on in
                    book.save(path) { $0.quiet = on == state.network.newChat.quiet ? nil : on }
                }
            }
        }
        if flat { both.padding(.horizontal, 2) } else { both.networkGroup() }
    }
}

/// A project's sites with their switches, in the same two places.
struct ProjectSites: View {
    let state: PickerState
    let path: String
    var flat = false

    var body: some View {
        let book = state.networks, known = book.of(path), network = book.doubted(path) ?? known.network, blocked = known.network.blocked ?? state.network.newChat.blocked
        let name = URL(fileURLWithPath: ProjectInstructions.owner(path)).lastPathComponent, stands = state.stands(project: path)
        let allows = AddSite.Allows(harness: Harness.named(state.tool).name, allowed: Set(stands.filter(\.allowed).map(\.name)), keeps: book.keepingChats != .unkept, refuses: { state.network.refuses?($0) == true }, tryOut: state.tryOut)
        YourSites(stands: stands, blocked: blocked, whose: false, project: name, harness: Harness.named(state.tool).name, off: network.off, flat: flat) { stand, on in
            book.save(path) { if !on, blocked, stand.allowed { $0.takeBack(stand.name) } else { $0.set(stand.name, on: on) } }
        } block: { stand in
            book.save(path) { $0.set(stand.name, on: false) }
        } question: { stand, _, close in
            NetQuestion(site: stand.name, whom: NetAllowance.both(stand.name), harness: Harness.named(state.tool).name, project: name, projectOnly: true, keeps: book.keepingChats != .unkept, tryOut: state.tryOut,
                        allow: { _, shares in state.allow(NetAllowance.both(stand.name), project: path, shares: shares) }, close: close)
        } choices: { stand in
            [.init(title: "Remove", destructive: true) { state.takeBack(stand.name, project: path) }]
        } change: { stand in
            AddSite(allows: allows, change: .init(stand: stand, stands: stands, blocked: blocked) { name, _, shares in state.change(stand, to: name, project: path, shares: shares) }) { _, _ in }
        } sheet: {
            AddSite(costs: NetworkSheet.costs(state.tool), blocked: network.off, allows: blocked ? allows : nil,
                    allow: { site, _, shares in state.allow(NetAllowance.both(site), project: path, shares: shares) },
                    add: { site, _ in book.save(path) { $0.set(site, on: false) } })
        }
    }
}

/// The whole of a project's Network: what its new chats start with, and the list of its sites with all that can be done with one.
struct NetworkSheet: View {
    let state: PickerState
    let path: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let book = state.networks, known = book.of(path), name = URL(fileURLWithPath: ProjectInstructions.owner(path)).lastPathComponent
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Network").font(.title2.bold())
                Spacer()
                Text(name).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            if known.doubted { SitesDoubt { book.settle(path, trust: $0) } }
            ProjectSwitches(state: state, path: path).disabled(known.doubted)
            ProjectSites(state: state, path: path).disabled(known.doubted)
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
