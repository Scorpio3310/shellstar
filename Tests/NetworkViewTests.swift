import AppKit
import SwiftUI

// What the person sees of the chats' connections: the toolbar's Network button and its popover, the Network tab beside
// the browser, the Network History window and the chips that say why. `SHELLSTAR_TEST_ONLY=network` runs these with the
// other network checks; `SHELLSTAR_RENDER_ONLY=network ./build/BrowserTests --render` draws their pictures alone.
extension Tests {
    static func networkViews(_ temp: URL) async throws {
        networkViewWords()
        networkViewAnswers()
        networkViewPlaces()
        try await networkViewHistorySums()
        try await networkViewWindow(temp)
        try await networkViewHistoryWindow(temp)
    }

    /// A chat's connections as the checks and the pictures have them: the local model, a program that went around the
    /// proxy, the harness's update and telemetry, a command's install and a web tool, the oldest first.
    static func networkViewSample(_ chat: UUID, start: Date = Date(timeIntervalSinceNow: -150)) -> [NetFlow] {
        func flow(_ id: Int64, _ at: TimeInterval, _ host: String?, _ address: String, _ cause: NetCause, sent: Int64, received: Int64,
                  outcome: NetOutcome = .closed, seen: NetSource = .proxy, chain: [String] = ["claude"], detail: String? = nil) -> NetFlow {
            NetFlow(id: id, chat: chat, started: start.addingTimeInterval(at), ended: outcome == .open ? nil : start.addingTimeInterval(at + 1.4),
                    host: host, address: address, port: Int(address.split(separator: ":").last ?? "") ?? 443, seenBy: seen, chain: chain,
                    cause: cause, sent: sent, received: received, outcome: outcome, detail: detail)
        }
        return [
            flow(1, 0, "127.0.0.1", "127.0.0.1:8000", .model, sent: 1_200_000, received: 640_000, outcome: .open),
            flow(2, 8, nil, "20.250.119.72:443", .harness(nil), sent: 1_900, received: 9_800, seen: .socket, chain: ["claude", "node"]),
            flow(3, 10, "downloads.claude.ai", "160.79.104.10:443", .harness("update"), sent: 4_000, received: 10_300_000),
            flow(4, 89, "registry.npmjs.org", "104.16.24.34:443", .command("npm install"), sent: 9_000, received: 1_200_000,
                 chain: ["claude", "zsh", "npm", "node"], detail: "npm install zod"),
            flow(5, 116, "example.com", "93.184.215.14:443", .tool("WebFetch"), sent: 1_000, received: 6_000, detail: "https://example.com/"),
            flow(6, 120, "api.anthropic.com", "160.79.104.10:443", .harness("telemetry"), sent: 316_000, received: 16_000, outcome: .open),
        ]
    }

    /// The same chat with Block Internet on: the harness tried twice for its telemetry and once for its update.
    static func networkViewBlockedSample(_ chat: UUID, start: Date = Date(timeIntervalSinceNow: -90)) -> [NetFlow] {
        func tried(_ id: Int64, _ at: TimeInterval, _ host: String, _ cause: NetCause) -> NetFlow {
            NetFlow(id: id, chat: chat, started: start.addingTimeInterval(at), ended: start.addingTimeInterval(at), host: host,
                    address: host + ":443", port: 443, seenBy: .proxy, chain: ["claude"], cause: cause, outcome: .blocked)
        }
        return [
            NetFlow(id: 1, chat: chat, started: start, host: "127.0.0.1", address: "127.0.0.1:8000", port: 8000, seenBy: .socket,
                    chain: ["claude"], cause: .model, sent: 1_200_000, received: 640_000, outcome: .open),
            tried(2, 3, "api.anthropic.com", .harness("telemetry")),
            tried(3, 4, "downloads.claude.ai", .harness("update")),
            tried(4, 60, "api.anthropic.com", .harness("telemetry")),
        ]
    }

    // MARK: Words

    private static func networkViewWords() {
        let sizes: [(Int64, String)] = [(0, "0 B"), (999, "999 B"), (1_000, "1 KB"), (1_900, "1.9 KB"), (9_800, "9.8 KB"), (16_000, "16 KB"),
                                        (316_000, "316 KB"), (999_400, "999 KB"), (999_600, "1 MB"), (1_200_000, "1.2 MB"),
                                        (10_300_000, "10.3 MB"), (30_000_000, "30 MB"), (610_000_000, "610 MB"), (1_500_000_000, "1.5 GB"), (-5, "0 B")]
        for (bytes, words) in sizes { check(NetBytes.text(bytes) == words, "\(bytes) bytes are said as \(words)") }
        check(NetBytes.both(sent: 412_000, received: 11_600_000) == "↑ 412 KB ↓ 11.6 MB"
              && NetBytes.spoken(sent: 412_000, received: 11_600_000) == "sent 412 KB, received 11.6 MB",
              "Both ways, with arrows, and in words for VoiceOver")

        let online = NetworkStatus(summary: NetSummary(hosts: 5, sent: 412_000, received: 11_600_000), blocked: false, watched: true)
        check(online.mode == .online && online.words == "Online · 5 hosts" && online.count == 5 && online.symbol == "arrow.up.arrow.down.circle"
              && online.tint == .green && online.help == "Online · 5 hosts. ↑ 412 KB ↓ 11.6 MB so far.",
              "Online: green, with the hosts on the button, and the totals in the tooltip")
        check(NetworkStatus(summary: NetSummary(hosts: 1), blocked: false, watched: true).words == "Online · 1 host", "One host is one host")
        let offline = NetworkStatus(summary: NetSummary(blocked: 3, modelSent: 10), blocked: true, watched: true)
        check(offline.mode == .offline && offline.words == "Offline · 3 blocked" && offline.count == 3 && offline.symbol == online.symbol
              && offline.tint == .orange && offline.help.hasSuffix("3 attempts to go online were stopped."),
              "Blocked: orange, the same arrows, with the attempts the proxy stopped on the button")
        let quiet = NetworkStatus(summary: NetSummary(), blocked: true, watched: true)
        check(quiet.words == "Offline" && quiet.count == nil && !quiet.help.contains("attempt"),
              "Blocked with nothing stopped yet says Offline, and never “0 blocked”")
        let local = NetworkStatus(summary: NetSummary(modelSent: 1_200, modelReceived: 640), blocked: false, watched: true)
        check(local.mode == .local && local.words == "Local only" && local.count == nil && local.tint == nil
              && local.help == "Nothing in this chat has gone online so far: only the local model was reached.",
              "Nothing off the Mac: Local only, plain and without a number")
        check(NetworkStatus(summary: NetSummary(), blocked: false, watched: true).help == "Nothing in this chat has gone online so far.",
              "Nothing at all yet")
        let unwatched = NetworkStatus(summary: NetSummary(hosts: 2), blocked: false, watched: false)
        let failed = NetworkStatus(summary: NetSummary(), blocked: false, watched: true, problem: "The chat's proxy could not start")
        check(unwatched.mode == .unwatched && unwatched.words == "Not watched" && unwatched.count == nil && unwatched.tint == nil
              && unwatched.help.hasSuffix("Settings turns watching on.")
              && failed.words == "Not watched" && failed.help == "Shellstar does not see this chat's connections: The chat's proxy could not start.",
              "Not watched, when watching is off or could not start: honest rather than an empty list")
        check(NetworkStatus(summary: NetSummary(), blocked: true, watched: false).words == "Offline",
              "Blocked is said even when the connections are not watched: the block holds without them")
        check(["network", "network.slash"].allSatisfy { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil },
              "Both symbols are there")
        let colours = [NetCause.Kind.model, .harness, .tool, .command, .mcp].map(NetCauseChip.colour)
        check(Set(colours).count == 5 && NetCauseChip.colour(.model) == .green && NetCauseChip.colour(.harness) == .orange
              && NetCauseChip.colour(.command) == .yellow && NetCauseChip.colour(.mcp) == .teal,
              "Each cause has a colour of its own: Model green, Harness orange, Tool violet, Command yellow, MCP teal")
        check(NetPlaceDetails.duration(0.0004) == "1 ms" && NetPlaceDetails.duration(1.4) == "1.4 s" && NetPlaceDetails.duration(75) == "1 min 15 s",
              "How long a connection took")
    }

    /// The headline and its line in every state: never more than is known, and orange only where the person should look.
    private static func networkViewAnswers() {
        func says(_ answer: NetworkAnswer, _ title: String, _ line: String, looks: Bool = false, _ what: String) {
            check(answer.title == title && answer.line == line && answer.looks == looks, "\(what): “\(answer.title)” “\(answer.line)”")
        }
        let model = NetSummary(modelSent: 1_200, modelReceived: 640), online = NetSummary(hosts: 5, sent: 332_000, received: 11_500_000, modelSent: 10)
        says(NetworkAnswer(NetSummary(), blocked: false), "Nothing has left this Mac", "Nothing has been reached yet.", "Nothing at all yet")
        says(NetworkAnswer(model, blocked: false), "Nothing has left this Mac", "Only the model on it was reached.", "A local chat")
        says(NetworkAnswer(online, blocked: false), "5 sites were reached", "↑ 332 KB ↓ 11.5 MB. The model runs on this Mac.", "Online")
        says(NetworkAnswer(NetSummary(hosts: 1, sent: 1_000, modelLeft: true), blocked: false), "1 site was reached", "↑ 1 KB ↓ 0 B. Earlier prompts went to a model elsewhere.", "The model came back to this Mac")
        says(NetworkAnswer(NetSummary(hosts: 3, near: 1), blocked: false, shut: 2), "2 sites were reached", "↑ 0 B ↓ 0 B. 1 device on your network too. 2 sites are blocked.", "With a device on the network and blocked sites")
        says(NetworkAnswer(NetSummary(hosts: 2, near: 2, sent: 4_000), blocked: false), "Only your network was reached", "2 devices, ↑ 4 KB ↓ 0 B.", "Only the network")
        says(NetworkAnswer(model, blocked: true), "Nothing leaves this Mac", "The chat reaches only this Mac and the model on it.", "Blocked, and nothing tried")
        says(NetworkAnswer(NetSummary(blocked: 1), blocked: true), "Nothing leaves this Mac", "1 attempt was stopped.", "Blocked, one attempt")
        says(NetworkAnswer(NetSummary(hosts: 5, blocked: 2), blocked: true), "Nothing leaves this Mac", "2 attempts were stopped. 5 sites were reached before.", "Blocked after it was online")
        says(NetworkAnswer(model, blocked: true, lan: true), "Nothing goes to the internet", "The chat reaches only this Mac, the model on it and your network.", "Blocked, with the local network")
        says(NetworkAnswer(NetSummary(blocked: 2), blocked: true, allowed: ["mcp.figma.com"]), "Only mcp.figma.com can be reached", "You allowed it until this chat is closed. 2 attempts were stopped.", "One site let through")
        says(NetworkAnswer(NetSummary(), blocked: true, allowed: ["a.example", "b.example"]), "Only 2 sites can be reached", "You allowed them until this chat is closed.", "Two sites let through")
        says(NetworkAnswer(NetSummary(), blocked: false, place: "ollama.com"), "Your prompts leave this Mac", "The model runs at ollama.com. What the chat reads and writes goes there.", looks: true, "A cloud model, before anything was sent")
        says(NetworkAnswer(NetSummary(), blocked: false, watched: false), "Not watched", "What this chat sends can’t be shown. Watch Network Traffic in Settings › Chats counts for new chats.", looks: true, "Not watched")
        says(NetworkAnswer(NetSummary(), blocked: false, watched: false, problem: "The chat's proxy could not start"), "Not watched", "What this chat sends can’t be shown: The chat's proxy could not start.", looks: true, "Why it is not")
        says(NetworkAnswer(NetSummary(), blocked: true, over: true), "Nothing leaves this Mac", "The chat is stopped, and starts blocked.", "Blocked, and its program was ended")
        func left(_ names: String..., unclear: Bool = false, counted: Bool = false) -> [NetStray] { names.map { NetStray(id: $0, name: $0, unclear: unclear, counted: counted) } }
        says(NetworkAnswer(NetSummary(blocked: 2), blocked: true, outside: left("python3 -m http.server")), "python3 -m http.server can still reach the internet", "It was started before Block Internet was switched on.",
             looks: true, "Blocked, with a program from before")
        says(NetworkAnswer(NetSummary(), blocked: true, outside: left("tmux", "curl") + left("omp", unclear: true), certain: false), "2 programs of this chat can still reach the internet",
             "They were started before Block Internet was switched on. 1 more may be this chat’s.", looks: true, "Blocked, with several")
        says(NetworkAnswer(NetSummary(), blocked: true, outside: left("omp", unclear: true)), "A program that may be this chat’s can reach the internet", "Nobody saw which chat started it.", looks: true, "Blocked, with one that may be another chat's")
        says(NetworkAnswer(NetSummary(hosts: 1), blocked: false, shut: 1, outside: left("tmux")), "tmux can still reach blocked sites", "It was started before the first site was blocked.", looks: true, "A site blocked, with a program from before")
        says(NetworkAnswer(NetSummary(), blocked: true, looked: false), "The internet is blocked", "Looking for programs that still run from before.", "Blocked a moment ago: nothing is promised before the first look")
        says(NetworkAnswer(NetSummary(blocked: 1), blocked: true, certain: false), "The internet is blocked", "macOS doesn’t say whether a program from before still runs without the block. 1 attempt was stopped.", "Blocked, and nobody can tell")
        says(NetworkAnswer(model, blocked: false, outside: left("npm run dev", counted: true)), "Nothing has left this Mac", "Only the model on it was reached.", "Open: the chat's own programs count wherever they run")
        says(NetworkAnswer(model, blocked: false, outside: left("tmux")), "Nothing is known to have left this Mac", "tmux was left running and isn’t counted.", "Open, with one that isn't counted")
        says(NetworkAnswer(NetSummary(hosts: 1, sent: 1_000), blocked: false, outside: left("tmux", "omp")), "1 site was reached", "↑ 1 KB ↓ 0 B. 2 programs were left running and aren’t counted. The model runs on this Mac.", "Online, with some")
        let unsure = NetworkAnswer(model, blocked: false, certain: false), many = NetworkAnswer(online, blocked: false, certain: false)
        says(unsure, "Nothing is known to have left this Mac", "Only the model on it was reached.", "Open, with none left that anybody saw: no line about programs, and no more promised than is known")
        says(many, "5 sites were reached", "↑ 332 KB ↓ 11.5 MB. The model runs on this Mac.", "and the same online")
        check([unsure, many].allSatisfy { $0.help == "A program that was left running may not be counted: macOS doesn’t say which ones are this chat’s." }, "The doubt is in the tooltip: \(unsure.help)")
        let lost = NetworkAnswer(model, blocked: false, untraced: true)
        says(lost, "Nothing is known to have left this Mac", "Only the model on it was reached.", "Open, and a connection was seen that could have been anybody's")
        check(lost.help.hasPrefix("A program that ran for only a moment reached another computer") && NetworkAnswer(model, blocked: true, untraced: true).title == "Nothing leaves this Mac", "The tooltip says why, and a blocked chat is not doubted for it")
        says(NetworkAnswer(model, blocked: false, outside: left("npm run dev", counted: true), certain: false), "Nothing is known to have left this Mac", "Other programs that were left running may not be counted.", "Open, where the chat did leave one running")
        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: .now)!
        let server = NetStray(id: "1", name: "python3 -m http.server", port: 8000, since: noon.addingTimeInterval(-600), reached: ["example.com:443", "1.1.1.1:22"])
        check(NetStrays.line(server, now: noon) == "Server on port 8000 · Since 11:50 · Reached example.com and 1 more" && NetStrays.line(server, .asked) == "Asked to end…" && NetStrays.line(server, .stayed).hasPrefix("It did not end when asked."),
              "Each program with what is known of it: \(NetStrays.line(server, now: noon))")
        let others = NetStray(id: "2", name: "omp", sharedBy: "Oh My Pi", unclear: true)
        check(NetStrays.line(others) == "Other Oh My Pi chats use it · May belong to another chat" && NetStrays.all([server, others, NetStray(id: "3", name: "curl"), NetStray(id: "4", name: "tmux", personal: true)], ["3": .asked]).map(\.id) == ["1"]
              && NetStrays.line(NetStray(id: "4", name: "tmux", personal: true)) == "May hold work of yours",
              "Stop All asks neither what other chats use, nor what may be another chat's or hold the person's work, nor one that was asked")
        check(NetworkAnswer(NetSummary(), blocked: true).help.hasPrefix("Not covered: a container") && NetworkAnswer(NetSummary(), blocked: false).help.isEmpty, "What the look can't find is said beside the promise")
        // Why a service is shut stands whole in a narrow column, and any other row keeps its one line.
        func height(_ service: LocalServices.Kind?) -> CGFloat {
            let why = LocalServices.Kind.docker.words(.folder)
            let flow = NetFlow(id: 1, chat: UUID(), started: .now, host: "Docker", address: "Docker", port: 0, seenBy: .proxy, chain: ["claude", "docker"], cause: .command(why), outcome: .blocked, detail: why, service: service)
            return NetPlace.list([flow], harness: "Claude Code").first.map { NSHostingView(rootView: NetPlaceRow(place: $0, open: false, rule: nil, offer: nil, toggle: {}, act: { _ in }).frame(width: 260)).fittingSize.height } ?? 0
        }
        check(height(.docker) > height(nil) + 12 && height(nil) > 20, "The reason for a shut service wraps: \(height(.docker)) against \(height(nil))")
        let two = [NetStray(id: "4312-17", name: "Python"), NetStray(id: "4400-18", name: "Python"), NetStray(id: "9-1", name: "node")]
        check(two.map { NetStrays.title($0, among: two) } == ["Python (4312)", "Python (4400)", "node"], "Two of one name are told apart by their numbers")
        let again = NetStray(id: "1", name: "x", reached: ["9.9.9.9:443", "1.1.1.1:22"]).after(server) { $0 == "9.9.9.9:443" ? "quad9.net" : nil }
        check(again.reached == ["quad9.net", "1.1.1.1:22", "example.com:443"], "Where one went stays known when the connection is over: \(again.reached)")
        check(NetworkWords.block("youtube.com", harness: "Claude Code", servers: [5173]).text.hasSuffix(" Its server on port 5173 ends too."), "The question names the servers that end")
        check(EndedServers.told("Go", [5173], for: "A block for single sites").contains("(I switched on a block for single sites, and your server on port 5173 ended with it."), "and the harness is told in a whole sentence")
        says(NetworkAnswer(NetSummary(), blocked: true, watched: false), "Nothing leaves this Mac", "What the chat tries is not listed, as it runs without a proxy of its own.", "Blocked and not watched")
        check(NetworkWords.block(on: true, wait: nil, place: nil, allowed: 0, harness: "codex").contains("also kept to its folder")
              && NetworkWords.block(on: false, wait: nil, place: "ollama.com", allowed: 0, harness: "claude") == "Can’t help here: the model isn’t on this Mac."
              && NetworkWords.block(on: false, wait: NetworkWait(switches: NetSwitches(blocked: true)), place: nil, allowed: 0, harness: "claude") == "Still open. Blocks when the reply ends."
              && NetworkWords.block(on: true, wait: NetworkWait(switches: NetSwitches()), place: nil, allowed: 0, harness: "claude") == "From the next message on."
              && NetworkWords.block(on: true, wait: nil, place: nil, allowed: 2, harness: "claude") == "Only this Mac, its model and the 2 sites you allowed.",
              "Under Block Internet stands what it means for the harness, or why it can't help")
        check(NetworkWords.skip(on: true, wait: nil, blocked: false, harness: "codex", name: "Codex") == "Codex is asked. Codex still checks GitHub."
              && NetworkWords.skip(on: false, wait: nil, blocked: false, harness: "pi", name: "Pi") == "Pi is asked. Commands still go out."
              && NetworkWords.skip(on: false, wait: nil, blocked: true, harness: "pi", name: "Pi") == "Not needed while the internet is blocked.",
              "Under Skip Statistics and Updates stands that it is asked for, and what stays")
    }

    /// All connections to one site for one reason are one row, under who made them.
    private static func networkViewPlaces() {
        let chat = UUID()
        func rows(_ flows: [NetFlow]) -> [NetPlace] { NetPlace.list(flows, harness: "Claude Code") }
        func flow(_ id: Int64, _ host: String?, _ cause: NetCause, port: Int = 443, address: String? = nil, sent: Int64 = 10, received: Int64 = 20, outcome: NetOutcome = .closed,
                  chain: [String] = ["claude"], detail: String? = nil) -> NetFlow {
            NetFlow(id: id, chat: chat, started: Date(timeIntervalSince1970: 1_800_000_000 + Double(id)), ended: Date(timeIntervalSince1970: 1_800_000_001 + Double(id)), host: host,
                    address: address ?? "93.184.215.14:\(port)", port: port, seenBy: .proxy, chain: chain, cause: cause, sent: sent, received: received, outcome: outcome, detail: detail)
        }
        let sample = rows(networkViewSample(chat))
        check(sample.map(\.name) == ["api.anthropic.com", "example.com", "registry.npmjs.org", "downloads.claude.ai", "20.250.119.72:443", "On this Mac"]
              && sample.map(\.why) == ["Usage statistics", "WebFetch read a page", "npm install", "Looks for updates", "Its program node, reason not known", "Your prompts and the replies stay here"]
              && sample.map(\.who) == [.harness, .tool, .command, .harness, .harness, .model],
              "Each row says who and why in words, a new site first: \(sample.map { "\($0.name): \($0.why)" })")
        let many = rows((0 ..< 159).map { flow($0, "registry.npmjs.org", .command("npm install")) } + [flow(200, "registry.npmjs.org", .harness("update"))])
        check(many.count == 2 && many[1].count == 159 && many[1].sent == 1_590 && many[1].line == "npm install · 159 times" && many[1].latest.map(\.id) == Array((151 ... 158).reversed())
              && many[0].who == .harness && many[0].line == "Looks for updates",
              "One row for a site and a reason, with how often, the sums and the newest ones; for another reason another row")
        let before = rows([flow(1, "a.example", .command("curl")), flow(2, "b.example", .command("curl"))]).map(\.name)
        let after = rows([flow(1, "a.example", .command("curl")), flow(2, "b.example", .command("curl")), flow(3, "a.example", .command("curl")), flow(4, "c.example", .command("curl"))]).map(\.name)
        check(before == ["b.example", "a.example"] && after == ["c.example", "b.example", "a.example"], "Rows keep their order when more comes, and only a new site moves them: \(after)")
        let ends = rows([flow(1, "a.example", .command("curl"), sent: 0, received: 0, outcome: .blocked), flow(2, "b.example", .command("curl"), sent: 0, received: 0, outcome: .refused),
                         flow(3, "c.example", .command("curl"), sent: 0, received: 0, outcome: .blocked), flow(4, "c.example", .command("curl"))])
        check(ends.map(\.amount) == ["↑ 10 B ↓ 20 B", "No answer", "Stopped"] && ends[0].line == "curl · 2 times · 1 stopped", "What was stopped or got no answer says so instead of two zeros: \(ends.map(\.amount))")
        let named = rows([flow(1, "mcp.figma.com", .mcp("figma"), detail: NetToolServer.person), flow(2, "mcp.linear.app", .mcp("linear"), detail: NetToolServer.project), flow(3, "x.example", .unknown),
                          flow(4, "github.com", .command("git clone"), port: 22)])
        check(named.map(\.why) == ["git clone", "Reason not known", "linear, from this project’s settings", "figma, added by you"] && named[0].name == "github.com:22", "An MCP server by its name and who set it, and nothing guessed: \(named.map(\.why))")
        let close = rows([flow(1, "localhost", .command("npm run dev"), port: 5173, address: "127.0.0.1:5173"), flow(2, nil, .command("psql"), port: 5432, address: "127.0.0.1:5432", chain: ["claude", "zsh", "psql"]),
                          flow(3, "192.168.1.50", .command("curl"), port: 8080), flow(4, "nas.local", .harness(nil), port: 443), flow(5, nil, .unknown, port: 22, address: "[fe80::9]:22", chain: ["claude", "ssh"])])
        check(close.map(\.who) == [.near, .near, .near, .here, .here] && close.map(\.name) == ["[fe80::9]:22", "nas.local", "192.168.1.50:8080", "127.0.0.1:5432", "localhost:5173"]
              && close[0].why == "ssh" && close[1].why == "Claude Code itself",
              "What is on this Mac and on its network has groups of its own: \(close.map { "\($0.who) \($0.name) \($0.why)" })")
        check(["10.0.0.1", "172.16.4.4", "192.168.0.9", "169.254.1.1", "fd00::1", "fe80::9", "[fe80::9]"].allSatisfy(NetFlow.near)
              && ["127.0.0.1", "172.32.0.1", "8.8.8.8", "2606:4700::1", "example.com", ""].allSatisfy { !NetFlow.near($0) }, "Which addresses are of the Mac's network")

        // What the person chose stands first in its group, also when nothing has asked for it.
        let npm = NetAllowance(host: "registry.npmjs.org", commands: true)!, figma = NetAllowance(host: "mcp.figma.com", commands: false)!
        var stopped = flow(5, "registry.npmjs.org", .command("npm install"), outcome: .blocked)
        stopped.allowance = npm
        let rules = NetChoices(passes: [npm, figma]), listed = rules.first(rows([stopped, flow(6, "z.example", .command("curl"))]))
        check(listed.map(\.name) == ["mcp.figma.com", "registry.npmjs.org", "z.example"] && listed[0].why == "Allowed by you" && listed[0].who == .tool && rules.of(listed[1]) == .allowed(npm) && rules.of(listed[2]) == nil,
              "Sites let through come first: \(listed.map(\.name))")
        let shut = NetChoices(shut: ["youtube.com", "never.example"]), held = shut.first(rows([flow(7, "www.youtube.com", .command("curl")), flow(8, "notyoutube.com", .command("curl"))]))
        check(held.map(\.name) == ["notyoutube.com", "www.youtube.com"] && shut.of(held[1]) == .blocked("youtube.com") && shut.of(held[0]) == nil, "Blocked ones stay where they are, with the names under them and no others: \(held.map(\.name))")

        // A chat at the limit of what the hub keeps: the page works its rows out at each change.
        var flows: [NetFlow] = []
        for n in 0 ..< NetworkHub.limit { flows.append(flow(Int64(n), "host-\(n % 500).example", .command("curl"))) }
        let clock = ContinuousClock(), took = clock.measure { for _ in 0 ..< 5 { _ = rows(flows) } } / 5
        check(rows(flows).count == 500 && took < .milliseconds(150), "2,000 connections to 500 sites are rows in \(took)")
    }

    // MARK: History

    /// A history in memory that answers as the one on disk does, and notes what it was asked.
    struct NetworkViewStandIn: NetworkHistoryReading {
        let lines: [NetworkHistoryEntry]
        let asked = Shared<[NetworkHistoryQuery]>([])
        func entries(_ query: NetworkHistoryQuery) async throws -> [NetworkHistoryEntry] {
            asked.update { $0.append(query) }
            return lines.filter { line in
                line.day >= query.since && (query.harness == nil || line.harness == query.harness)
                    && (query.project == nil || line.project == query.project) && (query.chat == nil || line.chat == query.chat)
            }
        }
        func choices() async throws -> NetworkHistoryChoices {
            NetworkHistoryChoices(harnesses: Array(Set(lines.map(\.harness))).sorted(), projects: Array(Set(lines.map(\.project))).sorted())
        }
    }

    /// A week of Codex and a day of Claude Code, in two projects. Fixed chats, so that the pictures say the same each time.
    static func networkViewHistorySample(now: Date = Date()) -> (lines: [NetworkHistoryEntry], first: UUID, second: UUID) {
        let today = Calendar.current.startOfDay(for: now)
        func day(_ back: Int) -> Date { Calendar.current.date(byAdding: .day, value: -back, to: today)! }
        let first = UUID(uuidString: "6F1C1E2A-0000-4000-8000-000000000001")!, second = UUID(uuidString: "6F1C1E2A-0000-4000-8000-000000000002")!
        let third = UUID(uuidString: "6F1C1E2A-0000-4000-8000-000000000003")!
        let shop = home + "/Sites/coffee-store", site = home + "/Sites/studio-site"
        func line(_ back: Int, _ chat: UUID?, _ project: String, _ host: String, _ cause: NetCause,
                  _ sent: Int64, _ received: Int64, flows: Int = 1, harness: String = "codex") -> NetworkHistoryEntry {
            NetworkHistoryEntry(day: day(back), chat: chat, harness: harness, project: project, host: host, cause: cause, flows: flows, sent: sent, received: received)
        }
        let lines = [
            line(0, first, shop, "github.com", .harness("plugin marketplace"), 12_000, 28_000_000, flows: 4),
            line(0, first, shop, "ab.chatgpt.com", .harness("telemetry"), 160_000, 4_000, flows: 9),
            line(0, first, shop, "registry.npmjs.org", .command("npm install"), 9_000, 21_000_000, flows: 3),
            line(0, first, shop, "api.openai.com", .tool("web_search"), 40_000, 360_000),
            line(0, first, shop, "127.0.0.1:8000", .model, 300_000_000, 310_000_000),
            line(0, first, shop, "localhost:5173", .command("npm run dev"), 2_000, 90_000),
            line(2, second, shop, "github.com", .harness("plugin marketplace"), 1_000, 2_000_000),
            line(2, second, shop, "ab.chatgpt.com", .harness("telemetry"), 20_000, 1_000),
            line(2, second, shop, "codeload.github.com", .command("git clone"), 2_000, 2_000_000),
            line(5, nil, site, "registry.npmjs.org", .command("curl -sL"), 1_000, 400_000),
            line(5, nil, site, "chatgpt.com", .harness("update"), 3_000, 800_000),
            line(1, third, shop, "api.anthropic.com", .harness("telemetry"), 316_000, 16_000, harness: "claude"),
            line(40, nil, site, "registry.npmjs.org", .command("npm install"), 1_000, 50_000_000),
        ]
        return (lines, first, second)
    }

    private static func networkViewHistorySums() async throws {
        let sample = networkViewHistorySample()
        let codex = sample.lines.filter { $0.harness == "codex" && $0.day >= NetworkPeriod.week.since(Date()) }
        let sums = NetworkHistorySums(codex)
        check(sums.chats == 3 && sums.hosts == 6 && sums.sent == 248_000 && sums.received == 54_565_000,
              "The line of totals: the chats, the hosts off the Mac and what went online each way; a dev server on this Mac is not online")
        check(sums.bars.map(\.kind) == [.harness, .tool, .command] && sums.bars.map(\.bytes) == [31_001_000, 400_000, 23_412_000]
              && sums.bars[0].words == ["its plugins", "looks for updates", "usage statistics"] && sums.bars[2].words == ["npm", "git", "curl"]
              && sums.bars[1].words == ["web_search"],
              "A bar for each cause, with its busiest words: the harness's errands, the tools and the commands' programs")
        check(sums.modelSent == 300_000_000 && sums.modelReceived == 310_000_000, "The local model apart: it never left the Mac")
        check(sums.top.map(\.name) == ["github.com", "registry.npmjs.org", "codeload.github.com", "chatgpt.com", "api.openai.com", "ab.chatgpt.com"],
              "The hosts off the Mac, the busiest first")
        check(sums.top.first.map { $0.runs == 2 && $0.cause == .harness("plugin marketplace") && $0.received == 30_000_000 } == true
              && sums.top.first { $0.name == "registry.npmjs.org" }?.runs == 2,
              "Each host with why, in how many chats, and how much each way; a day kept as sums counts as one run")
        let none = NetworkHistorySums([])
        check(none.chats == 0 && none.bars.map(\.kind) == [.harness, .tool, .command] && none.bars.allSatisfy { $0.bytes == 0 } && none.top.isEmpty,
              "Nothing found: the three bars are there, empty")
        let mcp = NetworkHistorySums([NetworkHistoryEntry(day: .now, chat: UUID(), harness: "claude", project: "/p", host: "api.github.com", cause: .mcp("github"))])
        check(mcp.bars.map(\.kind) == [.harness, .tool, .command, .mcp], "MCP gets a bar once it has anything")

        // The model asks the history for what the choices name, and sums what it answers.
        let store = NetworkViewStandIn(lines: sample.lines)
        let model = NetworkHistoryModel(store: store)
        let now = Date()
        model.now = { now }
        model.reload()
        await model.settled()
        check(store.asked.get().last == NetworkHistoryQuery(since: NetworkPeriod.week.since(now)) && model.choices.harnesses == ["claude", "codex"]
              && model.sums.chats == 4 && !model.empty,
              "At first the window asks for the last 7 days of every harness and project, and lists the harnesses for the picker")
        model.harness = "codex"
        await model.settled()
        check(store.asked.get().last?.harness == "codex" && model.sums == NetworkHistorySums(codex)
              && model.line == "Codex · last 7 days · 3 chats · 6 sites · ↑ 248 KB ↓ 54.6 MB online",
              "Choosing a harness asks for its lines alone, and the line of totals says what they come to")
        model.period = .today
        await model.settled()
        check(store.asked.get().last?.since == Calendar.current.startOfDay(for: now) && model.sums.chats == 1,
              "Today starts at midnight")
        model.period = .year
        await model.settled()
        check(model.sums.received > 100_000_000 && NetworkPeriod.year.since(now) < NetworkPeriod.month.since(now)
              && NetworkPeriod.month.since(now) < NetworkPeriod.week.since(now), "12 months reaches back further than 30 days, and 30 further than 7")
        model.project = home + "/Sites/studio-site"
        await model.settled()
        check(store.asked.get().last?.project == home + "/Sites/studio-site" && model.line.hasPrefix("Codex · studio-site · last 12 months · 2 chats"),
              "Choosing a project narrows it to that project's chats")
        model.period = .week
        let chat = NetworkHistoryChat(id: sample.second, name: "coffee-store", harness: "codex", folder: home + "/Sites/coffee-store")
        model.show(chat)
        await model.settled()
        check(model.chat == chat && model.harness == "codex" && model.project == chat.folder && store.asked.get().contains { $0.chat == chat.id }
              && model.sums.hosts == 3 && model.line == "coffee-store, Codex · last 7 days · 3 sites · ↑ 23 KB ↓ 4 MB online",
              "Opened for one chat, the window shows that chat alone, with its harness and project chosen")
        model.harness = "claude"
        await model.settled()
        check(model.chat == nil && store.asked.get().last?.chat == nil, "Another harness is no longer that chat")
        model.show(nil)
        await model.settled()
        check(model.chat == nil && model.harness == "claude", "From the Window menu, the window keeps the choices made before")
        check(NetworkHistoryView.listed(["a", "b"], "c") == ["a", "b", "c"] && NetworkHistoryView.listed(["a"], "a") == ["a"],
              "A choice the history no longer has stays in its picker")

        struct Broken: NetworkHistoryReading {
            struct Fault: LocalizedError { var errorDescription: String? { "The file is locked." } }
            func entries(_ query: NetworkHistoryQuery) async throws -> [NetworkHistoryEntry] { throw Fault() }
            func choices() async throws -> NetworkHistoryChoices { NetworkHistoryChoices() }
        }
        let broken = NetworkHistoryModel(store: Broken())
        broken.reload()
        await broken.settled()
        check(broken.problem == "The network history could not be read. The file is locked.", "A history that cannot be read says so")
    }

    // MARK: In the window

    private static func networkViewWindow(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("network-views")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let state = PickerState(store: Store(root.appendingPathComponent("settings")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .ready) }, services: inert)
        let folder = home + "/Sites/network-check-\(UUID().uuidString.prefix(8))"
        state.projects = [Project(path: folder, time: 1_700_000_000)]
        state.path = folder
        state.catalog = Catalog(state: .ready)
        let terminals = state.terminals
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: folder, model: large, tool: "claude", phase: .running)
        terminals.add(chat)
        state.show(chat)
        let hub = NetworkHub(), browsers = BrowserHub(persistent: false)
        for flow in networkViewSample(chat.id) { hub.record(flow) }
        var asked: [(Bool, Bool)] = []
        hub.restart = { asked.append(($1.blocked, $1.quiet)) }

        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let window = LauncherWindow.make(root: PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder()))
                                            .environment(\.networkHub, hub).environment(\.browserHub, browsers),
                                         size: LauncherLayout.chat)
        defer { window.contentViewController = nil; window.close() }
        func settled() async throws {
            for _ in 0 ..< 2 {
                try await settle(window)
                window.contentView?.superview?.layoutSubtreeIfNeeded()
            }
        }
        try await settled()
        var found = elements(window)
        /// The two signs for the pane beside the chat, and what each says of itself.
        func sign(_ page: SidePane.Page) -> Element? { paneSign(found, page) }
        func says(_ browser: String, _ connections: String) -> Bool { sign(.browser)?.value.hasPrefix(browser) == true && sign(.network)?.value.hasPrefix(connections) == true }
        check(says("Closed", "Closed") && sign(.browser)?.help == "Show the browser (⌥⌘B)." && sign(.network)?.help == "Show the chat’s connections. Online · 5 hosts. ↑ 332 KB ↓ 11.5 MB so far.",
              "While a chat is shown the bar has a sign for the browser and one for the network, both closed; the network's tooltip says how the chat is doing with it")
        /// Each sign's tooltip, from the left: a view of its own over the sign.
        func tips() -> [String] {
            let views = ToolbarMarker.item(window, .tools)?.view?.descendants.compactMap { $0 as? BarTip.Tip } ?? []
            return views.filter { $0.bounds.width > 20 && $0.bounds.height > 20 }.sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }.map { $0.toolTip ?? "" }
        }
        check(tips() == [sign(.browser)?.help, sign(.network)?.help], "Each sign has its own tooltip, over itself: \(tips())")
        check(found.filter { SidePane.Page.allCases.map(\.rawValue).contains($0.text) && ["AXButton", "AXCheckBox", "AXRadioButton"].contains($0.role) }.count == 2, "Each page has one sign, in the bar and nowhere else")
        func inView() -> Bool { barInView(window) && surfaceItem(window) != nil }
        check(inView(), "Chat | Terminal and the side pane's signs are in view")
        // At once, as a zoom or a tiled window does: an item can go into the toolbar's menu with the buttons, and comes back.
        window.setContentSize(LauncherLayout.minimum)
        try await settled()
        check(inView(), "In the narrowest window too")
        window.setContentSize(LauncherLayout.chat)
        hub.blocked.insert(chat.id)
        try await settled()
        found = elements(window)
        check(sign(.network)?.help.contains("Block Internet is on") == true && found.contains { $0.text == "Internet Blocked" }, "Blocked, the bar and the network's sign say so")
        hub.blocked.remove(chat.id)
        hub.unwatched.insert(chat.id)
        try await settled()
        found = elements(window)
        check(sign(.network)?.help.contains("Shellstar does not see this chat's connections") == true,
              "A chat that runs without a proxy of its own says it is not watched, whatever the setting")
        hub.unwatched.remove(chat.id)

        // The pane has no row for its two pages: what it shows begins at its top.
        check(sign(.browser)?.press() == true && hub.tabs.isEmpty && browsers.shown == [chat.id], "The globe opens the pane at the browser")
        try await settled()
        found = elements(window)
        check(says("Open", "Closed") && sign(.browser)?.help.hasPrefix("Hide the browser (⌥⌘B).") == true && inView(), "It says that the browser is open and that a press hides it, and every item stays in view")
        /// How far the middle of the pane's first line is under the bar.
        func under(_ element: Element?) -> CGFloat { element.map { window.convertToScreen(window.contentLayoutRect).maxY - $0.frame.midY } ?? -1 }
        let address = under(found.first { $0.role == "AXButton" && $0.text == "Back" })
        check(abs(address - (8 + BrowserToolbar.button.height / 2)) < 1.5, "The browser's own row is the pane's first, right under the bar: its middle is \(address) points under it")
        check(sign(.network)?.press() == true && hub.tabs == [chat.id] && browsers.shown == [chat.id],
              "The network's sign turns to the chat's connections beside the terminal, the browser behind them")
        try await settled()
        found = elements(window)
        check(says("Closed", "Open") && sign(.network)?.help.hasPrefix("Hide the chat’s connections. ") == true && inView() && tips() == [sign(.browser)?.help, sign(.network)?.help],
              "The signs say so then, and so do their tooltips: \(tips())")
        let headline = under(found.first { $0.text == "5 sites were reached" })
        check(abs(headline - address) < 2, "The Network page begins there too, its headline on the line where the address was, so that nothing jumps: \(headline) and \(address) points")
        check(found.contains { $0.text == "5 sites were reached" } && found.contains { $0.text.hasPrefix("↑ 332 KB ↓ 11.5 MB. The model runs on this Mac.") }, "The page answers first: how many sites were reached, and how much went")
        check(found.contains { $0.text.hasPrefix("api.anthropic.com, Usage statistics, sent 316 KB, received 16 KB") } && found.contains { $0.text.hasPrefix("registry.npmjs.org, npm install, ") }
              && ["Commands the agent ran", "Tools", "Claude Code itself", "The model"].allSatisfy { name in found.contains { $0.text == name } },
              "Under it who went where, each row read as a sentence")

        // Its switches ask the window to start the chat again.
        func control(_ name: String) -> Element? { found.first { $0.text == name && $0.role == "AXCheckBox" } }
        check(control("Block Internet")?.value == "0" && control(NetworkWords.skip)?.value == "0" && control("Block Internet")?.help == NetworkWords.blockHelp
              && !found.contains { $0.text == "Quiet" },
              "Block Internet and Skip Statistics and Updates are switches, off at first, each with a tooltip that says what switching costs")
        check(control("Block Internet")?.press() == true, "Block Internet can be switched")
        try await settled()
        check(asked.count == 1 && asked.last.map { $0 == (true, false) } == true, "Switching Block Internet asks for the chat with it on")
        check(control(NetworkWords.skip)?.press() == true, "Skip Statistics and Updates can be switched")
        try await settled()
        check(asked.count == 2 && asked.last.map { $0 == (false, true) } == true, "Switching the other asks for the chat with it on, and Block Internet as it is")
        hub.wait(chat.id, NetSwitches(blocked: true), ends: true)
        try await settled()
        found = elements(window)
        check(control("Block Internet")?.value == "1" && found.contains { $0.text == "Block Now" && $0.role == "AXButton" } && found.contains { $0.text == "5 sites were reached" },
              "One that waits for the reply's end shows as asked for, with the way to do it now, and the headline says what is so")
        hub.unwait(chat.id)
        hub.own[chat.id] = nil
        hub.restart = nil
        hub.change(chat.id, blocked: true, quiet: false)
        try await settled()
        found = elements(window)
        check(control("Block Internet")?.value == "1" && found.contains { $0.text == "Nothing leaves this Mac" } && found.contains { $0.text == "5 sites were reached before." },
              "Once the chat runs with it, the headline says so, and that sites were reached before")
        hub.change(chat.id, blocked: false, quiet: false)
        // The person's sites: a switch each, and the row of a site says what can be done about it.
        hub.enclosed.insert(chat.id)
        hub.arrange(chat.id) { $0.set("youtube.com", on: false, given: true) }
        try await settled()
        found = elements(window)
        check(control("youtube.com")?.value == "0" && control("youtube.com")?.help == "Let youtube.com be reached" && found.contains { $0.text == "Add Site…" && $0.role == "AXButton" }
              && found.contains { $0.text == "Your Sites" } && !found.contains { $0.text.contains("proxy") }, "Your Sites is a list with a switch for each")
        check(control("youtube.com")?.press() == true && hub.list(chat.id) == ChatSites(on: ["youtube.com"]), "Switched on, the site may be reached, and stays in the list as this chat's own: \(hub.list(chat.id))")
        try await settled()
        found = elements(window)
        check(control("youtube.com")?.value == "1" && control("youtube.com")?.press() == true && hub.list(chat.id) == ChatSites(off: ["youtube.com"]), "and off again, in the same place")
        let npm = found.first { $0.text.hasPrefix("registry.npmjs.org, npm install, ") }
        check(npm?.press() == true, "A row opens")
        try await settled()
        found = elements(window)
        check(found.first { $0.text == "Block" && $0.role == "AXButton" }?.press() == true && hub.list(chat.id).off == ["youtube.com", "registry.npmjs.org"], "The open row of a site blocks it: \(hub.list(chat.id))")
        try await settled()
        found = elements(window)
        check(found.contains { $0.text == "Always in \(URL(fileURLWithPath: folder).lastPathComponent)" && $0.role == "AXButton" } && found.first { $0.text == "Unblock registry.npmjs.org" }?.press() == true
              && hub.list(chat.id) == ChatSites(off: ["youtube.com"], on: ["registry.npmjs.org"]), "and undoes it there, or makes it the project's: \(hub.list(chat.id))")
        hub.arrange(chat.id) { $0 = ChatSites() }
        hub.enclosed.remove(chat.id)
        try await settled()
        found = elements(window)
        check(found.contains { $0.text == NetworkWords.noSites(blocked: false) } && found.contains { $0.text == "Block…" }, "With none of them one quiet line stands there, and the first is asked about")
        // "While the rest stays open" is not said where nothing is.
        let shut = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 90), styleMask: .borderless, backing: .buffered, defer: false)
        shut.isReleasedWhenClosed = false
        shut.contentView = NSHostingView(rootView: YourSites(rows: [], rest: true, blocked: true) { _, _ in } choices: { _ in [] } sheet: { AddSite(project: nil, costs: nil, blocked: []) { _, _ in } })
        try await settle(shut)
        let quiet = elements(shut).map(\.text)
        check(quiet.contains("A site you block here stays blocked when Block Internet is off.") && !quiet.contains { $0.contains("stays open") }, "With the internet blocked it says what holds then: \(quiet)")
        shut.contentView = nil
        shut.close()
        check(found.first { $0.text.hasPrefix("registry.npmjs.org, npm install, ") }?.press() == true, "The row closes")
        try await settled()
        found = elements(window)
        check(sign(.network)?.press() == true && hub.tabs.isEmpty && browsers.shown.isEmpty, "Pressed again, the network's sign hides the pane")
        try await settled()
        found = elements(window)
        check(says("Closed", "Closed") && sign(.network)?.press() == true && hub.tabs == [chat.id] && SidePane(chat: chat.id, network: hub, browsers: browsers).page == .network,
              "And once more it opens at the connections at once, the browser not before them")
        // Each chat has its own pane, as it was left.
        let beside = OpenChat.still(folder: folder, model: large, tool: "pi", phase: .running)
        terminals.add(beside)
        state.show(beside)
        try await settled()
        found = elements(window)
        check(says("Closed", "Closed"), "Another chat's pane is closed")
        state.show(chat)
        terminals.close(beside)
        try await settled()
        found = elements(window)
        check(says("Closed", "Open"), "And this one's is at the connections, where it was")
        // The browser off in Settings: its sign can't be pressed and says why.
        browsers.policy.enabled = false
        try await settled()
        found = elements(window)
        check(says("Off", "Open") && sign(.browser)?.enabled == false && sign(.browser)?.help == SidePane.off && sign(.network)?.enabled == true && inView(),
              "With the browser off in Settings its sign is off and its tooltip says where it is switched on: \(sign(.browser)?.value ?? "none")")
        browsers.policy.enabled = true
        try await settled()
        NetworkTab.show(chat.id, false, network: hub, browsers: browsers)

        // View › Show Browser and Show Network share the pane: each brings its own to the front, and hides the pane when its own shows.
        state.browsers.shown.insert(chat.id)
        state.network.tabs.insert(chat.id)
        check(!state.browserShown && state.networkShown && state.browserTitle == "Show Browser" && state.networkTitle == "Hide Network",
              "Behind the connections, the browser is not shown: the menu says Show Browser and Hide Network")
        state.toggleBrowser()
        check(state.network.tabs.isEmpty && state.browsers.shown == [chat.id] && state.browserShown, "Show Browser brings the browser to the front, in the connections' place")
        state.toggleNetwork()
        check(state.network.tabs == [chat.id] && state.browsers.shown == [chat.id] && !state.browserShown, "Show Network brings the connections back, the browser behind them")
        state.toggleNetwork()
        check(state.network.tabs.isEmpty && state.browsers.shown.isEmpty, "Hide Network hides the pane")
        state.toggleBrowser()
        check(state.browserShown && !state.networkShown, "Show Browser shows the browser")
        state.toggleBrowser()
        check(state.browsers.shown.isEmpty && state.networkEnabled, "And Hide Browser hides it")

        // With the browser off in Settings, the pane holds the Network tab alone, also at the narrowest.
        browsers.policy.enabled = false
        NetworkTab.show(chat.id, true, network: hub, browsers: browsers)
        try await settled()
        found = elements(window)
        check(NetworkTab.open(chat.id, network: hub, browsers: browsers) && browsers.shown.isEmpty && found.contains { $0.text == "5 sites were reached" }
              && !found.contains { $0.text == "Browser" && !["AXButton", "AXRadioButton", "AXCheckBox"].contains($0.role) },
              "With the browser off, the pane shows the Network tab alone")
        window.setContentSize(LauncherLayout.minimum)
        try await settled()
        found = elements(window)
        let rows = found.filter { $0.text.hasPrefix("api.anthropic.com, ") || $0.text.hasPrefix("registry.npmjs.org, ") }
        check(rows.count >= 1 && rows.allSatisfy { $0.frame.width > 200 }, "In the narrowest window the rows are there")
        let pane = found.first { $0.role == "AXScrollArea" && $0.frame.minX > 300 }?.frame ?? .zero
        check(["Block Internet", NetworkWords.skip].allSatisfy { name in found.contains { $0.text == name && $0.role == "AXCheckBox" && pane.minX <= $0.frame.minX && $0.frame.maxX <= pane.maxX + 1 } },
              "And both switches fit the pane")
        let row = found.first { $0.text.hasPrefix("registry.npmjs.org, ") }
        check(row?.press() == true, "A row opens")
        try await settled()
        found = elements(window)
        check(found.contains { $0.text == "npm install zod" } && found.contains { $0.text == "Programs: claude, then zsh, then npm, then node" },
              "An open row shows the command and the programs that led to it")
        check(sign(.network)?.press() == true, "The network's sign can be pressed")
        try await settled()
        check(hub.tabs.isEmpty && !NetworkTab.open(chat.id, network: hub, browsers: browsers), "And it closes the pane")
        browsers.policy.enabled = true
        window.setContentSize(LauncherLayout.chat)

        // A browser's question about a site brings the browser to the front: only it can show the question.
        NetworkTab.show(chat.id, true, network: hub, browsers: browsers)
        try await settled()
        let tab = browsers.tab(for: chat)
        let asking = Task { _ = await tab.admit?(URL(string: "https://beans.example/")!) }
        for _ in 0 ..< 100 where browsers.approvals[chat.id] == nil { try await Task.sleep(for: .milliseconds(10)) }
        try await settled()
        check(browsers.approvals[chat.id] != nil && hub.tabs.isEmpty && browsers.shown.contains(chat.id),
              "A question about a site brings the browser to the front")
        browsers.decide(chat.id, .deny)
        _ = await asking.value
        browsers.close(chat.id)

        // Beside an open pane the chat keeps the room it needs: the sidebar cannot be dragged into it, gives way in a window too
        // narrow for the three, and comes back. Before, the composer and the status bar slid under the sidebar.
        func split(_ view: NSView? = nil) -> NSSplitView? {
            guard let view = view ?? window.contentView?.superview else { return nil }
            if let split = view as? NSSplitView { return split }
            for child in view.subviews { if let split = split(child) { return split } }
            return nil
        }
        func sidebar() -> CGFloat { state.columns == .detailOnly ? 0 : split()?.arrangedSubviews.first?.frame.width ?? 0 }
        /// The chat's status bar wholly right of the sidebar and as wide as the chat's side gets, and the pane, from `edge`,
        /// beside it and in the window.
        func roomy(_ edge: String? = nil) -> Bool {
            found = elements(window)
            let width = window.contentRect(forFrameRect: window.frame).width
            guard let bar = found.first(where: { $0.text == "Chat status" })?.frame else { return false }
            // The pane, by one of its controls, or else by the room after the bar.
            let pane = edge.map { edge in found.first { $0.text == edge }?.frame } ?? CGRect(x: bar.maxX + 1, y: 0, width: BrowserSplit.pane, height: 1)
            guard let pane else { return false }
            return bar.minX >= sidebar() - 0.5 && bar.width >= BrowserSplit.terminal - 1 && pane.minX >= bar.maxX && pane.maxX <= width + 0.5
        }
        NetworkTab.show(chat.id, true, network: hub, browsers: browsers)
        hub.tabs.insert(chat.id)
        // The time a window has to grow for a pane just opened, before the sidebar gives way.
        try await Task.sleep(for: SidebarRoom.Probe.grace + .milliseconds(200))
        window.setContentSize(CGSize(width: 900, height: LauncherLayout.chat.height))
        try await settled()
        split()?.setPosition(SidebarRoom.sidebar.most, ofDividerAt: 0)
        try await settled()
        check(state.columns != .detailOnly && sidebar() > 0 && sidebar() <= 900 - BrowserSplit.least + 0.5 && roomy("Block Internet"),
              "With the Network tab open, the sidebar stops where the chat and the pane would get less than they need: \(sidebar()) points")
        window.setContentSize(LauncherLayout.minimum)
        try await settled()
        check(state.columns == .detailOnly && roomy("Block Internet"),
              "In a window too narrow for the sidebar beside them, the sidebar gives way, and the chat and the pane keep their room")
        // Shown by the person, the sidebar has the window grow for it, as AppKit grows a window for its sidebar; a window that
        // cannot grow has it give way again, after a moment.
        state.columns = .all
        try await settled()
        try await Task.sleep(for: SidebarRoom.Probe.grace + .milliseconds(200))
        try await settled()
        let grown = window.contentRect(forFrameRect: window.frame).width
        check(roomy("Block Internet") && (state.columns == .detailOnly || grown >= sidebar() + BrowserSplit.least - 0.5),
              "Shown again, the sidebar has the window grow for it, to \(grown) points, or gives way again")
        window.setContentSize(LauncherLayout.chat)
        try await settled()
        check(state.columns == .all && roomy("Block Internet"), "Wide enough again, the sidebar comes back by itself")
        window.setContentSize(LauncherLayout.minimum)
        try await settled()
        check(state.columns == .detailOnly, "Narrow again, it gives way")
        NetworkTab.show(chat.id, false, network: hub, browsers: browsers)
        try await settled()
        let closed = window.contentRect(forFrameRect: window.frame).width
        check(state.columns == .detailOnly && closed == LauncherLayout.minimum.width,
              "Closing the pane leaves the window as it is, \(closed) points, and the sidebar hidden until the window is wide enough for it")
        // The browser's pane, opened beside the sidebar and then made narrowest: the sidebar gives way for it too.
        state.columns = .all
        try await settled()
        browsers.shown.insert(chat.id)
        try await settled()
        try await Task.sleep(for: SidebarRoom.Probe.grace + .milliseconds(200))
        try await settled()
        let opened = window.contentRect(forFrameRect: window.frame).width
        check(browsers.shown.contains(chat.id) && roomy() && (state.columns == .detailOnly || opened >= sidebar() + BrowserSplit.least - 0.5),
              "The browser opened beside the chat and the sidebar has its room, in a window of \(opened) points")
        window.setContentSize(LauncherLayout.minimum)
        try await settled()
        check(state.columns == .detailOnly && roomy(), "Made narrowest with the browser open, the sidebar gives way for it too")
        browsers.shown.remove(chat.id)
        window.setContentSize(LauncherLayout.chat)
        try await settled()
        check(state.columns == .all, "The sidebar is back for what comes next")

        // No chat shown: no Network in the toolbar.
        terminals.close(chat)
        state.select(state.projects[0])
        try await settled()
        check(ToolbarMarker.item(window, .tools) == nil, "With no chat shown the toolbar has no signs for the pane")
        check(terminals.chats.isEmpty, "The network checks leave no chat behind")
    }

    private static func networkViewHistoryWindow(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("network-history")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let state = PickerState(store: Store(root.appendingPathComponent("settings")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .offline) }, services: inert)
        final class Target: NSObject { @objc func run(_ sender: NSMenuItem) {} }
        let menus = MainMenu.make(target: Target(), action: #selector(Target.run(_:)), browser: { nil })
        let item = menus.bar.items.first { $0.title == "Window" }?.submenu?.items.first { $0.title == "Network History…" }
        check(item?.action == #selector(AppDelegate.showNetworkHistory(_:)) && item?.keyEquivalent == "",
              "The Window menu has Network History…")
        let view = menus.bar.items.first { $0.title == "View" }?.submenu
        let show = view?.items.first { $0.action == #selector(NetworkMenu.toggleNetwork(_:)) }
        check(show?.title == "Show Network" && show?.target is NetworkMenu && (show?.target as? NSMenuItemValidation)?.validateMenuItem(show!) == false,
              "The View menu has Show Network, off while no chat is shown")
        let delegate = AppDelegate(forceWindow: true, state: state)
        var fronted: [NSWindow] = []
        delegate.front = { window, _ in fronted.append(window) }
        let sample = networkViewHistorySample()
        delegate.networkHistory = NetworkViewStandIn(lines: sample.lines)
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let chat = OpenChat.still(folder: home + "/Sites/coffee-store", model: large, tool: "codex", phase: .running)
        state.openNetworkHistory(NetworkHistoryChat(chat))
        guard let window = delegate.networkHistoryWindow else { fatalError("FAILED: Network… opens the Network History window") }
        defer { window.contentViewController = nil; window.close() }
        delegate.showNetworkHistory(nil)
        check(fronted.count == 2 && fronted.allSatisfy { $0 === window } && window.title == NetworkHistoryWindow.title && !window.isVisible
              && window.frameAutosaveName == NetworkHistoryWindow.autosave,
              "A chat's Network… and Window › Network History… open one window, and asked again bring the same one forward")
        try await settle(window)
        try await Task.sleep(for: .milliseconds(200))
        try await settle(window)
        let found = elements(window)
        check(found.contains { $0.text == "Network History" } && found.contains { $0.text == "Harness" && $0.value == "Codex" }
              && found.contains { $0.text == "Period" } && found.contains { $0.text == "Project" },
              "The window has its heading and the pickers for the harness, the period and the project")
        check(found.contains { $0.text == "github.com" && $0.value.hasPrefix("Harness · its plugins, 2 runs") }
              && found.contains { $0.text == "The harness itself" && $0.value.hasPrefix("30.2 MB · its plugins, usage statistics") },
              "It shows the bars by cause and the busiest hosts")
    }

    // MARK: Pictures

    /// A state of the Network page for the pictures: its connections and what the person chose.
    @MainActor struct NetworkPagePicture {
        var name: String, hub: NetworkHub, chat: OpenChat, opened: Set<String> = [], shapes = false
    }
    private static func networkViewPages(_ chat: OpenChat, _ codex: OpenChat, _ hermes: OpenChat) -> [NetworkPagePicture] {
        let start = Calendar.current.date(bySettingHour: 14, minute: 24, second: 4, of: .now)!
        func hub(_ chat: OpenChat, _ switches: NetSwitches = NetSwitches(), _ flows: [NetFlow] = []) -> NetworkHub {
            let hub = NetworkHub()
            hub.set(chat.id, switches)
            for flow in flows { hub.record(flow) }
            return hub
        }
        func flow(_ id: Int64, _ chat: OpenChat, _ host: String?, _ cause: NetCause, port: Int = 443, address: String? = nil, sent: Int64 = 0, received: Int64 = 0, outcome: NetOutcome = .closed,
                  chain: [String]? = nil, detail: String? = nil, pass: NetAllowance? = nil) -> NetFlow {
            let began = start.addingTimeInterval(Double(id) * 3)
            return NetFlow(id: id, chat: chat.id, started: began, ended: outcome == .open ? nil : began.addingTimeInterval(1.4), host: host, address: address ?? "104.16.24.34:\(port)", port: port,
                           seenBy: .proxy, chain: chain ?? [chat.tool], cause: cause, sent: sent, received: received, outcome: outcome, detail: detail, allowance: pass)
        }
        func model(_ chat: OpenChat, _ sent: Int64, _ received: Int64) -> NetFlow {
            flow(1, chat, "127.0.0.1", .model, port: 8000, address: "127.0.0.1:8000", sent: sent, received: received, outcome: .open)
        }
        let npm = NetAllowance(host: "registry.npmjs.org", commands: true)!, blocked = NetSwitches(blocked: true)
        let tried = [model(chat, 862_000, 17_000), flow(2, chat, "platform.claude.com", .unknown, address: "platform.claude.com:443", outcome: .blocked),
                     flow(3, chat, "mcp.figma.com", .mcp("figma"), address: "mcp.figma.com:443", outcome: .blocked, detail: NetToolServer.person, pass: NetAllowance(host: "mcp.figma.com", commands: false)),
                     flow(4, chat, "registry.npmjs.org", .command("npm install"), address: "registry.npmjs.org:443", outcome: .blocked, chain: ["claude", "zsh", "npm", "node"], detail: "npm install zod", pass: npm)]
        let online = networkViewSample(chat.id, start: start)
        let near = online + [flow(20, chat, "localhost", .command("npm run dev"), port: 5173, address: "127.0.0.1:5173", sent: 2_000, received: 48_000, chain: ["claude", "zsh", "node"]),
                             flow(21, chat, nil, .command("psql"), port: 5432, address: "127.0.0.1:5432", sent: 900, received: 4_100, chain: ["claude", "zsh", "psql"]),
                             flow(22, chat, "192.168.1.50", .command("curl"), port: 8080, address: "192.168.1.50:8080", sent: 400, received: 12_000, chain: ["claude", "zsh", "curl"])]
        let sites = ["registry.npmjs.org", "github.com", "codeload.github.com", "nodejs.org", "esm.sh", "cdn.jsdelivr.net", "deno.land"]
        let busy = online + (0 ..< 212).map { n in
            flow(Int64(30 + n), chat, sites[n < 150 ? 0 : n % sites.count], .command(n < 150 || n % sites.count == 0 ? "npm install" : n % sites.count < 3 ? "git clone" : "curl"), sent: 1_100, received: 84_000, chain: ["claude", "zsh", "npm", "node"])
        }
        let allowed = hub(chat, blocked, tried + [flow(9, chat, "registry.npmjs.org", .command("npm install"), sent: 9_000, received: 1_200_000, chain: ["claude", "zsh", "npm", "node"], detail: "npm install zod", pass: npm)])
        allowed.allow(chat.id, npm)
        let waits = hub(chat, NetSwitches(), online)
        waits.wait(chat.id, blocked, ends: true)
        // A cloud model of Ollama's: the harness talks to this Mac alone, and its prompts go on from there.
        let cloud = hub(chat, NetSwitches(), [flow(2, chat, "ollama.com", .model, address: "127.0.0.1:11434", sent: 212_000, received: 18_300, outcome: .open)])
        let cloudBlocked = hub(chat, blocked, [flow(2, chat, "ollama.com", .model, address: "127.0.0.1:11434", sent: 212_000, received: 18_300, outcome: .open)])
        let unwatched = hub(chat)
        unwatched.unwatched = [chat.id]
        let quiet = hub(codex, NetSwitches(quiet: true), [model(codex, 910_000, 402_000), flow(2, codex, "github.com", .harness("plugins"), sent: 21_000, received: 180_000, chain: ["codex", "git"]),
                                                          flow(3, codex, "api.github.com", .harness("update"), sent: 1_900, received: 74_000)])
        // Sites of the person's own: with the rest open, with the internet blocked, and while a reply is under way.
        let own = [flow(2, chat, "registry.npmjs.org", .command("npm install"), sent: 9_000, received: 1_200_000, chain: ["claude", "zsh", "npm", "node"]),
                   flow(3, chat, "www.youtube.com", .command("curl"), address: "www.youtube.com:443", outcome: .blocked, chain: ["claude", "zsh", "curl"])]
        let list = [OwnSite(name: "youtube.com"), OwnSite(name: "github.com", on: true)], ruled = NetRules(sites: ["youtube.com", "api.anthropic.com"])
        let sited = hub(chat, NetSwitches(rules: ruled), own), rested = hub(chat, NetSwitches(blocked: true, rules: ruled), [model(chat, 31_000, 4_200), tried[3]]), pends = hub(chat, NetSwitches(), own)
        for each in [sited, rested] { each.give(chat.id, list) }
        pends.wait(chat.id, NetSwitches(rules: NetRules(sites: ["youtube.com"])), ends: true)
        pends.rules[chat.id] = NetRules(sites: ["youtube.com"])
        let strays = hub(chat, NetSwitches(blocked: true), tried)
        let ago = start.addingTimeInterval(-1_900)
        strays.outside[chat.id] = [NetStray(id: "1", name: "python3 -m http.server", port: 8000, since: ago), NetStray(id: "2", name: "curl", since: ago, reached: ["example.com:443"]),
                                   NetStray(id: "3", name: "omp daemon", port: 4096, sharedBy: "Oh My Pi", since: ago), NetStray(id: "4", name: "node", unclear: true, since: ago)]
        strays.strayStops = ["2": .stayed]
        let several = hub(chat, NetSwitches(blocked: true), [model(chat, 31_000, 4_200)])
        several.outside[chat.id] = [NetStray(id: "1", name: "python3 -m http.server", port: 8000, since: ago), NetStray(id: "2", name: "curl", since: ago, reached: ["example.com:443"]), NetStray(id: "3", name: "tmux new", personal: true, since: ago), NetStray(id: "4", name: "node", unclear: true, since: ago)]
        return [NetworkPagePicture(name: "Strays", hub: strays, chat: chat, shapes: true), NetworkPagePicture(name: "Strays-All", hub: several, chat: chat), NetworkPagePicture(name: "Sites", hub: sited, chat: chat, opened: ["0 www.youtube.com curl"], shapes: true), NetworkPagePicture(name: "Sites-Blocked", hub: rested, chat: chat),
                NetworkPagePicture(name: "Sites-Waits", hub: pends, chat: chat), NetworkPagePicture(name: "Codex", hub: hub(codex, NetSwitches(), [model(codex, 910_000, 402_000)]), chat: codex),
                NetworkPagePicture(name: "Nothing", hub: hub(chat, NetSwitches(), [model(chat, 31_000, 4_200)]), chat: chat), NetworkPagePicture(name: "Online", hub: hub(chat, NetSwitches(), online), chat: chat, shapes: true),
                NetworkPagePicture(name: "Near", hub: hub(chat, NetSwitches(), near), chat: chat), NetworkPagePicture(name: "Busy", hub: hub(chat, NetSwitches(), busy), chat: chat),
                NetworkPagePicture(name: "Blocked", hub: hub(chat, blocked, tried), chat: chat, shapes: true),
                NetworkPagePicture(name: "Opened", hub: hub(chat, blocked, tried), chat: chat, opened: ["0 registry.npmjs.org npm install"], shapes: true),
                NetworkPagePicture(name: "Allowed", hub: allowed, chat: chat, opened: ["0 registry.npmjs.org npm install"]), NetworkPagePicture(name: "Waits", hub: waits, chat: chat, shapes: true),
                NetworkPagePicture(name: "Cloud", hub: cloud, chat: chat, shapes: true), NetworkPagePicture(name: "Cloud-Blocked", hub: cloudBlocked, chat: chat),
                NetworkPagePicture(name: "Unwatched", hub: unwatched, chat: chat), NetworkPagePicture(name: "Quiet", hub: quiet, chat: codex),
                NetworkPagePicture(name: "Gateway", hub: hub(hermes, blocked, [model(hermes, 410_000, 96_000), flow(2, hermes, "api.github.com", .harness("update"), address: "api.github.com:443", outcome: .blocked)]), chat: hermes)]
    }

    /// The toolbar's signs, the page in a window, at the narrowest, wide and blocked, and the history.
    static func renderNetwork(_ store: Store) throws {
        _ = NSApplication.shared
        func turn(_ seconds: Double) { RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds)) }
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        // One project's list is only in the file, as another program would leave it.
        try store.keep(networkSites: JSONEncoder().encode([home + "/Sites/design-system": ProjectNetwork(sites: [OwnSite(name: "files.example.net", on: true), OwnSite(name: "youtube.com")])]))
        let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected launch during render") },
                                chats: { _ in sample }, fetch: { _, _ in fatalError("Unexpected request during render") }, services: inert)
        state.catalog = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        let stamp = Int(Date().timeIntervalSince1970)
        state.projects = ["shellstar", "design-system", "coffee-store", "studio-site"].enumerated().map {
            Project(path: home + "/Sites/" + $0.element, time: stamp - [120, 2040, 7200, 172800][$0.offset], pinned: $0.offset < 1)
        }
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let chat = OpenChat.still(folder: state.projects[2].path, model: large, tool: "claude", phase: .running, title: "Add input validation")
        let other = OpenChat.still(folder: state.projects[0].path, model: medium, tool: "codex", phase: .running, title: "Add a login form")
        for each in [chat, other] { state.terminals.add(each) }
        let hub = NetworkHub(), browsers = BrowserHub(persistent: false)
        for flow in networkViewSample(chat.id) { hub.record(flow) }
        let hermes = OpenChat.still(folder: state.projects[1].path, model: large, tool: "hermes", phase: .running, title: "Sort the order list")
        let pages = networkViewPages(chat, other, hermes)
        state.networks.save(chat.folder) { $0.sites = [OwnSite(name: "youtube.com"), OwnSite(name: "github.com", on: true)] }
        state.networks.save(other.folder) { $0.blocked = true; $0.sites = [OwnSite(name: "youtube.com")] }
        ChatHeader.drawnActive = true
        defer { ChatHeader.drawnActive = false }

        /// The window, its sidebar's rows drawn by themselves as the other pictures do. `height`: only its top.
        func window(_ name: String, _ size: CGSize, _ appearance: NSAppearance?, network: NetworkHub, height: CGFloat? = nil) throws {
            state.show(chat)
            let root = PickerView(state: state)
                .environment(\.terminalStandIn, AnyView(TerminalPlaceholder()))
                .environment(\.browserHub, browsers).environment(\.networkHub, network)
                .environment(\.browserPaintsGlass, true)
            let window = LauncherWindow.make(root: root, size: size, appearance: appearance)
            defer { window.contentViewController = nil; window.close() }
            let view = window.contentView!
            view.layoutSubtreeIfNeeded()
            turn(0.25)
            window.displayIfNeeded()
            turn(0.25)
            window.displayIfNeeded()
            view.layoutSubtreeIfNeeded()
            let output = view.superview ?? view, bounds = output.bounds
            guard let rep = output.bitmapImageRepForCachingDisplay(in: bounds), let graphics = NSGraphicsContext(bitmapImageRep: rep)
            else { fatalError("FAILED: No picture of the window") }
            appearance?.performAsCurrentDrawingAppearance { output.cacheDisplay(in: bounds, to: rep) }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            appearance?.performAsCurrentDrawingAppearance {
                // A sidebar that gave way keeps its list, hidden: not drawn.
                if state.columns != .detailOnly, let list = all(output).compactMap({ $0 as? NSOutlineView }).first,
                   let rows = list.bitmapImageRepForCachingDisplay(in: list.bounds) {
                    let selected = list.selectedRow >= 0 ? list.rowView(atRow: list.selectedRow, makeIfNecessary: false) : nil
                    selected?.isSelected = false
                    list.cacheDisplay(in: list.bounds, to: rows)
                    if let selected, let under = NSGraphicsContext(bitmapImageRep: rows) {
                        if appearance?.name == .darkAqua { relighted(rows) }
                        var row = selected.convert(selected.bounds, to: list).insetBy(dx: 10, dy: 0)
                        if list.isFlipped { row.origin.y = list.bounds.height - row.maxY }
                        NSGraphicsContext.current = under
                        under.compositingOperation = .destinationOver
                        NSColor.unemphasizedSelectedContentBackgroundColor.setFill()
                        NSBezierPath(roundedRect: row, xRadius: 8, yRadius: 8).fill()
                        NSGraphicsContext.current = graphics
                    }
                    var place = list.convert(list.bounds, to: output)
                    if output.isFlipped { place.origin.y = bounds.height - place.maxY }
                    rows.draw(in: place)
                    selected?.isSelected = true
                }
                NSColor.windowBackgroundColor.setFill()
                bounds.fill(using: .destinationOver)
            }
            NSGraphicsContext.restoreGraphicsState()
            var picture = rep
            if let height, let image = rep.cgImage,
               let part = image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: Int(height * CGFloat(image.width) / size.width))) {
                picture = NSBitmapImageRep(cgImage: part)
            }
            let data = picture.representation(using: .png, properties: [:])!
            if data.count <= 9000 { check(false, "The picture " + name + " is not blank: \(data.count) bytes") }
            try data.write(to: URL(fileURLWithPath: "build/Preview-" + name + ".png"))
        }

        /// A view by itself, at a width, on the window's background.
        func part<Content: View>(_ root: Content, _ name: String, _ appearance: NSAppearance?, width: CGFloat, height: CGFloat? = nil) throws {
            let view = NSHostingView(rootView: root.frame(width: width, height: height)
                .environment(\.browserHub, browsers).environment(\.browserPaintsGlass, true))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: view.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = appearance
            window.contentView = view
            defer { window.contentView = nil; window.close() }
            view.layoutSubtreeIfNeeded()
            turn(0.2)
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds), let graphics = NSGraphicsContext(bitmapImageRep: rep)
            else { fatalError("FAILED: No picture of " + name) }
            appearance?.performAsCurrentDrawingAppearance { view.cacheDisplay(in: view.bounds, to: rep) }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            appearance?.performAsCurrentDrawingAppearance {
                NSColor.windowBackgroundColor.setFill()
                view.bounds.fill(using: .destinationOver)
            }
            NSGraphicsContext.restoreGraphicsState()
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/Preview-" + name + ".png"))
        }

        let history = NetworkHistoryModel(store: NetworkViewStandIn(lines: networkViewHistorySample().lines))
        history.harness = "codex"
        history.engine = state.engine.name
        let deadline = Date(timeIntervalSinceNow: 3)
        while history.empty && Date() < deadline { turn(0.05) }

        for dark in [false, true] {
            let suffix = dark ? "Dark" : "Light", appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            NSApp.appearance = appearance
            hub.tabs = []
            browsers.shown = []
            try window("Network-Toolbar-" + suffix, LauncherLayout.chat, appearance, network: hub, height: 64)
            NetworkTab.show(chat.id, true, network: hub, browsers: browsers)
            try window("Network-Tab-" + suffix, LauncherLayout.browsing, appearance, network: hub)
            // The narrowest window: the sidebar gives way, and the chat and the pane keep the room they need.
            try window("Network-Tab-Narrowest-" + suffix, LauncherLayout.minimum, appearance, network: hub)
            check(state.columns == .detailOnly, "In the narrowest window with the Network tab open the sidebar gave way · " + suffix)
            state.columns = .all
            // The page in each of its states, at the width of a pane beside a chat; the busiest and the opened ones also narrow and wide.
            for each in pages {
                each.hub.tabs = [each.chat.id]
                try part(NetworkPage(state: state, chat: each.chat, opened: each.opened).environment(\.networkHub, each.hub).background(BrowserSurface.colour),
                         "Network-Page-" + each.name + "-" + suffix, appearance, width: 400, height: 640)
                guard each.shapes else { continue }
                try part(NetworkPage(state: state, chat: each.chat, opened: each.opened).environment(\.networkHub, each.hub).background(BrowserSurface.colour),
                         "Network-Page-" + each.name + "-Narrow-" + suffix, appearance, width: BrowserSplit.pane, height: 640)
                try part(NetworkPage(state: state, chat: each.chat, opened: each.opened).environment(\.networkHub, each.hub).background(BrowserSurface.colour),
                         "Network-Page-" + each.name + "-Wide-" + suffix, appearance, width: 700, height: 640)
            }
            try part(AddSite(project: "coffee-store", costs: NetworkWords.costs("Claude Code"), text: "youtube.com") { _, _ in }, "Network-Add-Site-" + suffix, appearance, width: 332)
            try part(AddSite(project: "coffee-store", text: "github.io") { _, _ in }, "Network-Add-Site-Refused-" + suffix, appearance, width: 332)
            try part(NetworkSheet(state: state, path: chat.folder), "Network-Sheet-" + suffix, appearance, width: 432)
            try part(NetworkSheet(state: state, path: other.folder), "Network-Sheet-Blocked-" + suffix, appearance, width: 432)
            try part(NetworkSheet(state: state, path: hermes.folder), "Network-Sheet-Doubted-" + suffix, appearance, width: 432)
            try part(NetworkHistoryView(model: history), "Network-History-" + suffix, appearance,
                     width: NetworkHistoryWindow.size.width, height: NetworkHistoryWindow.size.height)
        }
        browsers.close(chat.id)
        for each in state.terminals.chats { state.terminals.close(each) }
    }
}
