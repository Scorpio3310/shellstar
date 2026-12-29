import SwiftUI
import AppKit

// The Network page of the pane beside a chat. It answers in the order a person asks: a sentence says whether anything
// leaves this Mac, a card has the switches that decide it, another the person's own sites, and then come the parts of what
// happened, each a card: what was stopped, with Allow… on each row, what went out, with Block…, and in one line that opens what
// stayed on this Mac. All connections to one site for one reason are one row (NetworkPlaces.swift). Orange is only for what the
// person should look at.

// MARK: The answer

/// Whether anything leaves this Mac, in a headline and a line under it.
struct NetworkAnswer: Equatable {
    var title: String
    var line: String
    /// The person should look: said in the warning colour.
    var looks = false
    /// What the words don't cover, in the tooltip.
    var help = ""

    /// `place`: where the chat's model runs when that is not on this Mac, also before anything went there. `allowed`: the
    /// sites the person lets through although the rest is blocked. `whose`: for what they did, as "for this chat", where that is
    /// the same for all of them. `keeps`: all of it is stored, and counts after a quit too. `shares`: those whose provider can't be held to them, so that others can be reached as well.
    /// `over`: the chat's program has ended, as after a block that it could not go on from by itself.
    /// `shut`: how many sites the person blocked while the rest is open. `lan`: the local network is open while the internet is not.
    /// `outside`: what the chat started that runs outside its sandbox, or with nothing blocked, outside its tree. `looked`: somebody
    /// has looked for that since the block. `certain`: the app knows of all of it.
    /// `untraced`: a connection may have been the chat's that nobody could tell the program of.
    /// `earlier`: its conversation is older than its row, as after a quit. What that reached before is known of no more, so nothing is said of it.
    init(_ summary: NetSummary, blocked: Bool, unheld: String? = nil, watched: Bool = true, problem: String? = nil, place: String? = nil, allowed: [String] = [], whose: String? = nil, keeps: Bool = true, shares: [String] = [], shut: Int = 0, lan: Bool = false, over: Bool = false,
         outside: [NetStray] = [], looked: Bool = true, certain: Bool = true, untraced: Bool = false, earlier: Bool = false) {
        let reached = summary.hosts - summary.near + summary.pane, near = summary.near + summary.paneNear, own = summary.hosts > 0
        let stopped = summary.blocked == 0 ? nil : summary.blocked == 1 ? "1 attempt was stopped." : "\(summary.blocked) attempts were stopped."
        // What the browser beside the chat carried nobody here sees, as its pages go around the chat's proxy.
        let bytes = NetBytes.both(sent: summary.sent, received: summary.received) + (summary.browsed ? ", without its browser." : ".")
        func sites(_ count: Int) -> String { count == 1 ? "1 site was reached" : "\(count) sites were reached" }
        let devices = near == 0 ? nil : near == 1 ? "1 device on your network too." : "\(near) devices on your network too."
        // Nobody but that server knows how much went where.
        let search = summary.searches == 0 ? nil : summary.searches == 1 ? "1 web search" : "\(summary.searches) web searches", by = summary.searcher.map { "by \($0)" } ?? "by the model’s server"
        let held = shut == 0 ? nil : shut == 1 ? "1 site is blocked." : "\(shut) sites are blocked."
        func said(_ parts: String?...) -> String { parts.compactMap { $0 }.joined(separator: " ") }
        // The chat's own programs count wherever they run. One that others use too, or that may be another chat's, does not.
        let apart = outside.filter { !$0.counted }
        let left = apart.count == 1 ? "\(apart[0].name) was left running and isn’t counted." : apart.count > 1 ? "\(apart.count) programs were left running and aren’t counted."
            : !certain && !outside.isEmpty ? "Other programs that were left running may not be counted." : nil
        // With none known, the doubt stands in the tooltip and in what the title promises, not as a line about programs that nobody saw.
        let doubt = untraced ? "A program that ran for only a moment reached another computer, and nobody saw whether it was this chat’s."
            : certain || left != nil ? "" : "A program that was left running may not be counted: macOS doesn’t say which ones are this chat’s."
        let since = earlier ? " since this chat was opened" : ""
        if blocked, let unheld {
            title = "This chat doesn’t start"
            line = "\(unheld) can’t be kept off the internet. Switch Block Internet off to start it."
            looks = true
        } else if let place = summary.modelHost ?? place {
            title = "Your prompts leave this Mac"
            line = "The model runs at \(place). What the chat reads and writes goes there"
                + (summary.modelHostSent > 0 ? ": \(NetBytes.text(summary.modelHostSent)) so far." : ".")
            looks = true
        } else if blocked || shut > 0, !outside.isEmpty {
            let sure = outside.filter { !$0.unclear }, unclear = outside.count - sure.count
            if sure.isEmpty {
                title = (unclear == 1 ? "A program" : "\(unclear) programs") + " that may be this chat’s can reach " + (blocked ? "the internet" : "blocked sites")
                line = "Nobody saw which chat started \(unclear == 1 ? "it" : "them")."
            } else {
                title = (sure.count == 1 ? sure[0].name : "\(sure.count) programs of this chat") + " can still reach " + (blocked ? "the internet" : "blocked sites")
                line = said("\(sure.count == 1 ? "It was" : "They were") started before \(blocked ? "Block Internet was switched on" : "the first site was blocked").",
                            unclear == 0 ? nil : "\(unclear) more may be this chat’s.")
            }
            looks = true
        } else if blocked, !looked || !certain {
            title = "The internet is blocked" + (allowed.isEmpty ? "" : allowed.count == 1 ? ", except for \(NetName.cut(allowed[0]))" : ", except for \(allowed.count) sites")
            line = said(looked ? "macOS doesn’t say whether a program from before still runs without the block." : "Looking for programs that still run from before.", Self.others(shares, of: allowed), stopped)
        } else if blocked, !allowed.isEmpty {
            let one = allowed.count == 1, sites = one ? NetName.cut(allowed[0]) : "\(allowed.count) sites"
            // Only what is so: with a provider that answers for its other sites, those can be reached as well.
            title = (shares.isEmpty ? "Only " : "") + sites + (lan ? " and your network" : "") + " can be reached"
            line = said(Self.others(shares, of: allowed),
                        "You allowed \(one ? "it" : "them")" + (whose.map { " " + $0 } ?? "")
                            + (keeps ? ", until you take \(one ? "it" : "them") back." : ", only until \(appName) quits."), stopped)
        } else if blocked {
            title = lan ? "Nothing goes to the internet" : "Nothing leaves this Mac"
            help = "Not covered: a container or a service that the chat started before."
            // What was reached before the chat was blocked stays in the list.
            let known = [reached > 0 ? sites(reached) + " before." : nil, search.map { "\($0) went out before." }].compactMap { $0 }, before = known.isEmpty ? nil : known.joined(separator: " ")
            line = over ? said("The chat is stopped, and starts blocked.", stopped) : !watched ? "What the chat tries is not listed, as it runs without a proxy of its own."
                : stopped == nil && before == nil ? (lan ? "The chat reaches only this Mac, the model on it and your network." : "The chat reaches only this Mac and the model on it.")
                : said(stopped, before)
        } else if !watched || problem != nil {
            title = "Not watched"
            line = said("What this chat sends can’t be shown" + (problem.map { ": " + Self.sentence($0) } ?? ". Watch Network Traffic in Settings › Chats counts for new chats."), summary.browsed ? "Where its browser went is below." : nil)
            looks = true
        } else if reached > 0 {
            title = sites(reached)
            help = doubt
            line = said(own ? bytes : "By the browser beside the chat.", devices, search.map { "\($0) went out \(by) too." }, left, held ?? (summary.modelLeft ? "Earlier prompts went to a model elsewhere." : "The model runs on this Mac."))
        } else if near > 0 {
            title = "Only your network was reached" + since
            help = doubt
            line = said(near == 1 ? "1 device," : "\(near) devices,", own ? bytes : "by the browser beside the chat.", search.map { "\($0) went out \(by) too." }, held)
        } else if let search {
            title = search + " went out"
            help = doubt
            line = said(by.prefix(1).uppercased() + by.dropFirst() + ", for this chat. The chat’s own programs reached nothing.", left, held)
        } else if summary.unanswered > 0 {
            // It was tried, so that nothing left is not said.
            title = "Nothing was reached" + since
            help = doubt
            line = said(summary.unanswered == 1 ? "1 address didn’t answer." : "\(summary.unanswered) addresses didn’t answer.", left, held)
        } else {
            title = (left == nil && certain && !untraced ? "Nothing has left this Mac" : "Nothing is known to have left this Mac") + since
            help = doubt
            line = left ?? held ?? (summary.modelSent + summary.modelReceived > 0 ? "Only the model on it was reached." : earlier ? "What it reached earlier isn’t shown here." : "Nothing has been reached yet.")
        }
        if earlier, !blocked, reached > 0 { help = said(help.isEmpty ? nil : help, "Counted since this chat was opened.") }
    }
    /// What else can be reached through sites that were let through.
    private static func others(_ shares: [String], of allowed: [String]) -> String? {
        guard let first = shares.first else { return nil }
        return "Other sites at " + (allowed.count == 1 ? "its provider" : shares.count == 1 ? "the provider of \(NetName.cut(first))" : "their providers") + " may be, too."
    }
    private static func sentence(_ text: String) -> String { text.hasSuffix(".") ? text : text + "." }
}

extension OpenChat {
    /// It was opened on a conversation from before, as every chat is after a quit: of what that reached the hub knows nothing.
    var goesOn: Bool { mode != .new }
}

// MARK: The switches' words

@MainActor enum NetworkWords {
    static let skip = "Skip Statistics and Updates"
    /// Under Local Network. `blocked`: the internet is, so that only what goes through the chat's proxy gets there.
    static func lan(on: Bool, blocked: Bool) -> String {
        on ? "Devices on your network can be reached" + (blocked ? " by most programs" : "") + ". One may pass on what it gets."
            : "Devices on your network can’t be reached."
    }
    static let lanHelp = "Other computers, phones, printers and storage on your network, by number or by their .local names."
    /// The question before the first site is blocked, which starts the chat again.
    /// `servers`: the ports of those that end with the harness's programs.
    static func block(_ site: String, harness: String, servers: [Int] = []) -> (title: String, text: String) {
        ("Block \(NetName.cut(site, 60)) for this chat?", "Then \(NetName.cut(site)) is blocked for every program of this chat, with every name under it. " + limits(site) + " " + costs(harness) + EndedServers.ends(servers))
    }
    /// Under Block Internet: what being on or off means, or why it can't help.
    static func block(on: Bool, wait: NetworkWait?, place: String?, allowed: Int, shares: Bool = false, lan: Bool = false, harness: String) -> String {
        // Open until then, and said so: nothing is called blocked before it is.
        if let wait { return on ? waits(wait) : wait.ends ? "Still open. Blocks when the reply ends." : "Still open. Blocks once the chat starts again." }
        if place != nil { return on ? "It holds the chat’s programs, but the model isn’t on this Mac." : "Can’t help here: the model isn’t on this Mac." }
        // Not offered as if it held.
        if NetworkBlock.unheld[harness] != nil { return (on ? "It doesn’t hold here" : "Can’t help here") + ": the harness’s gateway asks the model’s server directly." }
        guard on else { return "Keeps the chat to this Mac and the model on it." }
        let reach = allowed == 0 ? lan ? "Only this Mac, the model on it and your network." : "Only this Mac and the model on it."
            : (shares ? "This" : "Only this") + " Mac, its model" + (lan ? ", your network" : "") + " and \(allowed == 1 ? "the site" : "the \(allowed) sites") you allowed."
        return [reach, NetworkHub.blockGaps[harness]].compactMap { $0 }.joined(separator: " ")
    }
    /// Under Block Internet, for a chat that is blocked because nobody can say whether the person had blocked it, or for a `new`
    /// one whether new chats are to begin so.
    static func untold(_ reading: NetworkBook.Reading, new: Bool = false, locked: Bool = false) -> String {
        switch reading {
        case .reading where locked: "Your Keychain is locked. This chat stays blocked until it is open."
        case .reading: new ? "Blocked until the Keychain says whether you want new chats blocked." : "Blocked until the Keychain says whether you had blocked this chat."
        case .refused: "The Keychain can’t be read. " + (new ? "You may want new chats blocked, so this one is." : "You may have blocked this chat, so it is blocked.")
        case .read: "Blocked because the Keychain hadn’t answered when the chat started."
        }
    }
    /// The same of a project whose new chats are blocked so. Nil while the Keychain is asked, which is over in a moment.
    static func untold(project reading: NetworkBook.Reading, locked: Bool) -> String? {
        switch reading {
        case .reading where locked: "Your Keychain is locked. New chats are blocked until it is open."
        case .refused: "The Keychain can’t be read. You may want new chats blocked, so they are."
        case .reading, .read: nil
        }
    }
    /// Under Skip Statistics and Updates: that it is asked for, and what of it stays.
    /// `closed`: the chat's commands have no internet for another reason than Block Internet.
    static func skip(on: Bool, wait: NetworkWait?, blocked: Bool, closed: Bool = false, harness: String, name: String) -> String {
        if let wait { return waits(wait) }
        if blocked { return "Not needed while the internet is blocked." }
        let commands = closed ? "" : " Commands still go out."
        guard on else { return "Asks \(name) to leave them out." + commands }
        guard let gap = NetworkHub.quietGaps[harness] else { return "\(name) is asked." + commands }
        return "\(name) is asked. " + gap
    }
    /// Whether Skip Statistics and Updates has nothing to do: the internet is blocked, and stays so.
    static func idle(runs: NetSwitches, wanted: NetSwitches, place: String?) -> Bool { runs.blocked && wanted.blocked && place == nil && runs.quiet == wanted.quiet }
    static func waits(_ wait: NetworkWait) -> String { wait.ends ? "From the next message on." : "Once the chat starts again." }
    static let restarts = "Switching starts the harness again, in the same conversation where it can go on with it."
    static let blockHelp = "The harness and what it runs reach only this Mac and the local model. " + restarts
    static let skipHelp = "Asks the harness, through its own switches, not to send usage statistics or look for updates. " + restarts
}

// MARK: The page

struct NetworkPage: View {
    let state: PickerState
    let chat: OpenChat
    @Environment(\.networkHub) private var standIn
    /// The rows that are open.
    @State private var opened: Set<String>
    /// What stayed on this Mac is open.
    @State private var stayed: Bool
    @State private var more: [NetPart: Int] = [:]
    /// The site that the person is asked about.
    @State private var asking: Ask?
    /// `allow`: the row that the question stands at.
    enum Ask: Equatable { case allow(String), block(String) }
    /// The ports of the servers that end when the chat starts again for it.
    @State private var ending: [Int] = []
    @State private var fencing = false
    @State private var still: NetStill
    @State private var inside = false
    /// A part shows this many rows, and at each click so many more: a chat can have reached thousands of places.
    static let most = 5, page = 100
    /// The page's margins, and the cards'.
    static let margin: CGFloat = 16, card: CGFloat = 12

    /// `opened`: the rows that are open at first, `stayed` the line of this Mac, and `still` what holds the rows, for the pictures.
    init(state: PickerState, chat: OpenChat, opened: Set<String> = [], stayed: Bool = false, still: NetStill? = nil) {
        self.state = state
        self.chat = chat
        _opened = State(initialValue: opened)
        _stayed = State(initialValue: stayed)
        _still = State(initialValue: still ?? NetStill())
    }

    var body: some View {
        let hub = standIn ?? state.network, id = chat.id
        let summary = hub.summary(id), blocked = hub.blocked.contains(id), unwatched = hub.unwatched.contains(id)
        let stands = state.stands(chat, on: hub), passed = blocked ? stands.filter(\.allowed) : []
        let shut = hub.sites[id] ?? [], place = summary.modelHost ?? state.modelElsewhere(chat)
        let outside = hub.outside[id] ?? []
        let answer = NetworkAnswer(summary, blocked: blocked, unheld: NetworkBlock.unheld[chat.tool].map { _ in chat.harness.name }, watched: !unwatched, problem: unwatched && hub.policy.watch ? hub.reasons[id] ?? hub.problem : nil,
                                   place: place, allowed: passed.map(\.name), whose: whose(passed), keeps: passed.allSatisfy { $0.keeping != .unkept }, shares: passed.filter(\.shares).map(\.name), shut: blocked ? 0 : shut.count, lan: hub.lan(id) == true, over: chat.over,
                                   outside: outside, looked: hub.outside[id] != nil || hub.stopOutside == nil, certain: hub.outsideCertain, untraced: hub.untraced.contains(id), earlier: chat.goesOn)
        let rules = NetChoices(passes: blocked ? hub.allowed[id] ?? [] : [], shut: shut, doors: blocked ? Set(hub.list(id).passes.keys) : [])
        // What was let through since is no longer among what is stopped, once nobody is pointing there.
        let standing = Set((still.kept?.places ?? []).map(\.id))
        let places = NetPlace.list(hub.all(id), harness: chat.harness.name).filter { !rules.past($0) || standing.contains($0.id) }
        let now = NetStill.Kept(places: places, sites: stands, line: answer.line)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(ChatMarks.shown(answer.title)).font(.title2.weight(.semibold)).foregroundStyle(answer.looks ? AnyShapeStyle(NetTone.orange) : AnyShapeStyle(.primary))
                        .accessibilityAddTraits(.isHeader)
                        // Its middle stays on the browser's first row where lines are taller.
                        .padding(.top, -TextLines.extra * 0.75)
                    Text(ChatMarks.shown(asking != nil ? still.kept?.line ?? answer.line : answer.line)).font(.system(size: 13)).monospacedDigit().foregroundStyle(ChatInk.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .help(answer.help)
                .padding(.horizontal, Self.margin).padding(.bottom, 14)
                switches(hub, place: place, allowed: passed.count, shares: passed.contains(where: \.shares))
                    .padding(.horizontal, Self.card).padding(.bottom, 16)
                if !outside.isEmpty, hub.enclosed.contains(id) {
                    NetStrays(strays: outside, stops: hub.strayStops) { hub.stopOutside?(id, $0) }
                        .padding(.horizontal, Self.card).padding(.bottom, 16)
                }
                sites(hub, still.sites(stands), blocked: blocked)
                    .padding(.horizontal, Self.card).padding(.bottom, 16)
                // Prompts that leave come first: they are what the headline speaks of.
                ForEach(still.cards(places, place == nil ? [.stopped, .out] : [.out, .stopped]), id: \.part) { shown in
                    card(shown.part, shown.rows, new: shown.new, hub: hub, rules: rules, stands: stands) { still.renew(now) }
                }
                let here = still.rows(places, of: .here).rows
                if !here.isEmpty { folded(here, hub: hub, rules: rules, stands: stands) }
                foot(hub)
            }
            .padding(.top, 10).padding(.bottom, 14)
            .onHover { inside = $0 }
        }
        .onChange(of: inside) { _, on in if on { still.hold(now) } else if asking == nil { still.release() } }
        .onChange(of: asking) { was, asks in if asks != nil { still.ask(now) } else if was != nil, !inside { still.release(asked: true) } }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Network")
        .alert(blocking.map { words($0).title } ?? "", isPresented: Binding(get: { blocking != nil }, set: { if !$0 { asking = nil } }), presenting: blocking) { site in
            Button("Block") { state.say(site, on: false, in: chat, always: false, on: hub) }
            Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
        } message: { Text(words($0).text) }
        .sheet(isPresented: $fencing) { FenceSheet(state: state, path: chat.folder, tool: chat.tool) }
    }

    private var blocking: String? { if case .block(let site) = asking { site } else { nil } }
    private func words(_ site: String) -> (title: String, text: String) { NetworkWords.block(site, harness: chat.harness.name, servers: ending) }
    /// For what the allowed sites were allowed, where it is the same for all.
    private func whose(_ stands: [SiteStand]) -> String? {
        guard let first = stands.first, stands.allSatisfy({ $0.always == first.always }) else { return nil }
        return first.always ? state.projectName(of: chat).map { "in \($0)" } : "for this chat"
    }

    // MARK: The switches

    private func switches(_ hub: NetworkHub, place: String?, allowed: Int, shares: Bool) -> some View {
        let id = chat.id, runs = hub.switches(of: id), wanted = hub.wanted(id), wait = hub.waiting[id]
        // Nothing to switch while the internet is blocked. It stays as it was, and comes back with the internet.
        let idle = NetworkWords.idle(runs: runs, wanted: wanted, place: place)
        return VStack(alignment: .leading, spacing: 0) {
            control("Block Internet",
                    hub.untold[id].flatMap { runs.blocked && wanted.blocked ? state.networks.replaced ? NetworkBook.replacedWords : NetworkWords.untold(state.networks.reading, new: $0.new, locked: state.networks.locked) : nil } ?? NetworkWords.block(on: runs.blocked, wait: wanted.blocked == runs.blocked ? nil : wait, place: place, allowed: allowed, shares: shares, lan: hub.lan(id) == true, harness: chat.tool),
                    help: NetworkWords.blockHelp, on: wanted.blocked, waits: wanted.blocked != runs.blocked, now: wanted.blocked ? "Block Now" : "Now") {
                hub.change(id, blocked: $0, quiet: wanted.quiet)
            }
            // One that can only be switched off can't be switched on: the model could not be reached.
            .disabled((place != nil || NetworkBlock.unheld[chat.tool] != nil) && !wanted.blocked)
            // With the internet open the local network is, too. It is asked about where it would be closed.
            if let lan = hub.lan(id), runs.blocked || !lan {
                Divider().padding(.leading, 12)
                control("Local Network", NetworkWords.lan(on: lan, blocked: runs.blocked), help: NetworkWords.lanHelp, on: lan, waits: false) { hub.setLAN(id, $0) }
            }
            if !idle {
                Divider().padding(.leading, 12)
                control(NetworkWords.skip,
                        NetworkWords.skip(on: runs.quiet, wait: wanted.quiet == runs.quiet ? nil : wait, blocked: runs.blocked && place == nil, harness: chat.tool, name: chat.harness.name),
                        help: NetworkWords.skipHelp, on: wanted.quiet, waits: wanted.quiet != runs.quiet) {
                    hub.change(id, blocked: wanted.blocked, quiet: $0)
                }
            }
            if chat.fence?.on == true {
                Divider().padding(.leading, 12)
                kept
            }
            if let gap = NetworkHub.gap(of: chat.tool) {
                Divider().padding(.leading, 12)
                Text(gap).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12).padding(.vertical, 8)
            }
        }
        .networkGroup()
    }

    private func control(_ title: String, _ line: String, help: String, on: Bool, waits: Bool, now: String = "Now", set: @escaping (Bool) -> Void) -> some View {
        NetworkSwitch(title: title, line: line, help: help, on: on, now: waits ? restart(now) : nil, set: set)
    }
    private func restart(_ title: String = "Now") -> (title: String, help: String, act: () -> Void) {
        (title, "Ends the reply that is being written and starts \(chat.harness.name) again", { state.switchNow(chat.id) })
    }

    // MARK: Your Sites

    @ViewBuilder private func sites(_ hub: NetworkHub, _ stands: [SiteStand], blocked: Bool) -> some View {
        let id = chat.id, list = hub.list(id), project = state.projectName(of: chat)
        if let why = blocked ? state.allowRefused(chat, on: hub) : state.sitesRefused(chat, on: hub) {
            VStack(alignment: .leading, spacing: 5) {
                YourSites.heading
                Text(why).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4)
        } else {
            let allows = AddSite.Allows(only: state.sitesRefused(chat, on: hub) != nil, harness: chat.harness.name, allowed: Set(stands.filter(\.allowed).map(\.name)), keeps: state.networks.keepingChats != .unkept,
                                        refuses: { hub.refuses?($0) == true }, tryOut: state.tryOut)
            // What was added or changed is there at once, wherever the pointer is.
            let renew = { still.renew(sites: state.stands(chat, on: hub)) }
            VStack(alignment: .leading, spacing: 7) {
                if project != nil, state.networks.of(chat.folder).doubted { SitesDoubt { state.networks.settle(chat.folder, trust: $0) } }
                YourSites(stands: stands, blocked: blocked, project: project, harness: chat.harness.name, off: list.off,
                          blocks: hub.ruleable(id), asksBlock: !blocked && state.startsAgain(chat, on: hub)) { stand, on in
                    if on { state.say(stand.name, on: true, in: chat, always: false, on: hub) } else if blocked, stand.allowed { state.shutAgain(stand.name, in: chat, on: hub) } else { block(stand.name, hub) }
                } block: { stand in
                    block(stand.name, hub)
                } question: { stand, always, close in
                    always ? alwaysQuestion(stand, hub, close: close) : question(stand.name, NetAllowance.both(stand.name), hub, close: close)
                } choices: { stand in
                    // One that isn't blocked here is news to a project only where that has it blocked.
                    let news = !stand.always && (stand.word != .unsaid || state.networks.of(chat.folder).network.off.contains(stand.name))
                    let always = project.flatMap { news ? YourSites.Choice(title: "Always in \($0)" + (stand.allowed ? "…" : ""), asks: stand.allowed) { self.always(stand, hub) } : nil }
                    return [always, .init(title: "Remove from This Chat", destructive: true) { still.drop(stand.name); state.takeBack(stand.name, in: chat, on: hub) }].compactMap { $0 }
                } change: { stand in
                    AddSite(project: project, allows: allows, change: .init(stand: stand, stands: stands, blocked: blocked) { name, always, shares in
                        state.change(stand, to: name, in: chat, always: always, shares: shares, on: hub)
                        renew()
                    }) { _, _ in }
                } sheet: {
                    AddSite(project: project, costs: !blocked && state.startsAgain(chat, on: hub) ? NetworkWords.costs(chat.harness.name) : nil, blocked: list.off, allows: blocked ? allows : nil,
                            allow: { site, always, shares in state.allow(NetAllowance.both(site), in: chat, always: always, shares: shares, on: hub); renew() },
                            add: { state.say($0, on: false, in: chat, always: $1, on: hub); renew() })
                }
                if let held = NetworkWords.held(list, enclosed: hub.enclosed.contains(id) && !hub.wanted(id).enclosed, holds: hub.holds(id), wait: hub.waiting[id], blocked: blocked, over: chat.over) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(held).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
                        if hub.waiting[id] != nil, !hub.holds(id) || list.off.isEmpty {
                            Spacer(minLength: 0)
                            let now = restart()
                            Button(now.title, action: now.act).controlSize(.small).fixedSize().help(now.help).accessibilityLabel("Restart Now")
                        } else if hub.holds(id), list.off.isEmpty {
                            Spacer(minLength: 0)
                            Button("Restart") { hub.startAgain(id) }.controlSize(.small).fixedSize()
                                .help("Starts \(chat.harness.name) again once it isn’t replying, in the same conversation where it can go on with it. What it started, such as a dev server, ends.")
                        }
                    }
                    .padding(.horizontal, 4)
                }
            }
        }
    }
    private func question(_ site: String, _ whom: Set<NetAllowance>, _ hub: NetworkHub, close: @escaping () -> Void) -> NetQuestion {
        NetQuestion(site: site, whom: whom, harness: chat.harness.name, project: state.projectName(of: chat), keeps: state.networks.keepingChats != .unkept, tryOut: state.tryOut,
                    allow: { scope, shares in state.allow(whom, in: chat, always: scope == .always, shares: shares, on: hub) }, close: close)
    }
    /// For the browser alone, which loads its page again with what it was without.
    private func opening(_ names: [String], _ hub: NetworkHub, close: @escaping () -> Void) -> NetQuestion {
        NetQuestion(site: names.first ?? "", others: Array(names.dropFirst()), browser: true, whom: [], harness: chat.harness.name, project: state.projectName(of: chat), keeps: state.networks.keepingChats != .unkept, tryOut: state.tryOut,
                    allow: { scope, shares in
                        state.allowInBrowser(names, in: chat, always: scope == .always, shares: shares, on: hub)
                        state.browsers.loadAgain(chat.id)
                    }, close: close)
    }
    /// A site that is let through here is asked about once more before it is in every new chat of the project, for the same ones.
    private func alwaysQuestion(_ stand: SiteStand, _ hub: NetworkHub, close: @escaping () -> Void) -> NetQuestion {
        let whom: Set<NetAllowance> = if case .allowed(let whom) = stand.word { whom } else { [] }
        return NetQuestion(site: stand.name, browser: whom.isEmpty, whom: whom, harness: chat.harness.name, project: state.projectName(of: chat), projectOnly: true, keeps: state.networks.keepingChats != .unkept, tryOut: state.tryOut,
                           allow: { _, shares in
                               var asked = stand
                               asked.shares = shares
                               always(asked, hub)
                           }, close: close)
    }
    /// What was said for this chat is said for the whole project.
    private func always(_ stand: SiteStand, _ hub: NetworkHub) {
        switch stand.word {
        case .allowed(let whom) where whom.isEmpty: state.allowInBrowser([stand.name], in: chat, always: true, shares: stand.shares, on: hub)
        case .allowed(let whom): state.allow(whom, in: chat, always: true, shares: stand.shares, on: hub)
        case .blocked: state.say(stand.name, on: false, in: chat, always: true, on: hub)
        case .unsaid: state.say(stand.name, on: true, in: chat, always: true, on: hub)
        }
    }
    /// Only the first one costs a start and the programs that go around the app, so only that one is asked about.
    private func block(_ site: String, _ hub: NetworkHub) {
        if !hub.blocked.contains(chat.id), state.startsAgain(chat, on: hub) {
            ending = EndedServers.ports(of: chat)
            asking = .block(site)
        } else { state.say(site, on: false, in: chat, always: false, on: hub) }
    }

    /// Keep to This Folder while the chat runs with it: where it was kept out of so far, and the way to its sheet.
    private var kept: some View {
        let places = Set((chat.conversation?.keptOut ?? [:]).values.joined().map(\.path)).count
        let line = FenceWords.page(places: places, loose: state.unkept(chat).count)
        return Button { fencing = true } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Keep to This Folder").font(.system(size: 13))
                    Text(line).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
        .accessibilityLabel("Keep to This Folder").accessibilityValue(line)
        .help("Opens the project’s setting. What a chat was kept out of stands under its turns.")
    }

    // MARK: What happened

    /// A part as a card: its rows, the first few of many.
    private func card(_ part: NetPart, _ rows: [NetPlace], new: Int, hub: NetworkHub, rules: NetChoices, stands: [SiteStand], renew: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: part.symbol).font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
                    Text(part.title).font(.system(size: 11.5, weight: .semibold)).accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 8)
                // New rows wait while the pointer is among these.
                if new > 0 {
                    Button("Show \(new) New", action: renew).buttonStyle(.plain).foregroundStyle(.tint).help("Not shown yet, so that nothing moves under the pointer")
                } else if let ends = rows.ends { Text(ends).monospacedDigit() }
            }
            .font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary)
            .padding(.horizontal, Self.margin - Self.card)
            VStack(alignment: .leading, spacing: 0) { list(part, rows, hub: hub, rules: rules, stands: stands) }.networkGroup()
        }
        .padding(.horizontal, Self.card).padding(.bottom, 16)
    }
    /// What stayed on this Mac: one quiet line, which opens.
    @ViewBuilder private func folded(_ rows: [NetPlace], hub: NetworkHub, rules: NetChoices, stands: [SiteStand]) -> some View {
        Button { stayed.toggle() } label: {
            HStack(spacing: 7) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(stayed ? 90 : 0)).accessibilityHidden(true)
                Text(rows.stayed).font(.system(size: 12)).monospacedDigit()
                Spacer(minLength: 0)
            }
            .foregroundStyle(ChatInk.secondary).padding(.horizontal, Self.margin).padding(.vertical, 5).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(stayed ? "Open" : "Closed").accessibilityHint(stayed ? "Hides them" : "Shows them")
        if stayed {
            VStack(alignment: .leading, spacing: 0) { list(.here, rows, hub: hub, rules: rules, stands: stands) }
                .padding(.leading, 16).padding(.trailing, Self.margin - 12).padding(.bottom, 6)
        }
    }
    @ViewBuilder private func list(_ part: NetPart, _ rows: [NetPlace], hub: NetworkHub, rules: NetChoices, stands: [SiteStand]) -> some View {
        let shown = Self.most + more[part, default: 0], folded = rows.count > shown + 1, drawn = folded ? Array(rows.prefix(shown)) : rows
        let each = ForEach(drawn) { place in
            VStack(alignment: .leading, spacing: 0) {
                if part != .here, place.id != drawn.first?.id { Divider().padding(.leading, 12) }
                row(place, hub: hub, rules: rules, stands: stands)
            }
        }
        // Hundreds are drawn as they come into view: each new attempt has the page drawn anew.
        if drawn.count > Self.page / 2 { LazyVStack(alignment: .leading, spacing: 0) { each } } else { each }
        if folded {
            if part != .here { Divider().padding(.leading, 12) }
            Button("Show \(min(Self.page, rows.count - shown)) More") { more[part, default: 0] += Self.page }
                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
                .padding(.horizontal, 12).padding(.vertical, 7)
        }
    }

    private func row(_ place: NetPlace, hub: NetworkHub, rules: NetChoices, stands: [SiteStand]) -> some View {
        let rule = rules.of(place), project = state.projectName(of: chat)
        // What the browser was kept from is let through for the browser, by the same question as over its page.
        let opens = place.pane && place.part == .stopped && hub.blocked.contains(chat.id) ? place.latest.first.flatMap { flow in flow.stopped == .lan ? nil : flow.host.map { state.offers([.init(host: $0, secure: flow.port == 443)], in: chat, on: hub) } } : nil
        let step: NetPlaceRow.Step? = if case .allowed(let pass) = rule { .takeBack(pass.site) }
            else if let offer = place.latest.lazy.compactMap(hub.offer).first { .allow(offer) }
            else if let names = opens?.asks.first { .open(names) }
            else if case .blocked(let site) = rule { .unblock(site) }
            else { place.latest.lazy.compactMap(hub.canBlock).first.map { .block($0, asks: state.startsAgain(chat, on: hub)) } }
        // What is said of the site already, which could be the project's word as well.
        let said: String? = switch rule { case .allowed(let pass): pass.site; case .blocked(let site): site; case nil: nil }
        let stand = said.flatMap { said in stands.first { $0.name == said } }
        var notes: [String] = []
        if step == nil, let why = opens?.why { notes.append(why) } else if step == nil, place.part == .stopped, place.latest.first?.service == nil, let why = place.latest.lazy.compactMap(hub.unoffered).first { notes.append(why) }
        if step == nil, place.part == .out, let why = place.latest.first.flatMap(hub.unblockable) { notes.append(why) }
        if stand?.shares == true, stand?.allowed == true { notes.append("Other sites at its provider can be reached through it too.") }
        if case .block(let site, _) = step { notes.append(NetworkWords.limits(site)) }
        let word: NetPlaceRow.Word? = if case .allowed = rule { .allowed(in: stand?.always == true ? project : nil) }
            else if let freed = NetPlaceRow.freed(place, step) { .other(freed) } else { rules.other(place).map { .other($0.commands ? "Allowed for commands only" : "Allowed for \(chat.harness.name) only") } }
        return NetPlaceRow(place: place, open: opened.contains(place.id), word: word, step: step, notes: notes,
                           always: stand.flatMap { $0.always || $0.word == .unsaid ? nil : project }, asked: asking == .allow(place.id)) {
            if opened.remove(place.id) == nil { opened.insert(place.id) }
        } act: { step in
            switch step {
            case .allow, .open: asking = .allow(place.id)
            case .takeBack(let site): state.shutAgain(site, in: chat, row: true, on: hub)
            case .block(let site, _): block(site, hub)
            case .unblock(let site): state.say(site, on: true, in: chat, always: false, on: hub)
            }
        } forGood: {
            if let stand { if stand.allowed { asking = .allow(place.id) } else { always(stand, hub) } }
        } question: { step in
            switch step {
            case .allow(let allowance): question(allowance.host, [allowance], hub) { asking = nil }
            case .open(let names): opening(names, hub) { asking = nil }
            // Always in the project.
            case .takeBack: stand.map { alwaysQuestion($0, hub) { asking = nil } }
            case .block, .unblock: nil
            }
        } close: { asking = nil }
    }

    private func foot(_ hub: NetworkHub) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let dropped = hub.dropped[chat.id], dropped > 0 {
                Text("\(dropped) older connection\(dropped == 1 ? " is" : "s are") counted, but not listed.")
            }
            if hub.policy.keepHistory {
                Button("Network History…") { state.openNetworkHistory(NetworkHistoryChat(chat)) }.buttonStyle(.plain)
                    .help("What this chat’s programs reached since it was opened")
            }
        }
        .font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
        .padding(.horizontal, Self.margin).padding(.top, 5)
    }
}

/// One site for one reason. The words are a button that opens and closes what is known of its connections, and at the row's end
/// stands the one thing that can be done about it: Allow…, Block Again, Unblock or Block….
struct NetPlaceRow: View {
    enum Step: Equatable {
        /// `open`: for the browser beside the chat alone, with the sites that go with it.
        case allow(NetAllowance), open([String]), takeBack(String), unblock(String), block(String, asks: Bool)
        var title: String {
            switch self {
            case .allow, .open: "Allow…"
            case .takeBack: "Block Again"
            case .unblock: "Unblock"
            case .block(_, let asks): asks ? "Block…" : "Block"
            }
        }
        /// The site it is about: not always the row's own, as a blocked one takes those under it with it.
        var site: String {
            switch self {
            case .allow(let allowance): allowance.host
            case .open(let names): names.first ?? ""
            case .takeBack(let site), .unblock(let site), .block(let site, _): site
            }
        }
        /// "Allow registry.npmjs.org…", for VoiceOver and the tooltip.
        var spoken: String {
            switch self {
            case .allow, .open, .unblock, .block: title.replacingOccurrences(of: "…", with: "") + " " + NetName.cut(site)
            case .takeBack: "Block \(NetName.cut(site)) Again"
            }
        }
    }
    /// What the person said of the site that counts for this row, or only for others.
    enum Word: Equatable { case allowed(in: String?), other(String) }

    let place: NetPlace
    let open: Bool
    var word: Word? = nil
    var step: Step? = nil
    /// What to know of it, in the open row.
    var notes: [String] = []
    /// The project that what was said for this chat could be said for.
    var always: String? = nil
    /// The question stands at this row.
    var asked = false
    let toggle: () -> Void
    let act: (Step) -> Void
    var forGood: () -> Void = {}
    /// Before a site is let through, and at one that is before that is so in the whole project.
    var question: (Step) -> NetQuestion? = { _ in nil }
    var close: () -> Void = {}
    @State private var hovering = false

    private var allowed: Bool { if case .allowed = word { true } else { false } }
    /// Of a site that was stopped as the person had blocked it, and that they have unblocked since.
    static func freed(_ place: NetPlace, _ step: Step?) -> String? {
        guard case .block = step, place.part == .stopped, place.latest.first?.stopped == .site else { return nil }
        return "Let through from now on"
    }
    /// What the person said of it, in the order of time where it was stopped first.
    static func said(_ word: Word?, _ place: NetPlace) -> String? {
        switch word {
        case nil: nil
        case .other(let words): words
        case .allowed(let project) where place.before: "Stopped" + (place.times.map { " " + $0 } ?? "") + ", then you allowed it" + (project.map { " in \($0)" } ?? "")
        case .allowed where place.part == .stopped: "You allowed it, but it asked for another site"
        case .allowed(let project): project.map { "Allowed in \($0)" } ?? "Allowed for this chat"
        }
    }
    /// Under the name. A figure that the person's word has said isn't said again.
    static func line(_ word: Word?, _ place: NetPlace) -> String {
        guard let said = said(word, place) else { return place.line }
        if case .allowed = word, place.before { return said + " · " + place.reason }
        return said + " · " + place.line
    }
    /// The same for VoiceOver, which has the reason with the name.
    static func spoken(_ word: Word?, _ place: NetPlace) -> String {
        guard let said = said(word, place) else { return place.spoken }
        if case .allowed = word, place.before { return said }
        return said + ", " + place.spoken
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button(action: toggle) {
                    words.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
                .accessibilityLabel([NetName.end(place.name, 80), ChatMarks.shown(place.reason)].joined(separator: ", "))
                .accessibilityValue(Self.spoken(word, place) + (open ? ", open" : ""))
                .accessibilityHint(open ? "Hides the details" : "Shows its connections")
                .accessibilityAction { toggle() }
                .accessibilityActions { if let step { Button(step.spoken) { act(step) } } }
                .help(hint)
                if let step { button(step) }
            }
            .padding(.horizontal, 12).padding(.vertical, place.part == .here ? 4 : place.plain && word == nil ? 6 : 8)
            if open {
                VStack(alignment: .leading, spacing: 7) {
                    NetPlaceDetails(place: place)
                    ForEach(notes, id: \.self) { Text($0).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary) }
                    if let always { Button("Always in \(always)" + (allowed ? "…" : ""), action: forGood).controlSize(.small).lineLimit(1).truncationMode(.middle) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12).padding(.bottom, 10)
            }
        }
        .background {
            RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous).fill(Color.primary.opacity(open ? 0.045 : hovering ? 0.03 : 0)).padding(3)
        }
        .onHover { hovering = $0 }
        .contextMenu {
            if let step {
                Button(step.spoken + (step.title.hasSuffix("…") ? "…" : "")) { act(step) }
                if let always { Button("Always in \(always)" + (allowed ? "…" : ""), action: forGood) }
                Divider()
            }
            if place.latest.first?.service == nil {
                Button("Copy Host") { Self.copy(NetName.shown(place.latest.first?.host ?? place.name)) }
                if let address = place.latest.first?.address { Button("Copy Address") { Self.copy(NetName.shown(address)) } }
            }
        }
    }

    /// What the row leaves out or cuts, and why nothing can be done about it here.
    private var hint: String {
        let why: String? = if place.plain { place.why + (place.part == .stopped ? " wanted to reach it." : " reached it.") + " What for isn’t known." }
            // A stopped row has it whole, until what the person said takes its room.
            else if place.part == .stopped, !(allowed && place.before) { nil }
            else if let said = Self.said(word, place) { said + ": " + place.reason } else { place.reason.count > 20 ? place.reason : nil }
        // A name that the row cuts is whole here.
        return ([place.name.count > 28 ? place.name : nil, why].compactMap { $0 } + (step == nil ? notes : [])).joined(separator: "\n")
    }
    @ViewBuilder private var words: some View {
        let name = Text(place.name).lineLimit(1).truncationMode(.head)
        if place.part == .here {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                name.font(.system(size: 12))
                Text(ChatMarks.shown(place.why)).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).lineLimit(1).layoutPriority(-1)
                Spacer(minLength: 0)
                if let amount = place.amount { Text(amount).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(ChatInk.secondary).fixedSize() }
            }
        } else if place.plain, word == nil {
            // Nothing says what for, so no line is spent on saying so.
            // In a narrow pane the name stays whole before the figures do.
            ViewThatFits(in: .horizontal) {
                one(name.fixedSize(), [place.times, place.amount])
                one(name.fixedSize(), [place.amount ?? place.times])
                one(name, [place.amount ?? place.times])
            }
        } else {
            VStack(alignment: .leading, spacing: 1) {
                name.font(.system(size: 13))
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if allowed { Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(.tint) }
                    if allowed, place.before {
                        // Not taller than before the press where that can be helped: what asked is in the tooltip as well.
                        ViewThatFits(in: .horizontal) {
                            Text(ChatMarks.shown(Self.line(word, place))).fixedSize()
                            Text(Self.said(word, place) ?? "").fixedSize(horizontal: false, vertical: true)
                        }
                    } else if place.part == .stopped {
                        // Whole, however narrow the pane: it is what one decides by.
                        Text(Self.steady(ChatMarks.shown(Self.line(word, place)), place)).fixedSize(horizontal: false, vertical: true)
                    } else {
                        // One line, whose numbers are never cut: they grow while one looks. The sign says that it is allowed.
                        HStack(spacing: 0) {
                            Text(ChatMarks.shown(place.reason)).lineLimit(1).truncationMode(.tail)
                            Text([place.times, place.amount].compactMap { $0 }.map { " · " + $0 }.joined()).fixedSize()
                        }
                    }
                }
                .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(ChatInk.secondary).multilineTextAlignment(.leading)
            }
        }
    }
    private func one(_ name: some View, _ words: [String?]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            name.font(.system(size: 13))
            Text(words.compactMap { $0 }.joined(separator: " · ")).font(.system(size: 11.5)).monospacedDigit().fixedSize()
        }
        .foregroundStyle(ChatInk.secondary)
    }
    /// The line as wide as it gets with four figures, so that it doesn't break anew, and push the rows under it, as the attempts
    /// are counted. The figure stays with its word.
    static func steady(_ line: String, _ place: NetPlace) -> String {
        guard let times = place.times, line.hasSuffix(times) else { return line }
        return line.dropLast(times.count) + times.replacingOccurrences(of: " ", with: "\u{A0}") + String(repeating: "\u{2007}", count: max(0, 4 - String(place.count).count))
    }

    @ViewBuilder private func button(_ step: Step) -> some View {
        let press = Button(step.title) { act(step) }.fixedSize().help(step.spoken).accessibilityLabel(step.spoken)
        switch step {
        case .block: press.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
        case .allow, .open, .takeBack: press.controlSize(.small).panel(isPresented: Binding(get: { asked }, set: { if !$0 { close() } }), arrowEdge: .bottom) { question(step) }
        case .unblock: press.controlSize(.small)
        }
    }
    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// An open row: the programs from the harness down to the one that connected, the command or the address a tool read, and
/// the newest connections: when, where, how much and how each ended.
struct NetPlaceDetails: View {
    let place: NetPlace

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let flow = place.latest.first {
                if flow.chain.count > 1 {
                    Text(flow.chain.map { NetName.words($0, 60) }.joined(separator: " › ")).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(ChatInk.secondary)
                        .accessibilityLabel("Programs: " + flow.chain.map { NetName.words($0, 60) }.joined(separator: ", then "))
                }
                if let detail = flow.detail, !detail.isEmpty, detail != place.why {
                    Text(ChatMarks.shown(detail)).font(.system(size: 12, design: flow.cause.kind == .command || flow.cause.kind == .tool ? .monospaced : .default))
                        .lineLimit(6).textSelection(.enabled)
                }
                // The whole name, which the row may cut in the middle.
                if let host = flow.host, host.count > 30 { Text(NetName.shown(host)).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).textSelection(.enabled) }
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(place.latest) { Text(Self.facts($0)) }
                    if place.count > place.latest.count { Text("and \(place.count - place.latest.count) before") }
                }
                .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(ChatInk.secondary).textSelection(.enabled)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One connection: when, where to, how much, how it ended and how it was seen.
    static func facts(_ flow: NetFlow) -> String {
        var parts = [time(flow.started), NetName.cut(flow.address, 60)]
        // The browser's pages say neither how much it was nor how long it took.
        if flow.seenBy == .server { return parts[0] }
        if flow.seenBy == .pane { return (parts + (flow.outcome == .blocked ? ["stopped"] : [])).joined(separator: " · ") }
        if flow.outcome != .blocked { parts.append(NetBytes.both(sent: flow.sent, received: flow.received)) }
        switch flow.outcome {
        case .open: parts.append("still open")
        case .closed: if let ended = flow.ended { parts.append("took " + duration(ended.timeIntervalSince(flow.started))) }
        case .refused: parts.append("no answer")
        case .blocked: parts.append("stopped")
        case .failed(let why): parts.append(why.isEmpty ? "failed" : "failed: " + why)
        }
        if flow.direct { parts.append("not through the chat’s proxy") }
        return parts.joined(separator: " · ")
    }
    static func time(_ date: Date) -> String { timeFormat.string(from: date) }
    private static let timeFormat: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "HH:mm:ss"
        return format
    }()
    static func duration(_ seconds: TimeInterval) -> String {
        if seconds < 1 { return "\(max(1, Int((seconds * 1000).rounded()))) ms" }
        if seconds < 60 { return String(format: seconds < 10 ? "%.1f s" : "%.0f s", seconds) }
        let minutes = Int(seconds) / 60
        return minutes < 60 ? "\(minutes) min \(Int(seconds) % 60) s" : "\(minutes / 60) h \(minutes % 60) min"
    }
}
