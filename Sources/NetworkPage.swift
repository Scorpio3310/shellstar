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

    /// `place`: where the chat's model runs when that is not on this Mac, also before anything went there. `allowed`: the
    /// sites the person lets through although the rest is blocked.
    init(_ summary: NetSummary, blocked: Bool, watched: Bool = true, problem: String? = nil, place: String? = nil, allowed: [String] = []) {
        let stopped = summary.blocked == 0 ? nil : summary.blocked == 1 ? "1 attempt was stopped." : "\(summary.blocked) attempts were stopped."
        let bytes = NetBytes.both(sent: summary.sent, received: summary.received)
        func sites(_ count: Int) -> String { count == 1 ? "1 site was reached" : "\(count) sites were reached" }
        func said(_ parts: String?...) -> String { parts.compactMap { $0 }.joined(separator: " ") }
        if let place = summary.modelHost ?? place {
            title = "Your prompts leave this Mac"
            line = "The model runs at \(place). What the chat reads and writes goes there"
                + (summary.modelSent > 0 ? ": \(NetBytes.text(summary.modelSent)) so far." : ".")
            looks = true
        } else if blocked, !allowed.isEmpty {
            title = allowed.count == 1 ? "Only \(allowed[0]) can be reached" : "Only \(allowed.count) sites can be reached"
            line = said("You allowed \(allowed.count == 1 ? "it" : "them") until this chat is closed.", stopped)
        } else if blocked {
            title = "Nothing leaves this Mac"
            // What was reached before the chat was blocked stays in the list.
            let before = summary.hosts > 0 ? sites(summary.hosts) + " before." : nil
            line = !watched ? "What the chat tries is not listed, as it runs without a proxy of its own."
                : stopped == nil && before == nil ? "The chat reaches only this Mac and the model on it." : said(stopped, before)
        } else if !watched || problem != nil {
            title = "Not watched"
            line = "What this chat sends can’t be shown" + (problem.map { ": " + Self.sentence($0) } ?? ". Watch Network Traffic in Settings › Chats counts for new chats.")
            looks = true
        } else if summary.hosts > 0 {
            title = sites(summary.hosts)
            line = bytes + ". " + (summary.modelLeft ? "Earlier prompts went to a model elsewhere." : "The model runs on this Mac.")
        } else {
            title = "Nothing has left this Mac"
            line = summary.modelSent + summary.modelReceived > 0 ? "Only the model on it was reached." : "Nothing has been reached yet."
        }
    }
    private static func sentence(_ text: String) -> String { text.hasSuffix(".") ? text : text + "." }
}

// MARK: Who went where

/// Who made a connection, as the page groups them.
enum NetWho: Int, CaseIterable, Sendable {
    case command, tool, harness, model

    init(_ cause: NetCause) {
        self = switch cause.kind {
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
    var id: String { "\(who.rawValue) \(name) \(why)" }
    static let kept = 8

    /// A chat's connections, the oldest first, as rows: a site that is new comes to the top of its group, and the rows that
    /// are there keep their order, so that nothing moves under the pointer. `all`: what stayed on this Mac too, such as a
    /// dev server; the model is always there.
    static func list(_ flows: [NetFlow], harness: String) -> [NetPlace] {
        struct Key: Hashable { var who: NetWho; var name: String; var why: String }
        var at: [Key: Int] = [:], places: [NetPlace] = []
        for flow in flows where flow.online || flow.cause == .model {
            let who = NetWho(flow.cause), name = name(flow), why = why(flow, harness: harness)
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
        guard !(flow.cause == .model && !flow.online) else { return "On this Mac" }
        guard let host = flow.host else { return flow.address }
        return [80, 443].contains(flow.port) || flow.modelElsewhere ? host : ChatNetwork.joined(host, flow.port)
    }
    static func why(_ flow: NetFlow, harness: String) -> String {
        switch flow.cause {
        case .model: flow.online ? "Your prompts and the replies" : "Your prompts and the replies stay here"
        case .harness(let what?): NetCause.said(what)
        // Its own program, or one that it started: which one is all that is known.
        case .harness(nil), .unknown: flow.chain.count > 1 ? "Its program \(flow.process), reason not known" : "Reason not known"
        case .command(let words): words
        case .tool(let name): name == "WebFetch" ? "WebFetch read a page" : name
        case .mcp(let name): name + (flow.detail == NetToolServer.project ? ", from this project’s settings" : ", added by you")
        }
    }

    /// At the row's end: how much went each way, or that nothing did.
    func amount(allowed: Bool) -> String {
        if stopped == count { return allowed ? "Allowed" : "Stopped" }
        if stopped + unanswered == count { return "No answer" }
        return NetBytes.both(sent: sent, received: received)
    }
    /// Under the name: why, and how often.
    var line: String {
        var parts = [why]
        if who != .model, count > 1 { parts.append("\(count) times") }
        if stopped > 0, stopped < count { parts.append("\(stopped) stopped") }
        return parts.joined(separator: " · ")
    }
    /// The row in words, for VoiceOver.
    func spoken(allowed: Bool) -> String {
        let amount = stopped + unanswered == count ? amount(allowed: allowed).lowercased() : NetBytes.spoken(sent: sent, received: received)
        return ([ChatMarks.shown(name)] + [line, amount]).joined(separator: ", ")
    }
}

// MARK: The switches' words

enum NetworkWords {
    static let skip = "Skip Statistics and Updates"
    /// Under Block Internet: what being on or off means, or why it can't help.
    static func block(on: Bool, wait: NetworkWait?, place: String?, allowed: Int, harness: String) -> String {
        if let wait { return waits(wait) }
        if place != nil { return on ? "It holds the chat’s programs, but the model isn’t on this Mac." : "Can’t help here: the model isn’t on this Mac." }
        guard on else { return "Keeps the chat to this Mac and the model on it." }
        let reach = allowed == 0 ? "Only this Mac and the model on it." : "Only this Mac, its model and \(allowed == 1 ? "the site" : "the \(allowed) sites") you allowed."
        return [reach, NetworkHub.blockGaps[harness]].compactMap { $0 }.joined(separator: " ")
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
            + " to \(allowance.host), your project’s files too. "
            + "It counts until this chat is closed or you take it back. Everything else stays blocked, also for the browser beside the chat.")
    }
}

// MARK: The page

struct NetworkPage: View {
    let state: PickerState
    let chat: OpenChat
    @Environment(\.networkHub) private var standIn
    /// The rows and the groups that are open.
    @State private var opened: Set<String> = []
    @State private var whole: Set<NetWho> = []
    /// The site that the person is asked about.
    @State private var asking: NetAllowance?
    @State private var fencing = false
    /// A group shows this many rows, and the rest at a click.
    static let most = 5
    /// The page's margins: its text stands in line with the pane's tabs.
    static let margin: CGFloat = 16

    var body: some View {
        let hub = standIn ?? state.network, id = chat.id
        let summary = hub.summary(id), blocked = hub.blocked.contains(id), unwatched = hub.unwatched.contains(id)
        let allowed = hub.allowedHosts(id), passes = hub.allowed[id] ?? [], place = summary.modelHost ?? state.modelElsewhere(chat)
        let answer = NetworkAnswer(summary, blocked: blocked, watched: !unwatched, problem: unwatched && hub.policy.watch ? hub.reasons[id] ?? hub.problem : nil,
                                   place: place, allowed: blocked ? allowed : [])
        let places = Dictionary(grouping: NetPlace.list(hub.flows[id] ?? [], harness: chat.harness.name), by: \.who)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(ChatMarks.shown(answer.title)).font(.title2.weight(.semibold)).foregroundStyle(answer.looks ? AnyShapeStyle(NetTone.orange) : AnyShapeStyle(.primary))
                        .accessibilityAddTraits(.isHeader)
                    Text(ChatMarks.shown(answer.line)).font(.system(size: 13)).monospacedDigit().foregroundStyle(ChatInk.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Self.margin).padding(.bottom, 14)
                switches(hub, place: place, allowed: allowed.count)
                    .padding(.horizontal, Self.margin - 4).padding(.bottom, 16)
                ForEach(place == nil ? NetWho.allCases : [.model, .command, .tool, .harness], id: \.self) { who in
                    if let rows = places[who], !rows.isEmpty { group(who, rows, hub: hub, passes: passes) }
                }
                foot(hub)
            }
            .padding(.top, 10).padding(.bottom, 14)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Network")
        .alert(asking.map { NetworkWords.allow($0, harness: chat.harness.name).title } ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
               presenting: asking) { allowance in
            Button("Allow") { hub.allow(id, allowance) }
            Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
        } message: { Text(NetworkWords.allow($0, harness: chat.harness.name).text) }
        .sheet(isPresented: $fencing) { FenceSheet(state: state, path: chat.folder, tool: chat.tool) }
    }

    // MARK: The switches

    private func switches(_ hub: NetworkHub, place: String?, allowed: Int) -> some View {
        let id = chat.id, runs = hub.switches(of: id), wanted = hub.wanted(id), wait = hub.waiting[id]
        return VStack(alignment: .leading, spacing: 0) {
            control("Block Internet",
                    NetworkWords.block(on: runs.blocked, wait: wanted.blocked == runs.blocked ? nil : wait, place: place, allowed: allowed, harness: chat.tool),
                    help: NetworkWords.blockHelp, on: wanted.blocked, waits: wanted.blocked != runs.blocked) {
                hub.change(id, blocked: $0, quiet: wanted.quiet)
            }
            // One that can only be switched off can't be switched on: the model could not be reached.
            .disabled(place != nil && !wanted.blocked)
            Divider().padding(.leading, 12)
            control(NetworkWords.skip,
                    NetworkWords.skip(on: runs.quiet, wait: wanted.quiet == runs.quiet ? nil : wait, blocked: wanted.blocked && place == nil, harness: chat.tool, name: chat.harness.name),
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
        .background(Color(nsColor: .quaternarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func control(_ title: String, _ line: String, help: String, on: Bool, waits: Bool, set: @escaping (Bool) -> Void) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13))
                Text(line).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityHidden(true)
            Spacer(minLength: 0)
            if waits {
                Button("Now") { state.switchNow(chat.id) }.controlSize(.small)
                    .help("Ends the reply that is being written and starts \(chat.harness.name) again")
                    .accessibilityLabel("Restart Now")
            }
            Toggle(title, isOn: Binding(get: { on }, set: set)).toggleStyle(.switch).controlSize(.mini).labelsHidden()
                .accessibilityHint(line)
                .help(help)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    /// Keep to This Folder while the chat runs with it: where it was kept out of so far, and the way to its sheet.
    private var kept: some View {
        let places = Set((chat.conversation?.keptOut ?? [:]).values.joined().map(\.path)).count
        let line = places == 0 ? "On." : "On. Kept out of \(places) place\(places == 1 ? "" : "s")."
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

    @ViewBuilder private func group(_ who: NetWho, _ rows: [NetPlace], hub: NetworkHub, passes: Set<NetAllowance>) -> some View {
        let folded = rows.count > Self.most + 1 && !whole.contains(who)
        Text(who.title(chat.harness.name)).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(ChatInk.secondary)
            .padding(.horizontal, Self.margin).padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
        ForEach(folded ? Array(rows.prefix(Self.most)) : rows) { place in
            NetPlaceRow(place: place, open: opened.contains(place.id), offer: place.latest.lazy.compactMap(hub.offer).first,
                        pass: place.latest.lazy.compactMap(\.allowance).first(where: passes.contains),
                        toggle: { if opened.remove(place.id) == nil { opened.insert(place.id) } }, ask: { asking = $0 },
                        takeBack: { hub.disallow(chat.id, $0) })
        }
        if folded {
            Button("Show \(rows.count - Self.most) More") { whole.insert(who) }
                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
                .padding(.horizontal, Self.margin).padding(.vertical, 5)
        }
        Color.clear.frame(height: 12)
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

/// One site for one reason. The row is a button that opens and closes what is known of its connections.
struct NetPlaceRow: View {
    let place: NetPlace
    let open: Bool
    /// What the person can let through of it. Nil when that isn't offered.
    let offer: NetAllowance?
    /// What the person let through of it.
    let pass: NetAllowance?
    let toggle: () -> Void
    let ask: (NetAllowance) -> Void
    let takeBack: (NetAllowance) -> Void
    private var allowed: Bool { pass != nil }
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(ChatMarks.shown(place.name)).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Text(place.amount(allowed: allowed)).font(.system(size: 12)).monospacedDigit().foregroundStyle(ChatInk.secondary).fixedSize()
                    }
                    if place.name != "On this Mac" {
                        Text(ChatMarks.shown(place.line)).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(ChatInk.secondary).lineLimit(1)
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(place.spoken(allowed: allowed))
            .accessibilityValue(open ? "Open" : "")
            .accessibilityHint(open ? "Hides the details" : "Shows its connections")
            if open {
                NetPlaceDetails(place: place, offer: allowed ? nil : offer, pass: pass, ask: ask, takeBack: takeBack)
                    .padding(.horizontal, 8).padding(.top, 2).padding(.bottom, 9)
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(open ? 0.05 : hovering ? 0.035 : 0))
        }
        .padding(.horizontal, NetworkPage.margin - 8)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Copy Host") { Self.copy(place.latest.first?.host ?? place.name) }
            if let address = place.latest.first?.address { Button("Copy Address") { Self.copy(address) } }
        }
    }
    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// An open row: the programs from the harness down to the one that connected, the command or the address a tool read, and
/// the newest connections: when, where, how much and how each ended. Under it, for one that was stopped, Allow for This Chat.
struct NetPlaceDetails: View {
    let place: NetPlace
    let offer: NetAllowance?
    let pass: NetAllowance?
    let ask: (NetAllowance) -> Void
    let takeBack: (NetAllowance) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let flow = place.latest.first {
                if flow.chain.count > 1 {
                    Text(flow.chain.joined(separator: " › ")).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(ChatInk.secondary)
                        .accessibilityLabel("Programs: " + flow.chain.joined(separator: ", then "))
                }
                if let detail = flow.detail, !detail.isEmpty, detail != place.why {
                    Text(ChatMarks.shown(detail)).font(.system(size: 12, design: flow.cause.kind == .command || flow.cause.kind == .tool ? .monospaced : .default))
                        .lineLimit(6)
                }
                // The whole name, which the row may cut in the middle.
                if let host = flow.host { Text(ChatMarks.shown(host)).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary) }
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(place.latest) { Text(Self.facts($0)) }
                    if place.count > place.latest.count { Text("and \(place.count - place.latest.count) before") }
                }
                .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(ChatInk.secondary)
            }
            if let offer {
                Button("Allow for This Chat…") { ask(offer) }.controlSize(.small).padding(.top, 2)
                    .help("Lets this chat reach \(offer.host) although the internet is blocked. It asks first.")
            } else if let pass {
                Button("Stop Again") { takeBack(pass) }.controlSize(.small).padding(.top, 2)
                    .help("Blocks \(pass.host) again and ends its open connections")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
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
