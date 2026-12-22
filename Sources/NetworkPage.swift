import SwiftUI
import AppKit

// The Network page of the pane beside a chat. It answers in the order a person asks: a sentence says whether anything
// leaves this Mac, two switches stop it, each with a line that says what it does, and then who went where: the commands the
// agent ran, tools, the harness itself, and the model last, unless it is not on this Mac. All connections to one site
// for one reason are one row. Orange is only for what the person should look at.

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
    /// sites the person lets through although the rest is blocked.
    /// `over`: the chat's program has ended, as after a block that it could not go on from by itself.
    /// `shut`: how many sites the person blocked while the rest is open. `lan`: the local network is open while the internet is not.
    /// `outside`: what the chat started that runs outside its sandbox, or with nothing blocked, outside its tree. `looked`: somebody
    /// has looked for that since the block. `certain`: the app knows of all of it.
    /// `untraced`: a connection may have been the chat's that nobody could tell the program of.
    init(_ summary: NetSummary, blocked: Bool, watched: Bool = true, problem: String? = nil, place: String? = nil, allowed: [String] = [], shut: Int = 0, lan: Bool = false, over: Bool = false,
         outside: [NetStray] = [], looked: Bool = true, certain: Bool = true, untraced: Bool = false) {
        let reached = summary.hosts - summary.near
        let stopped = summary.blocked == 0 ? nil : summary.blocked == 1 ? "1 attempt was stopped." : "\(summary.blocked) attempts were stopped."
        let bytes = NetBytes.both(sent: summary.sent, received: summary.received)
        func sites(_ count: Int) -> String { count == 1 ? "1 site was reached" : "\(count) sites were reached" }
        let devices = summary.near == 0 ? nil : summary.near == 1 ? "1 device on your network too." : "\(summary.near) devices on your network too."
        let held = shut == 0 ? nil : shut == 1 ? "1 site is blocked." : "\(shut) sites are blocked."
        func said(_ parts: String?...) -> String { parts.compactMap { $0 }.joined(separator: " ") }
        // The chat's own programs count wherever they run. One that others use too, or that may be another chat's, does not.
        let apart = outside.filter { !$0.counted }
        let left = apart.count == 1 ? "\(apart[0].name) was left running and isn’t counted." : apart.count > 1 ? "\(apart.count) programs were left running and aren’t counted."
            : !certain && !outside.isEmpty ? "Other programs that were left running may not be counted." : nil
        // With none known, the doubt stands in the tooltip and in what the title promises, not as a line about programs that nobody saw.
        let doubt = untraced ? "A program that ran for only a moment reached another computer, and nobody saw whether it was this chat’s."
            : certain || left != nil ? "" : "A program that was left running may not be counted: macOS doesn’t say which ones are this chat’s."
        if let place = summary.modelHost ?? place {
            title = "Your prompts leave this Mac"
            line = "The model runs at \(place). What the chat reads and writes goes there"
                + (summary.modelSent > 0 ? ": \(NetBytes.text(summary.modelSent)) so far." : ".")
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
            title = "The internet is blocked"
            line = said(looked ? "macOS doesn’t say whether a program from before still runs without the block." : "Looking for programs that still run from before.", stopped)
        } else if blocked, !allowed.isEmpty {
            title = allowed.count == 1 ? "Only \(allowed[0]) can be reached" : "Only \(allowed.count) sites can be reached"
            line = said("You allowed \(allowed.count == 1 ? "it" : "them") until this chat is closed.", stopped)
        } else if blocked {
            title = lan ? "Nothing goes to the internet" : "Nothing leaves this Mac"
            help = "Not covered: a container or a service that the chat started before."
            // What was reached before the chat was blocked stays in the list.
            let before = reached > 0 ? sites(reached) + " before." : nil
            line = over ? said("The chat is stopped, and starts blocked.", stopped) : !watched ? "What the chat tries is not listed, as it runs without a proxy of its own."
                : stopped == nil && before == nil ? (lan ? "The chat reaches only this Mac, the model on it and your network." : "The chat reaches only this Mac and the model on it.")
                : said(stopped, before)
        } else if !watched || problem != nil {
            title = "Not watched"
            line = "What this chat sends can’t be shown" + (problem.map { ": " + Self.sentence($0) } ?? ". Watch Network Traffic in Settings › Chats counts for new chats.")
            looks = true
        } else if reached > 0 {
            title = sites(reached)
            help = doubt
            line = said(bytes + ".", devices, left, held ?? (summary.modelLeft ? "Earlier prompts went to a model elsewhere." : "The model runs on this Mac."))
        } else if summary.near > 0 {
            title = "Only your network was reached"
            help = doubt
            line = said(summary.near == 1 ? "1 device," : "\(summary.near) devices,", bytes + ".", held)
        } else {
            title = left == nil && certain && !untraced ? "Nothing has left this Mac" : "Nothing is known to have left this Mac"
            help = doubt
            line = left ?? held ?? (summary.modelSent + summary.modelReceived > 0 ? "Only the model on it was reached." : "Nothing has been reached yet.")
        }
    }
    private static func sentence(_ text: String) -> String { text.hasSuffix(".") ? text : text + "." }
}

// MARK: Who went where

/// Who made a connection, as the page groups them.
enum NetWho: Int, CaseIterable, Sendable {
    case command, tool, harness, near, here, model

    init(_ flow: NetFlow) {
        if flow.service != nil { self = .here; return }
        // Where it went says more than who asked, of what is close by.
        if flow.cause != .model, !flow.online { self = .here; return }
        if flow.near { self = .near; return }
        self = switch flow.cause.kind {
        case .command: .command
        case .tool, .mcp: .tool
        case .harness, .unknown: .harness
        case .model: .model
        }
    }
    func title(_ harness: String) -> String {
        switch self {
        case .command: "Commands the agent ran"
        case .tool: "Tools"
        case .harness: harness + " itself"
        case .near: "Your network"
        case .here: "This Mac"
        case .model: "The model"
        }
    }
}

/// All of a chat's connections to one site for one reason: a row of the page.
struct NetPlace: Identifiable, Equatable {
    var who: NetWho
    /// The site's name, or its address when no name is known; with its port where that says something.
    var name: String
    /// Why, in a few words that stand under the heading of who it was.
    var why: String
    var count = 0
    /// Attempts that Block Internet stopped.
    var stopped = 0
    /// Attempts that got no answer.
    var unanswered = 0
    var sent: Int64 = 0
    var received: Int64 = 0
    /// The newest of them, at most `kept`, the newest first.
    var latest: [NetFlow] = []
    /// What the person let through that nothing has asked for since: the row stands for the choice alone.
    var pass: NetAllowance? = nil
    var id: String { "\(who.rawValue) \(name) \(why)" }
    static let kept = 8

    /// A chat's connections, the oldest first, as rows: a site that is new comes to the top of its group, and the rows that
    /// are there keep their order, so that nothing moves under the pointer. What stayed on this Mac, such as a dev server or a
    /// database, is there too, in a group of its own.
    static func list(_ flows: [NetFlow], harness: String) -> [NetPlace] {
        struct Key: Hashable { var who: NetWho; var name: String; var why: String }
        var at: [Key: Int] = [:], places: [NetPlace] = []
        for flow in flows {
            let who = NetWho(flow), name = name(flow), why = why(flow, who: who, harness: harness)
            let key = Key(who: who, name: name, why: why), index: Int
            if let known = at[key] { index = known } else {
                index = places.count
                at[key] = index
                places.append(NetPlace(who: who, name: name, why: why))
            }
            places[index].count += 1
            places[index].sent += flow.sent
            places[index].received += flow.received
            switch flow.outcome {
            case .blocked: places[index].stopped += 1
            case .refused, .failed: if flow.sent + flow.received == 0 { places[index].unanswered += 1 }
            case .open, .closed: break
            }
            places[index].latest.append(flow)
            // Not at each one: a chat has thousands to one site.
            if places[index].latest.count >= kept * 4 { places[index].latest.removeFirst(places[index].latest.count - kept) }
        }
        for index in places.indices { places[index].latest = places[index].latest.suffix(kept).reversed() }
        return places.reversed()
    }
    static func name(_ flow: NetFlow) -> String {
        if let service = flow.service { return service.name }
        guard !(flow.cause == .model && !flow.online) else { return "On this Mac" }
        guard let host = flow.host else { return flow.address }
        return [80, 443].contains(flow.port) || flow.modelElsewhere ? host : ChatNetwork.joined(host, flow.port)
    }
    static func why(_ flow: NetFlow, who: NetWho? = nil, harness: String) -> String {
        // A service that is shut says so at once: else its row reads as if Docker, say, were broken.
        if flow.service != nil, let detail = flow.detail { return detail }
        return switch flow.cause {
        // Under these headings nothing else says who asked.
        case .harness(nil) where who == .near || who == .here, .unknown where who == .near || who == .here:
            flow.chain.count > 1 ? flow.process : harness + " itself"
        case .model: flow.online ? "Your prompts and the replies" : "Your prompts and the replies stay here"
        case .harness(let what?): NetCause.said(what)
        // Its own program, or one that it started: which one is all that is known.
        case .harness(nil), .unknown: flow.chain.count > 1 ? "Its program \(flow.process), reason not known" : "Reason not known"
        case .command(let words): words
        case .tool(let name): name == "WebFetch" ? "WebFetch read a page" : name
        case .mcp(let name): name + (flow.detail == NetToolServer.project ? ", from this project’s settings" : ", added by you")
        }
    }

    /// macOS kept the newest attempt from the device, and nothing has got there.
    var held: Bool { latest.first?.stopped == .macos && stopped + unanswered == count }
    /// Its line is there whole, however narrow the column: it says what to do, or why a service is shut.
    var whole: Bool { held || latest.first?.service != nil }
    /// At the row's end: how much went each way, or that nothing did.
    var amount: String {
        if stopped == count || held { return "Stopped" }
        if stopped + unanswered == count { return "No answer" }
        return NetBytes.both(sent: sent, received: received)
    }
    /// Under the name: why, and how often.
    var line: String {
        var parts = [why]
        if held { parts.append(LocalNetworkAsk.words) }
        if who != .model, count > 1 { parts.append("\(count) times") }
        if stopped > 0, stopped < count { parts.append("\(stopped) stopped") }
        return parts.joined(separator: " · ")
    }
    /// The amount in words, for VoiceOver.
    var spoken: String { stopped + unanswered == count ? amount.lowercased() : NetBytes.spoken(sent: sent, received: received) }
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
        ("Block \(site) for this chat?", "Then \(site) is blocked for every program of this chat, with every name under it. " + limits + " " + costs(harness) + EndedServers.ends(servers))
    }
    /// Under Block Internet: what being on or off means, or why it can't help.
    static func block(on: Bool, wait: NetworkWait?, place: String?, allowed: Int, lan: Bool = false, harness: String) -> String {
        // Open until then, and said so: nothing is called blocked before it is.
        if let wait { return on ? waits(wait) : wait.ends ? "Still open. Blocks when the reply ends." : "Still open. Blocks once the chat starts again." }
        if place != nil { return on ? "It holds the chat’s programs, but the model isn’t on this Mac." : "Can’t help here: the model isn’t on this Mac." }
        guard on else { return "Keeps the chat to this Mac and the model on it." }
        let reach = allowed == 0 ? lan ? "Only this Mac, the model on it and your network." : "Only this Mac and the model on it." : "Only this Mac, its model and \(allowed == 1 ? "the site" : "the \(allowed) sites") you allowed."
        return [reach, NetworkHub.blockGaps[harness]].compactMap { $0 }.joined(separator: " ")
    }
    /// Under Block Internet, for a chat that is blocked because nobody can say whether the person had blocked it, or for a `new`
    /// one whether new chats are to begin so.
    static func untold(_ reading: NetworkBook.Reading, new: Bool = false) -> String {
        switch reading {
        case .reading: new ? "Blocked until the Keychain says whether you want new chats blocked." : "Blocked until the Keychain says whether you had blocked this chat."
        case .refused: "The Keychain can’t be read. " + (new ? "You may want new chats blocked, so this one is." : "You may have blocked this chat, so it is blocked.")
        case .read: "Blocked because the Keychain hadn’t answered when the chat started."
        }
    }
    /// Under Skip Statistics and Updates: that it is asked for, and what of it stays.
    static func skip(on: Bool, wait: NetworkWait?, blocked: Bool, harness: String, name: String) -> String {
        if let wait { return waits(wait) }
        if blocked { return "Not needed while the internet is blocked." }
        guard on, let gap = NetworkHub.quietGaps[harness] else { return "\(name) is asked. Commands still go out." }
        return "\(name) is asked. " + gap
    }
    static func waits(_ wait: NetworkWait) -> String { wait.ends ? "From the next message on." : "Once the chat starts again." }
    static let restarts = "Switching starts the harness again, in the same conversation where it can go on with it."
    static let blockHelp = "The harness and what it runs reach only this Mac and the local model. " + restarts
    static let skipHelp = "Asks the harness, through its own switches, not to send usage statistics or look for updates. " + restarts

    /// The question before a site is let through: it names the site and says what it costs.
    static func allow(_ allowance: NetAllowance, harness: String) -> (title: String, text: String) {
        ("Allow \(allowance.host) for this chat?",
         (allowance.commands ? "Commands the agent runs can then send anything they can read" : "\(harness) can then send anything it can read")
            + " to \(allowance.host), your files too. "
            + "It counts until this chat is closed or you take it back. Everything else stays blocked, also for the browser beside the chat.")
    }
}

// MARK: The page

struct NetworkPage: View {
    let state: PickerState
    let chat: OpenChat
    @Environment(\.networkHub) private var standIn
    /// The rows and the groups that are open.
    @State private var opened: Set<String>
    @State private var more: [NetWho: Int] = [:]
    /// The site that the person is asked about.
    @State private var asking: Ask?
    enum Ask: Equatable { case allow(NetAllowance), block(String) }
    /// The ports of the servers that end when the chat starts again for it.
    @State private var ending: [Int] = []
    @State private var fencing = false
    /// A group shows this many rows, and at each click so many more: a chat can have reached thousands of places.
    static let most = 5, page = 100
    /// The page's margins.
    static let margin: CGFloat = 16

    /// `opened`: the rows that are open at first, for the pictures.
    init(state: PickerState, chat: OpenChat, opened: Set<String> = []) {
        self.state = state
        self.chat = chat
        _opened = State(initialValue: opened)
    }

    var body: some View {
        let hub = standIn ?? state.network, id = chat.id
        let summary = hub.summary(id), blocked = hub.blocked.contains(id), unwatched = hub.unwatched.contains(id)
        let allowed = hub.allowedHosts(id), passes = hub.allowed[id] ?? [], shut = hub.sites[id] ?? [], place = summary.modelHost ?? state.modelElsewhere(chat)
        let outside = hub.outside[id] ?? []
        let answer = NetworkAnswer(summary, blocked: blocked, watched: !unwatched, problem: unwatched && hub.policy.watch ? hub.reasons[id] ?? hub.problem : nil,
                                   place: place, allowed: blocked ? allowed : [], shut: blocked ? 0 : shut.count, lan: hub.lan(id) == true, over: chat.over,
                                   outside: outside, looked: hub.outside[id] != nil || hub.stopOutside == nil, certain: hub.outsideCertain, untraced: hub.untraced.contains(id))
        let rules = NetChoices(passes: blocked ? passes : [], shut: blocked ? [] : shut)
        let places = Dictionary(grouping: rules.first(NetPlace.list(hub.flows[id] ?? [], harness: chat.harness.name)), by: \.who)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(ChatMarks.shown(answer.title)).font(.title2.weight(.semibold)).foregroundStyle(answer.looks ? AnyShapeStyle(NetTone.orange) : AnyShapeStyle(.primary))
                        .accessibilityAddTraits(.isHeader)
                    Text(ChatMarks.shown(answer.line)).font(.system(size: 13)).monospacedDigit().foregroundStyle(ChatInk.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .help(answer.help)
                .padding(.horizontal, Self.margin).padding(.bottom, 14)
                switches(hub, place: place, allowed: allowed.count)
                    .padding(.horizontal, Self.margin - 4).padding(.bottom, 16)
                if !outside.isEmpty, hub.enclosed.contains(id) {
                    NetStrays(strays: outside, stops: hub.strayStops) { hub.stopOutside?(id, $0) }
                        .padding(.horizontal, Self.margin - 4).padding(.bottom, 16)
                }
                sites(hub)
                    .padding(.horizontal, Self.margin - 4).padding(.bottom, 16)
                ForEach(place == nil ? NetWho.allCases : [.model] + NetWho.allCases.dropLast(), id: \.self) { who in
                    if let rows = places[who], !rows.isEmpty { group(who, rows, hub: hub, rules: rules) }
                }
                foot(hub)
            }
            .padding(.top, 10).padding(.bottom, 14)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Network")
        .alert(asking.map { words($0).title } ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { asked in
            switch asked {
            case .allow(let allowance): Button("Allow") { hub.allow(id, allowance) }
            case .block(let site): Button("Block") { state.say(site, on: false, in: chat, always: false, on: hub) }
            }
            Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
        } message: { Text(words($0).text) }
        .sheet(isPresented: $fencing) { FenceSheet(state: state, path: chat.folder, tool: chat.tool) }
    }

    private func words(_ asked: Ask) -> (title: String, text: String) {
        switch asked {
        case .allow(let allowance): NetworkWords.allow(allowance, harness: chat.harness.name)
        case .block(let site): NetworkWords.block(site, harness: chat.harness.name, servers: ending)
        }
    }

    // MARK: The switches

    private func switches(_ hub: NetworkHub, place: String?, allowed: Int) -> some View {
        let id = chat.id, runs = hub.switches(of: id), wanted = hub.wanted(id), wait = hub.waiting[id]
        return VStack(alignment: .leading, spacing: 0) {
            control("Block Internet",
                    hub.untold[id].flatMap { runs.blocked && wanted.blocked ? NetworkWords.untold(state.networks.reading, new: $0.new) : nil } ?? NetworkWords.block(on: runs.blocked, wait: wanted.blocked == runs.blocked ? nil : wait, place: place, allowed: allowed, lan: hub.lan(id) == true, harness: chat.tool),
                    help: NetworkWords.blockHelp, on: wanted.blocked, waits: wanted.blocked != runs.blocked, now: wanted.blocked ? "Block Now" : "Now") {
                hub.change(id, blocked: $0, quiet: wanted.quiet)
            }
            // One that can only be switched off can't be switched on: the model could not be reached.
            .disabled(place != nil && !wanted.blocked)
            Divider().padding(.leading, 12)
            // With the internet open the local network is, too. It is asked about where it would be closed.
            if let lan = hub.lan(id), runs.blocked || !lan {
                control("Local Network", NetworkWords.lan(on: lan, blocked: runs.blocked), help: NetworkWords.lanHelp, on: lan, waits: false) { hub.setLAN(id, $0) }
                Divider().padding(.leading, 12)
            }
            control(NetworkWords.skip,
                    NetworkWords.skip(on: runs.quiet, wait: wanted.quiet == runs.quiet ? nil : wait, blocked: runs.blocked && place == nil, harness: chat.tool, name: chat.harness.name),
                    help: NetworkWords.skipHelp, on: wanted.quiet, waits: wanted.quiet != runs.quiet) {
                hub.change(id, blocked: wanted.blocked, quiet: $0)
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

    @ViewBuilder private func sites(_ hub: NetworkHub) -> some View {
        let id = chat.id, list = hub.list(id), blocked = hub.blocked.contains(id), project = state.projectName(of: chat)
        if let why = state.sitesRefused(chat, on: hub) {
            VStack(alignment: .leading, spacing: 5) {
                YourSites.heading
                Text(why).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4)
        } else {
            VStack(alignment: .leading, spacing: 7) {
                if project != nil, state.networks.of(chat.folder).doubted { SitesDoubt { state.networks.settle(chat.folder, trust: $0) } }
                YourSites(rows: list.all.filter { !blocked || !$0.on }.map { site in
                    .init(site: site, line: NetworkWords.site(site, above: list.above(site.name), blocked: blocked, from: NetworkWords.from(list.given.contains(site.name) ? project : nil, state.networks.keeping(site.name, in: chat.folder))))
                }, rest: blocked, blocked: blocked) { site, on in
                    if on { state.say(site.name, on: true, in: chat, always: false, on: hub) } else { block(site.name, hub) }
                } choices: { site in
                    let always = project.flatMap { list.given.contains(site.name) ? nil : YourSites.Choice(title: "Always in \($0)") { state.say(site.name, on: site.on, in: chat, always: true, on: hub) } }
                    return [always, .init(title: "Remove from This Chat", destructive: true) { hub.arrange(id) { $0.remove(site.name) } }].compactMap { $0 }
                } sheet: {
                    AddSite(project: project, costs: !blocked && state.startsAgain(chat, on: hub) ? NetworkWords.costs(chat.harness.name) : nil, blocked: list.off) { state.say($0, on: false, in: chat, always: $1, on: hub) }
                }
                if let held = NetworkWords.held(list, enclosed: hub.enclosed.contains(id), holds: hub.holds(id), wait: hub.waiting[id], blocked: blocked, over: chat.over) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(held).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
                        if !hub.holds(id), hub.waiting[id] != nil {
                            Spacer(minLength: 0)
                            let now = restart()
                            Button(now.title, action: now.act).controlSize(.small).fixedSize().help(now.help).accessibilityLabel("Restart Now")
                        }
                    }
                    .padding(.horizontal, 4)
                }
            }
        }
    }
    /// Only the first one costs a start and the programs that go around the app, so only that one is asked about.
    private func block(_ site: String, _ hub: NetworkHub) {
        if state.startsAgain(chat, on: hub) {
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

    // MARK: The rows

    @ViewBuilder private func group(_ who: NetWho, _ rows: [NetPlace], hub: NetworkHub, rules: NetChoices) -> some View {
        let shown = Self.most + more[who, default: 0], folded = rows.count > shown + 1
        Text(who.title(chat.harness.name)).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(ChatInk.secondary)
            .padding(.horizontal, Self.margin).padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
        ForEach(folded ? Array(rows.prefix(shown)) : rows) { place in
            NetPlaceRow(place: place, open: opened.contains(place.id), rule: rules.of(place), always: always(rules.of(place), hub), asks: state.startsAgain(chat, on: hub),
                        offer: place.latest.lazy.compactMap(hub.offer).first, blockable: place.latest.lazy.compactMap(hub.canBlock).first,
                        toggle: { if opened.remove(place.id) == nil { opened.insert(place.id) } }) { act($0, hub) }
        }
        if folded {
            Button("Show \(min(Self.page, rows.count - shown)) More") { more[who, default: 0] += Self.page }
                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
                .padding(.horizontal, Self.margin).padding(.vertical, 5)
        }
        Color.clear.frame(height: 12)
    }

    /// The project that a blocked site could be blocked in for good. Nil when it is, or there is none.
    private func always(_ rule: NetChoices.Rule?, _ hub: NetworkHub) -> String? {
        guard case .blocked(let site) = rule, !hub.list(chat.id).given.contains(site) else { return nil }
        return state.projectName(of: chat)
    }
    private func act(_ step: NetPlaceRow.Step, _ hub: NetworkHub) {
        let id = chat.id
        switch step {
        case .allow(let allowance): asking = .allow(allowance)
        case .takeBack(let allowance): hub.disallow(id, allowance)
        case .block(let site): block(site, hub)
        case .unblock(let site): state.say(site, on: true, in: chat, always: false, on: hub)
        case .always(let site): state.say(site, on: false, in: chat, always: true, on: hub)
        }
    }

    private func foot(_ hub: NetworkHub) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let dropped = hub.dropped[chat.id], dropped > 0 {
                Text("\(dropped) older connection\(dropped == 1 ? " is" : "s are") not counted here.")
            }
            if hub.policy.keepHistory {
                Button("Network History…") { state.openNetworkHistory(NetworkHistoryChat(chat)) }.buttonStyle(.plain)
                    .help("What this chat’s programs reached, over days and months")
            }
        }
        .font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
        .padding(.horizontal, Self.margin).padding(.top, 2)
    }
}

/// What the person chose for single sites of a chat: let through while the internet is blocked, or blocked while it is open.
struct NetChoices: Equatable {
    var passes: Set<NetAllowance> = []
    var shut: Set<String> = []

    enum Rule: Equatable { case allowed(NetAllowance), blocked(String) }
    /// The choice that a row is under. A blocked site takes the names under it with it.
    func of(_ place: NetPlace) -> Rule? {
        if let pass = place.latest.lazy.compactMap(\.allowance).first(where: passes.contains) { return .allowed(pass) }
        guard !shut.isEmpty, let host = (place.latest.first?.host ?? place.name) as String?, let name = NetAllowance.name(host) else { return nil }
        return shut.first { name == $0 || name.hasSuffix("." + $0) }.map(Rule.blocked)
    }
    /// The rows with the sites let through at the top of their groups, and a row for one that has none, so that nothing the
    /// person let through is out of sight. The blocked ones have a list of their own (`YourSites`).
    func first(_ places: [NetPlace]) -> [NetPlace] {
        guard !passes.isEmpty else { return places }
        let ruled = places.map { ($0, of($0)) }
        let seen = ruled.compactMap(\.1)
        let bare = passes.filter { !seen.contains(.allowed($0)) }.sorted { $0.host < $1.host }.map {
            NetPlace(who: $0.commands ? .command : .tool, name: $0.host, why: "Allowed by you", latest: [], pass: $0)
        }
        return bare + ruled.filter { $0.1 != nil }.map(\.0) + ruled.filter { $0.1 == nil }.map(\.0)
    }
}

/// One site for one reason. The row is a button that opens and closes what is known of its connections; its menu has the
/// same choices as the open row.
struct NetPlaceRow: View {
    enum Step { case allow(NetAllowance), takeBack(NetAllowance), block(String), unblock(String), always(String) }
    let place: NetPlace
    let open: Bool
    /// What the person chose for it.
    let rule: NetChoices.Rule?
    /// The project that Always is offered for, of a blocked one.
    var always: String? = nil
    /// Blocking it is asked about first.
    var asks = false
    /// What the person can let through of it, or block. Nil where that isn't offered.
    let offer: NetAllowance?
    var blockable: String? = nil
    let toggle: () -> Void
    let act: (Step) -> Void
    @State private var hovering = false

    /// What there is to choose for the row now, in words and what each does, and what to know of it.
    private var choices: (all: [(title: String, step: Step)], note: String?) {
        switch rule ?? place.pass.map(NetChoices.Rule.allowed) {
        case .allowed(let pass): return ([("Block Again", .takeBack(pass))], nil)
        case .blocked(let site): return ([("Unblock \(site)", .unblock(site))] + (always.map { [("Always in \($0)", .always(site))] } ?? []), nil)
        case nil:
            if let offer { return ([("Allow for This Chat…", .allow(offer))], "Anything the chat can read could be sent there.") }
            guard let blockable else { return ([], nil) }
            return ([(asks ? "Block…" : "Block", .block(blockable))], NetworkWords.limits)
        }
    }
    private var amount: String {
        switch rule ?? place.pass.map(NetChoices.Rule.allowed) {
        case .allowed: place.count == place.stopped ? "Allowed" : place.amount
        case .blocked: "Blocked"
        case nil: place.amount
        }
    }
    /// Why, and beside an amount that says the rest, that it is there at the person's word.
    private var line: String {
        if case .allowed? = rule, place.count > place.stopped { return place.line + " · allowed" }
        return place.line
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(ChatMarks.shown(place.name)).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Text(amount).font(.system(size: 12)).monospacedDigit().foregroundStyle(ChatInk.secondary).fixedSize()
                    }
                    if place.name != "On this Mac" {
                        Text(ChatMarks.shown(line)).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(ChatInk.secondary)
                            .lineLimit(place.whole ? nil : 1).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel([ChatMarks.shown(place.name), line, rule == nil ? place.spoken : amount.lowercased()].joined(separator: ", "))
            .accessibilityValue(open ? "Open" : "")
            .accessibilityHint(open ? "Hides the details" : "Shows its connections")
            if open {
                VStack(alignment: .leading, spacing: 7) {
                    NetPlaceDetails(place: place)
                    let choices = choices
                    if !choices.all.isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            ForEach(choices.all, id: \.title) { choice in Button(choice.title) { act(choice.step) }.controlSize(.small).fixedSize() }
                            if let note = choices.note {
                                Text(note).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(.horizontal, 8).padding(.top, 2).padding(.bottom, 9)
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(open ? 0.05 : hovering ? 0.035 : 0))
        }
        .padding(.horizontal, NetworkPage.margin - 8)
        .onHover { hovering = $0 }
        .contextMenu {
            let all = choices.all
            if !all.isEmpty {
                ForEach(all, id: \.title) { choice in Button(choice.title) { act(choice.step) } }
                Divider()
            }
            if place.latest.first?.service == nil {
                Button("Copy Host") { Self.copy(place.latest.first?.host ?? place.name) }
                if let address = place.latest.first?.address { Button("Copy Address") { Self.copy(address) } }
            }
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
                    Text(flow.chain.joined(separator: " › ")).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(ChatInk.secondary)
                        .accessibilityLabel("Programs: " + flow.chain.joined(separator: ", then "))
                }
                if let detail = flow.detail, !detail.isEmpty, detail != place.why {
                    Text(ChatMarks.shown(detail)).font(.system(size: 12, design: flow.cause.kind == .command || flow.cause.kind == .tool ? .monospaced : .default))
                        .lineLimit(6).textSelection(.enabled)
                }
                // The whole name, which the row may cut in the middle.
                if let host = flow.host, host.count > 30 { Text(ChatMarks.shown(host)).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).textSelection(.enabled) }
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(place.latest) { Text(Self.facts($0)) }
                    if place.count > place.latest.count { Text("and \(place.count - place.latest.count) before") }
                }
                .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(ChatInk.secondary).textSelection(.enabled)
            } else {
                Text("Nothing has asked for it yet.").font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One connection: when, where to, how much, how it ended and how it was seen.
    static func facts(_ flow: NetFlow) -> String {
        var parts = [time(flow.started), flow.address]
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
