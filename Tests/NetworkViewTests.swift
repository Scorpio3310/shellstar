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
        try await networkViewStill()
        try await networkViewQuestion()
        try await networkViewNames()
        try await networkViewMany(temp)
        try await networkViewLocked(temp)
        try await networkViewHistorySums()
        try await networkViewCodex(temp)
        try await networkViewAlways(temp)
        try await networkViewTakenBack(temp)
        try await networkViewBrowser(temp)
        try await networkViewSearch(temp)
        networkViewFreed()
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
              && local.help == "Nothing in this chat has gone online since it was opened: only the local model was reached.",
              "Nothing off the Mac: Local only, plain and without a number")
        check(NetworkStatus(summary: NetSummary(), blocked: false, watched: true).help == "Nothing in this chat has gone online since it was opened.",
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
        // A conversation that is older than its row, as after a quit: what it reached before nobody here knows.
        says(NetworkAnswer(NetSummary(), blocked: false, earlier: true), "Nothing has left this Mac since this chat was opened", "What it reached earlier isn’t shown here.", "Opened again")
        says(NetworkAnswer(model, blocked: false, earlier: true), "Nothing has left this Mac since this chat was opened", "Only the model on it was reached.", "Opened again, with a reply")
        says(NetworkAnswer(NetSummary(unanswered: 1), blocked: false, earlier: true), "Nothing was reached since this chat was opened", "1 address didn’t answer.", "Opened again, and nobody there")
        let row = OpenChat.kept(KeptChat(folder: home + "/Sites/coffee-store", harness: "claude", model: large, session: "a"), font: TerminalFont.font(TerminalFont.standard), theme: .light)
        check(row.goesOn && !OpenChat.still(folder: home + "/Sites/coffee-store", model: large, tool: "claude", phase: .running).goesOn, "A chat from before a quit is one of those, a new one isn't")
        check(NetworkAnswer(online, blocked: false, earlier: true).help == "Counted since this chat was opened.", "and its figures say since when they count")
        says(NetworkAnswer(online, blocked: false), "5 sites were reached", "↑ 332 KB ↓ 11.5 MB. The model runs on this Mac.", "Online")
        says(NetworkAnswer(NetSummary(hosts: 1, sent: 1_000, modelLeft: true), blocked: false), "1 site was reached", "↑ 1 KB ↓ 0 B. Earlier prompts went to a model elsewhere.", "The model came back to this Mac")
        says(NetworkAnswer(NetSummary(hosts: 3, near: 1), blocked: false, shut: 2), "2 sites were reached", "↑ 0 B ↓ 0 B. 1 device on your network too. 2 sites are blocked.", "With a device on the network and blocked sites")
        says(NetworkAnswer(NetSummary(hosts: 2, near: 2, sent: 4_000), blocked: false), "Only your network was reached", "2 devices, ↑ 4 KB ↓ 0 B.", "Only the network")
        // The browser beside the chat goes around its proxy: what it reached counts, and nobody says that nothing left this Mac.
        says(NetworkAnswer(NetSummary(pane: 1, browsed: true), blocked: false), "1 site was reached", "By the browser beside the chat. The model runs on this Mac.", "Only the browser was online")
        says(NetworkAnswer(NetSummary(hosts: 1, near: 1, sent: 4_000, pane: 3, browsed: true), blocked: false, shut: 1), "3 sites were reached", "↑ 4 KB ↓ 0 B, without its browser. 1 device on your network too. 1 site is blocked.", "The browser, and a device by a command")
        says(NetworkAnswer(NetSummary(hosts: 5, sent: 332_000, received: 11_500_000, pane: 2, browsed: true), blocked: false), "7 sites were reached", "↑ 332 KB ↓ 11.5 MB, without its browser. The model runs on this Mac.", "Both")
        says(NetworkAnswer(NetSummary(hosts: 5, sent: 332_000, received: 11_500_000, browsed: true), blocked: false), "5 sites were reached", "↑ 332 KB ↓ 11.5 MB, without its browser. The model runs on this Mac.", "Both, to the same sites")
        says(NetworkAnswer(NetSummary(paneNear: 1, browsed: true), blocked: false), "Only your network was reached", "1 device, by the browser beside the chat.", "The browser on the local network")
        says(NetworkAnswer(NetSummary(pane: 2, browsed: true, blocked: 1), blocked: true), "Nothing leaves this Mac", "1 attempt was stopped. 2 sites were reached before.", "Blocked after the browser was online")
        says(NetworkAnswer(NetSummary(pane: 1, browsed: true), blocked: false, watched: false), "Not watched", "What this chat sends can’t be shown. Watch Network Traffic in Settings › Chats counts for new chats. Where its browser went is below.", looks: true, "Not watched, with the browser")
        let states = [NetworkAnswer(NetSummary(pane: 1, browsed: true), blocked: false), NetworkAnswer(NetSummary(paneNear: 1, browsed: true), blocked: false), NetworkAnswer(NetSummary(pane: 1, browsed: true), blocked: false, certain: false), NetworkAnswer(NetSummary(pane: 1, browsed: true), blocked: false, untraced: true)]
        check(states.allSatisfy { !$0.title.hasPrefix("Nothing") } && NetworkStatus(summary: NetSummary(pane: 1, browsed: true), blocked: false, watched: true).help == "The browser beside this chat reached 1 other computer. The chat's programs reached none.",
              "However sure the app is of the rest, and in the bar's tooltip: \(states.map(\.title))")
        says(NetworkAnswer(model, blocked: true), "Nothing leaves this Mac", "The chat reaches only this Mac and the model on it.", "Blocked, and nothing tried")
        says(NetworkAnswer(NetSummary(blocked: 1), blocked: true), "Nothing leaves this Mac", "1 attempt was stopped.", "Blocked, one attempt")
        says(NetworkAnswer(NetSummary(hosts: 5, blocked: 2), blocked: true), "Nothing leaves this Mac", "2 attempts were stopped. 5 sites were reached before.", "Blocked after it was online")
        says(NetworkAnswer(model, blocked: true, lan: true), "Nothing goes to the internet", "The chat reaches only this Mac, the model on it and your network.", "Blocked, with the local network")
        says(NetworkAnswer(NetSummary(blocked: 2), blocked: true, allowed: ["mcp.example.com"], whose: "for this chat"), "Only mcp.example.com can be reached", "You allowed it for this chat, until you take it back. 2 attempts were stopped.", "One site let through")
        says(NetworkAnswer(NetSummary(), blocked: true, allowed: ["a.example"], whose: "for this chat", keeps: false), "Only a.example can be reached", "You allowed it for this chat, only until Shellstar quits.", "One that the Keychain did not take")
        says(NetworkAnswer(NetSummary(), blocked: true, allowed: ["a.example", "b.example"]), "Only 2 sites can be reached", "You allowed them, until you take them back.", "Two sites let through, one of them for the project")
        says(NetworkAnswer(NetSummary(), blocked: true, allowed: ["a.example"], whose: "in coffee-store", lan: true), "Only a.example and your network can be reached", "You allowed it in coffee-store, until you take it back.", "With the local network it isn't the site alone")
        says(NetworkAnswer(NetSummary(), blocked: true, allowed: ["a.example"], whose: "for this chat", shares: ["a.example"]), "a.example can be reached", "Other sites at its provider may be, too. You allowed it for this chat, until you take it back.", "Nor with a provider that answers for its other sites")
        says(NetworkAnswer(NetSummary(), blocked: true, allowed: ["a.example", "b.example"], shares: ["b.example"]), "2 sites can be reached", "Other sites at the provider of b.example may be, too. You allowed them, until you take them back.", "of which it says whose, among several")
        says(NetworkAnswer(NetSummary(), blocked: true, allowed: ["a.example"], looked: false), "The internet is blocked, except for a.example", "Looking for programs that still run from before.", "Nor is all of it called blocked before the first look")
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
        // Why something was stopped stands whole in a narrow column: one decides by it.
        func height(_ service: LocalServices.Kind?) -> CGFloat {
            let why = LocalServices.Kind.docker.words(.folder)
            let flow = NetFlow(id: 1, chat: UUID(), started: .now, host: "Docker", address: "Docker", port: 0, seenBy: .proxy, chain: ["claude", "docker"], cause: .command(why), outcome: .blocked, detail: why, service: service)
            return NetPlace.list([flow], harness: "Claude Code").first.map { NSHostingView(rootView: NetPlaceRow(place: $0, open: false, toggle: {}, act: { _ in }).frame(width: 260)).fittingSize.height } ?? 0
        }
        check(height(.docker) > 60 && height(nil) == height(.docker), "The reason for what was stopped stands whole, however narrow the pane: \(height(.docker)) and \(height(nil))")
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
              && NetworkWords.block(on: true, wait: nil, place: nil, allowed: 2, harness: "claude") == "Only this Mac, its model and the 2 sites you allowed."
              && NetworkWords.block(on: true, wait: nil, place: nil, allowed: 1, lan: true, harness: "claude") == "Only this Mac, its model, your network and the site you allowed."
              && NetworkWords.block(on: true, wait: nil, place: nil, allowed: 1, shares: true, harness: "claude") == "This Mac, its model and the site you allowed.",
              "Under Block Internet stands what it means for the harness, or why it can't help")
        check(NetworkWords.skip(on: true, wait: nil, blocked: false, harness: "codex", name: "Codex") == "Codex is asked. Codex still checks GitHub."
              && NetworkWords.skip(on: false, wait: nil, blocked: false, harness: "pi", name: "Pi") == "Asks Pi to leave them out. Commands still go out." && NetworkWords.skip(on: true, wait: nil, blocked: false, harness: "a harness without a gap", name: "Pi") == "Pi is asked. Commands still go out."
              && NetworkWords.skip(on: false, wait: nil, blocked: true, harness: "pi", name: "Pi") == "Not needed while the internet is blocked.",
              "Under Skip Statistics and Updates stands that it is asked for, and what stays")
        let shut = NetSwitches(blocked: true, quiet: true), open = NetSwitches(quiet: true)
        check(NetworkWords.idle(runs: shut, wanted: shut, place: nil) && !NetworkWords.idle(runs: open, wanted: open, place: nil) && !NetworkWords.idle(runs: shut, wanted: open, place: nil) && !NetworkWords.idle(runs: open, wanted: shut, place: nil)
              && !NetworkWords.idle(runs: shut, wanted: shut, place: "ollama.com"), "It isn't shown while the internet is blocked and stays so, and is there again before the internet is")
        check(NetworkWords.project(blocked: true, lan: false, allowed: 1) == "New chats reach only this Mac, its model and the site you allowed." && NetworkWords.project(blocked: true, lan: false, allowed: 0) == "New chats reach only this Mac and the model on it.",
              "The project's sheet says no less")
    }

    /// A connection as the rows' checks need them.
    private static func networkViewFlow(_ id: Int64, _ host: String?, _ cause: NetCause, port: Int = 443, address: String? = nil, sent: Int64 = 10, received: Int64 = 20, outcome: NetOutcome = .closed,
                                        chain: [String] = ["claude"], detail: String? = nil, chat: UUID = UUID(), pass: Bool? = nil) -> NetFlow {
        let none = outcome == .blocked || outcome == .refused
        return NetFlow(id: id, chat: chat, started: Date(timeIntervalSince1970: 1_800_000_000 + Double(id)), ended: Date(timeIntervalSince1970: 1_800_000_001 + Double(id)), host: host,
                       address: address ?? "93.184.215.14:\(port)", port: port, seenBy: .proxy, chain: chain, cause: cause, sent: none ? 0 : sent, received: none ? 0 : received, outcome: outcome, detail: detail,
                       allowance: pass.flatMap { commands in host.flatMap { NetAllowance(host: $0, commands: commands) } })
    }

    /// All connections to one site for one reason are one row, in the part that says what became of them.
    private static func networkViewPlaces() {
        let chat = UUID(), flow = networkViewFlow
        func rows(_ flows: [NetFlow]) -> [NetPlace] { NetPlace.list(flows, harness: "Claude Code") }
        func made(_ id: Int64, _ host: String?, _ cause: NetCause, port: Int = 443, address: String? = nil, outcome: NetOutcome = .closed, chain: [String] = ["claude"], detail: String? = nil, pass: Bool? = nil) -> NetFlow {
            flow(id, host, cause, port, address, 10, 20, outcome, chain, detail, chat, pass)
        }
        let sample = rows(networkViewSample(chat))
        check(sample.map(\.name) == ["The model", "api.anthropic.com", "example.com", "registry.npmjs.org", "downloads.claude.ai", "20.250.119.72:443"]
              && sample.map(\.why) == ["Your prompts and the replies", "Claude Code’s usage statistics", "WebFetch read a page", "npm install", "Claude Code looks for updates", "Claude Code’s program node"]
              && sample.map(\.part) == [.here, .out, .out, .out, .out, .out],
              "Each row says who and why in words that stand alone, a new site first: \(sample.map { "\($0.name): \($0.why)" })")
        let many = rows((0 ..< 159).map { made($0, "registry.npmjs.org", .command("npm install")) } + [made(200, "registry.npmjs.org", .harness("update"))])
        check(many.count == 2 && many[1].count == 159 && many[1].sent == 1_590 && many[1].line == "npm install · 159 times · ↑ 1.6 KB ↓ 3.2 KB" && many[1].latest.map(\.id) == Array((151 ... 158).reversed())
              && many[0].line == "Claude Code looks for updates · ↑ 10 B ↓ 20 B",
              "One row for a site and a reason, with how often, the sums and the newest ones; for another reason another row: \(many.map(\.line))")
        let before = rows([made(1, "a.example", .command("curl")), made(2, "b.example", .command("curl"))]).map(\.name)
        let after = rows([made(1, "a.example", .command("curl")), made(2, "b.example", .command("curl")), made(3, "a.example", .command("curl")), made(4, "c.example", .command("curl"))]).map(\.name)
        check(before == ["b.example", "a.example"] && after == ["c.example", "b.example", "a.example"], "Rows keep their order when more comes, and only a new site moves them: \(after)")
        let ends = rows([made(1, "a.example", .command("curl"), outcome: .blocked), made(2, "b.example", .command("curl"), outcome: .refused),
                         made(3, "c.example", .command("curl"), outcome: .blocked), made(4, "c.example", .command("curl")), made(5, "c.example", .command("curl"), outcome: .blocked)])
        check(ends.map { "\($0.part) \($0.name) \($0.line)" } == ["out c.example curl · ↑ 10 B ↓ 20 B", "stopped c.example curl · 2 times", "out b.example curl · No answer", "stopped a.example curl"],
              "What was stopped is a row of its own beside what went out to the same site, and nobody's answer is said: \(ends.map { "\($0.part) \($0.name) \($0.line)" })")
        let tried = rows([made(1, "stats.example.com", .unknown, outcome: .blocked), made(2, "docs.example.org", .tool("WebFetch"), outcome: .blocked), made(3, "stats.example.com", .harness(nil), outcome: .blocked), made(4, "stats.example.com", .unknown, outcome: .blocked)])
        check(tried.map(\.name) == ["docs.example.org", "stats.example.com"] && tried[0].why == "WebFetch wanted to read a page" && tried[1].plain && tried[1].times == "3 times" && !tried[0].plain && tried[1].why == "Claude Code itself",
              "What nobody knows the reason of is one row after the others, and what was stopped didn't read anything: \(tried.map(\.line))")
        let named = rows([made(1, "mcp.example.com", .mcp("figma"), detail: NetToolServer.person), made(2, "mcp.example.org", .mcp("linear"), detail: NetToolServer.project), made(5, "mcp.example.net", .mcp("docs"), detail: NetToolServer(name: "docs", host: "mcp.example.net", plugin: "docs-kit").place), made(3, "github.com", .command("git clone"), port: 22), made(4, "s.example", .tool("web_search"))])
        check(named.map(\.why) == ["The tool web_search", "git clone", "docs, from your plugin docs-kit", "linear, a tool from this project’s settings", "figma, a tool you added"] && named[1].name == "github.com:22", "A tool server by its name and who set it: \(named.map(\.why))")
        let close = rows([made(1, "localhost", .command("npm run dev"), port: 5173, address: "127.0.0.1:5173"), made(2, nil, .command("psql"), port: 5432, address: "127.0.0.1:5432", chain: ["claude", "zsh", "psql"]),
                          made(3, "192.168.1.50", .command("curl"), port: 8080), made(4, "nas.local", .harness(nil), port: 443), made(5, nil, .unknown, port: 22, address: "[fe80::9]:22", chain: ["claude", "ssh"])])
        let here = close.filter { $0.part == .here }, near = close.filter { $0.part == .out }
        check(here.map(\.name) == ["127.0.0.1:5432", "localhost:5173"] && near.map(\.name) == ["[fe80::9]:22", "nas.local", "192.168.1.50:8080"] && near[0].why == "Claude Code’s program ssh" && near[1].why == "Claude Code itself" && !near[1].plain,
              "What is on this Mac is apart, and its network is not: \(close.map { "\($0.part) \($0.name) \($0.why)" })")
        check(here.stayed == "2 addresses on this Mac" && rows([made(1, "127.0.0.1", .model, port: 8000, address: "127.0.0.1:8000")]).stayed == "The model on this Mac"
              && rows(networkViewSample(chat) + [made(9, nil, .command("psql"), port: 5432, address: "127.0.0.1:5432")]).filter { $0.part == .here }.stayed == "The model and 1 address on this Mac", "One line says how much stayed: \(here.stayed)")
        check(near.ends == "3 devices" && (near + rows([made(1, "a.example", .command("curl")), made(2, "a.example", .command("wget"))])).ends == "1 site, 3 devices", "A site that two commands reached is one: \(near.ends ?? "none")")
        check(["10.0.0.1", "172.16.4.4", "192.168.0.9", "169.254.1.1", "fd00::1", "fe80::9", "[fe80::9]"].allSatisfy(NetFlow.near)
              && ["127.0.0.1", "172.32.0.1", "8.8.8.8", "2606:4700::1", "example.com", ""].allSatisfy { !NetFlow.near($0) }, "Which addresses are of the Mac's network")

        // What the person chose counts for whoever they chose it for, and a blocked site takes the names under it with it.
        let npm = NetAllowance(host: "registry.npmjs.org", commands: true)!
        let asked = rows([made(5, "registry.npmjs.org", .command("npm install"), outcome: .blocked, pass: true), made(6, "registry.npmjs.org", .harness(nil), outcome: .blocked, pass: false), made(7, "z.example", .command("curl"), outcome: .blocked, pass: true)])
        let rules = NetChoices(passes: [npm])
        check(asked.map(\.name) == ["z.example", "registry.npmjs.org", "registry.npmjs.org"] && rules.of(asked[1]) == .allowed(npm) && rules.other(asked[1]) == nil && rules.of(asked[2]) == nil && rules.other(asked[2]) == npm && rules.of(asked[0]) == nil && rules.other(asked[0]) == nil,
              "A site let through for commands isn't for the harness, and stays where it was: \(asked.map(\.line))")
        let shut = NetChoices(shut: ["youtube.com", "m.youtube.com", "never.example"]), held = rows([made(7, "www.youtube.com", .command("curl")), made(8, "notyoutube.com", .command("curl")), made(9, "m.youtube.com", .command("curl"))])
        check(held.map(shut.of) == [.blocked("m.youtube.com"), nil, .blocked("youtube.com")], "Blocked ones with the names under them and no others, by the nearest name: \(held.map(shut.of))")
func wide(_ count: Int64) -> String { NetPlaceRow.steady("curl · \(count) times", rows((0 ..< count).map { made($0, "a.example", .command("curl"), outcome: .blocked) })[0]) }
        check(wide(9).count == wide(999).count && wide(9).hasPrefix("curl · 9\u{A0}times"), "A line keeps room for four figures, so that it doesn't break anew as attempts are counted")

        // A chat at the limit of what the hub keeps: the page works its rows out at each change.
        var flows: [NetFlow] = []
        for n in 0 ..< NetworkHub.limit { flows.append(made(Int64(n), "host-\(n % 500).example", .command("curl"))) }
        let clock = ContinuousClock(), took = clock.measure { for _ in 0 ..< 5 { _ = rows(flows) } } / 5
        check(rows(flows).count == 500 && took < .milliseconds(150), "2,000 connections to 500 sites are rows in \(took)")
    }

    /// While the pointer is among the rows none comes between them, and what is there goes on counting.
    private static func networkViewStill() async throws {
        func rows(_ hosts: [(String, NetOutcome)]) -> [NetPlace] {
            NetPlace.list(hosts.enumerated().map { networkViewFlow(Int64($0.offset), $0.element.0, .command("curl"), outcome: $0.element.1) }, harness: "Claude Code")
        }
        let still = NetStill(), first = rows([("a.example", .blocked), ("b.example", .blocked), ("c.example", .closed)])
        let more = rows([("a.example", .blocked), ("b.example", .blocked), ("c.example", .closed), ("new.example", .blocked), ("a.example", .blocked), ("d.example", .closed)])
        let stands = [stand("a.example", .blocked), stand("z.example", .unsaid)]
        check(still.rows(more, of: .stopped).rows.map(\.name) == ["new.example", "b.example", "a.example"] && still.rows(more, of: .stopped).new == 0, "With the pointer elsewhere a new row comes in at the top")
        still.hold(.init(places: first, sites: [stands[0]]))
        still.hold(.init(places: more, sites: stands))
        let held = still.rows(more, of: .stopped)
        check(held.rows.map(\.name) == ["b.example", "a.example"] && held.new == 1 && held.rows[1].times == "2 times" && held.rows[1].latest.count == 1 && still.rows(more, of: .out).rows.map(\.name) == ["c.example"],
              "With it among them the rows stay, count on, and say how many wait: \(held.rows.map(\.line)), \(held.new) new")
        check(still.rows(Array(more.dropLast(2)), of: .stopped).rows.map(\.name) == ["b.example", "a.example"] && still.sites(stands).map(\.name) == ["a.example"], "One that goes leaves no gap, and a site just allowed doesn't push them down")
        let gone = still.sites([])
        check(gone.map(\.name) == ["a.example"] && gone.first?.word == .unsaid && gone.first?.reached(blocked: true, above: nil) == false, "nor does one taken back at its row pull them up: it stays, as blocked as the rest")
        still.drop("a.example")
        check(still.sites([]).isEmpty, "Taken off the list itself it goes at once")
        still.renew(.init(places: more, sites: []))
        check(still.rows(more, of: .stopped).rows.count == 3 && still.rows(more, of: .stopped).new == 0, "Asked for, the new ones are shown at once")
        // What the headline counts at once has a row, or is said to wait.
        func cards(_ stood: [NetPlace], _ now: [NetPlace]) -> [String] {
            let page = NetStill()
            page.hold(.init(places: stood, sites: [stands[0]]))
            return page.cards(now, [.stopped, .out]).map { "\($0.part): \($0.rows.map(\.name).joined(separator: ", ")), \($0.new) new" }
        }
        let out = rows([("c.example", .closed)]), both = rows([("c.example", .closed), ("a.example", .blocked)])
        check(cards([], out) == ["out: c.example, 0 new"] && cards([], both) == ["stopped: a.example, 0 new", "out: c.example, 0 new"], "Where no row stood the first one comes at once, also with the pointer on the page: \(cards([], out)), \(cards([], both))")
        check(cards(out, both) == ["out: c.example, 1 new"] && cards(rows([("a.example", .blocked)]), both.reversed()) == ["stopped: a.example, 0 new", "out: c.example, 0 new"],
              "and where a card would push another under the pointer that one says that it waits: \(cards(out, both))")
        still.release(after: .zero)
        let end = Date(timeIntervalSinceNow: 3)
        while still.kept != nil, Date() < end { try await Task.sleep(for: .milliseconds(10)) }
        check(still.kept == nil && still.sites(stands).count == 2, "and without the pointer all of it is there again")
    }

    /// The question before a site is let through, in each of its moments, and the row it stands at.
    private static func networkViewQuestion() async throws {
        let npm = NetAllowance(host: "registry.npmjs.org", commands: true)!, own = NetAllowance(host: "registry.npmjs.org", commands: false)!
        func says(_ moment: NetQuestion.Moment, _ whom: Set<NetAllowance>) -> String { NetworkWords.question(moment, site: npm.host, whom: whom, harness: "Claude Code") }
        check(says(.asks, [npm]) == "For commands the agent runs. Anything the chat can read could be sent there. It counts until you take it back, also after a quit."
              && NetworkWords.question(.asks, site: npm.host, whom: [npm], keeps: false, harness: "Claude Code").hasSuffix("It counts only until Shellstar quits, as the Keychain can’t be used.") && says(.asks, [own]).hasPrefix("For Claude Code itself and its tools.") && says(.asks, [npm, own]).hasPrefix("For Claude Code and the commands it runs.")
              && says(.shares(.chat), [npm]) == "The provider of registry.npmjs.org answers for its other sites too, so those can be reached through it as well."
              && says(.fails(.chat, "It didn’t answer"), [npm]) == "It didn’t answer. So it isn’t known what else could be reached through registry.npmjs.org."
              && says(.fails(.chat, "It could not be found. Is this Mac online?"), [npm]).hasPrefix("It could not be found. Is this Mac online? So it"), "The question says for whom and what it costs, and what a try found: \(says(.asks, [npm]))")

        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 320), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        /// Asks, presses the buttons one after the other, and says what was allowed, and whether the question went.
        func ask(_ found: [NetTry], _ presses: [String], project: String? = "coffee-store", projectOnly: Bool = false) async throws -> (allowed: [String], closed: Int, tried: Int, seen: [[String]]) {
            var allowed: [String] = [], closed = 0, tried = 0, seen: [[String]] = []
            window.contentView = NSHostingView(rootView: NetQuestion(site: npm.host, whom: [npm], harness: "Claude Code", project: project, projectOnly: projectOnly, tryOut: { _ in tried += 1; return found[min(tried, found.count) - 1] },
                                                                     allow: { allowed.append("\($0) \($1)") }, close: { closed += 1 }))
            for title in presses {
                try await settle(window)
                let now = elements(window)
                seen.append(now.filter { $0.role == "AXButton" }.map(\.text))
                check(now.first { $0.text == title && $0.role == "AXButton" }?.press() == true, "The question has “\(title)”: \(seen.last ?? [])")
            }
            try await settle(window)
            seen.append(elements(window).filter { $0.role == "AXButton" }.map(\.text))
            return (allowed, closed, tried, seen)
        }
        let fine = try await ask([.fine], ["Allow for This Chat"])
        check(fine.allowed == ["chat false"] && fine.closed == 1 && fine.tried == 1 && fine.seen[0] == ["Allow for This Chat", "Always in coffee-store"], "One press for this chat or the project; the site is tried, and only then let through: \(fine)")
        let always = try await ask([.fine], ["Always in coffee-store"], projectOnly: true)
        check(always.allowed == ["always false"] && always.seen[0] == ["Always in coffee-store"], "In the project's sheet there is the project alone")
        let shares = try await ask([.shares], ["Allow for This Chat"])
        check(shares.allowed.isEmpty && shares.closed == 0 && shares.seen.last == ["Cancel", "Allow Anyway"], "Where the provider answers for its other sites nothing is let through before the person has said so: \(shares)")
        let anyway = try await ask([.shares], ["Always in coffee-store", "Allow Anyway"])
        check(anyway.allowed == ["always true"] && anyway.closed == 1, "and what they say is for what they had chosen")
        let off = try await ask([.unreachable("It didn’t answer."), .fine], ["Allow for This Chat", "Try Again"])
        check(off.seen[1] == ["Try Again", "Cancel", "Allow Anyway"] && off.tried == 2 && off.allowed == ["chat false"], "One that can't be tried can be tried again: \(off)")
        let left = try await ask([.unreachable("It didn’t answer.")], ["Allow for This Chat", "Cancel"], project: nil)
        check(left.allowed.isEmpty && left.closed == 1 && left.seen[0] == ["Allow for This Chat"], "and Cancel lets nothing through: \(left)")
        // Where nothing answers, not even the search for the name: one can leave, and what comes after that lets nothing through.
        var waiting: CheckedContinuation<NetTry, Never>?, allowed = [String](), closed = 0
        window.contentView = NSHostingView(rootView: NetQuestion(site: npm.host, whom: [npm], harness: "Claude Code", project: "coffee-store", tryOut: { _ in await withCheckedContinuation { waiting = $0 } },
                                                                 allow: { allowed.append("\($0) \($1)") }, close: { closed += 1; window.contentView = nil }))
        try await settle(window)
        elements(window).first { $0.text == "Allow for This Chat" }?.press()
        try await settle(window)
        let tries = elements(window).filter { $0.role == "AXButton" }
        check(tries.map(\.text) == ["Cancel"] && waiting != nil, "While the site is tried there is Cancel: \(tries.map(\.text))")
        tries.first?.press()
        try await settle(window)
        waiting?.resume(returning: .fine)
        try await Task.sleep(for: .milliseconds(200))
        check(closed == 1 && allowed.isEmpty, "and an answer that comes after it lets nothing through: \(allowed)")

        // The row: its name, how it stands, and the one thing to do, each without opening it.
        func row(_ flow: NetFlow, word: NetPlaceRow.Word? = nil, _ step: NetPlaceRow.Step) async throws -> (NetPlaceRow.Step?, [Element]) {
            var pressed: NetPlaceRow.Step?
            guard let place = NetPlace.list([flow, flow], harness: "Claude Code").first else { return (nil, []) }
            window.contentView = NSHostingView(rootView: NetPlaceRow(place: place, open: false, word: word, step: step, toggle: {}, act: { pressed = $0 }).frame(width: 320))
            try await settle(window)
            let found = elements(window)
            _ = found.first { $0.role == "AXButton" && $0.text == step.spoken }?.press()
            return (pressed, found)
        }
        let stopped = networkViewFlow(1, npm.host, .command("npm install"), outcome: .blocked, pass: true), went = networkViewFlow(2, npm.host, .command("npm install"))
        let offers = try await row(stopped, .allow(npm))
        let words = offers.1.first { $0.text == "registry.npmjs.org, npm install" && $0.role == "AXButton" }
        check(offers.0 == .allow(npm) && words?.value == "stopped 2 times", "A stopped row says so and has Allow in the row itself: \(offers.1.map { "\($0.role) \($0.text): \($0.value)" })")
        let taken = try await row(stopped, word: .allowed(in: nil), .takeBack(npm.host))
        check(taken.0 == .takeBack(npm.host) && taken.1.contains { $0.text == "registry.npmjs.org, npm install" && $0.value == "Stopped 2 times, then you allowed it" } && taken.1.contains { $0.text == "Block registry.npmjs.org Again" }, "Let through, it says that in the same place, in the order of time, and can be taken back there")
        let place = NetPlace.list([stopped, stopped], harness: "Claude Code")[0], once = NetPlace.list([stopped], harness: "Claude Code")[0], after = NetPlace.list([went], harness: "Claude Code")[0]
        var strange = stopped
        strange.stopped = .other
        let odd = NetPlace.list([strange], harness: "Claude Code")[0], rules = NetChoices(passes: [npm])
        check(NetPlaceRow.line(.allowed(in: nil), place) == "Stopped 2 times, then you allowed it · npm install" && NetPlaceRow.line(.allowed(in: "coffee-store"), once) == "Stopped, then you allowed it in coffee-store · npm install"
              && NetPlaceRow.said(.allowed(in: nil), after) == "Allowed for this chat" && NetPlaceRow.line(.allowed(in: nil), odd) == "You allowed it, but it asked for another site · npm install" && NetPlaceRow.line(nil, place) == place.line,
              "What was stopped and then allowed never reads as if it were still stopped, and what is stopped all the same says why: \(NetPlaceRow.line(.allowed(in: nil), place))")
        check(rules.past(place) && !rules.past(odd) && !NetChoices().past(place) && !rules.past(after), "Only what is over with leaves the card")
        let open = try await row(went, .block(npm.host, asks: true))
        let quiet = try await row(networkViewFlow(3, "stats.example.com", .unknown, outcome: .blocked, pass: false), .allow(NetAllowance(host: "stats.example.com", commands: false)!))
        check(open.0 == .block(npm.host, asks: true) && open.1.contains { $0.value == "2 times, sent 20 B, received 40 B" }, "One that went out has Block there")
        check(quiet.0 != nil && quiet.1.contains { $0.text == "stats.example.com, Claude Code itself" && $0.value == "stopped 2 times" }, "A row without a reason can be let through like any other")
    }

    /// The names that a program chose, which may be one that wants to be let out: whose site it is stays readable, nothing in it plays
    /// another, and it moves neither the buttons nor what the question is about.
    private static func networkViewNames() async throws {
        let label = String(repeating: "a", count: 63), long = "login.example.com." + [label, label, label].joined(separator: ".") + ".evil-site.net"
        check(long.count > 220 && NetName.cut(long) == "…" + long.suffix(39) && NetName.cut(long, 64).hasSuffix(".evil-site.net") && NetName.cut("registry.npmjs.org") == "registry.npmjs.org", "A long name is cut at its start: \(NetName.cut(long))")
        let alike = NetName.shown("\u{430}pple.com"), full = NetName.shown("\u{FF41}pple.com")
        check(alike.hasPrefix("xn--") && alike.hasSuffix(".com") && NetName.shown("b\u{FC}cher.example") == "xn--bcher-kva.example" && !full.unicodeScalars.contains { $0.value > 0x7E && !"‹›".unicodeScalars.contains($0) }, "One with letters that look alike is the name on the wire: \(alike), \(full)")
        for bad in ["good.example\u{202E}ten.live", "a\nAllow everything", "a b.example", "a\t.example", "a\u{0}.example", "a\u{200B}b.example", "a\u{A0}b.example", "good.example\u{2044}x.evil.example", "good.example/\u{430}.evil.example", "\u{2028}x.example", "e\u{301}\u{202D}.example"] {
            let shown = NetName.shown(bad)
            check(shown.unicodeScalars.allSatisfy { (0x21 ... 0x7E).contains($0.value) || "‹›".unicodeScalars.contains($0) } && shown != "good.example" && shown.contains("‹U+"), "Nothing that turns, hides or breaks gets into a name: \(shown)")
        }
        check(NetName.words("npm\n install \u{202E} x") == "npm install ‹U+202E› x" && NetName.words(String(repeating: "x ", count: 900)).count == 120, "nor into what asked, which has an end")
        let hostile = [long, "good.example\u{202E}ten.live", "a\nAllow everything.example", "\u{430}pple.com"].enumerated().map {
            networkViewFlow(Int64($0.offset), $0.element, .mcp("fig\nma\u{202E}"), outcome: .blocked, chain: ["claude", "a\u{202E}\nb"], detail: NetToolServer.project)
        }
        let rows = NetPlace.list(hostile, harness: "Claude Code")
        check(rows.count == 4 && rows.allSatisfy { row in !(row.name + row.why + row.line + row.spoken + row.id).unicodeScalars.contains { [0x202E, 0x0A].contains($0.value) } }, "The rows have none of it: \(rows.map { NetName.cut($0.name) })")

        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 420), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        func question(_ site: String, _ moment: NetQuestion.Moment) -> NetQuestion {
            NetQuestion(site: site, whom: NetAllowance.both(site), harness: "Claude Code", project: "coffee-store", tryOut: { _ in .fine }, allow: { _, _ in }, close: {}, moment: moment)
        }
        func height(_ site: String, _ moment: NetQuestion.Moment) -> CGFloat { NSHostingView(rootView: question(site, moment)).fittingSize.height }
        let failed = NetQuestion.Moment.fails(.chat, "\(long) could not be found. Is this Mac online?")
        check(NetAllowance(host: long, commands: true) != nil && height(long, .asks) < height("a.example", .asks) + 40 && height(long, .shares(.chat)) < height("a.example", .shares(.chat)) + 50 && height(long, failed) < 230,
              "The question is hardly taller for the longest name: \(height(long, .asks)) for \(height("a.example", .asks)), \(height(long, failed))")
        window.contentView = NSHostingView(rootView: question(long, .asks))
        try await settle(window)
        let asked = elements(window)
        check(asked.contains { $0.text.hasPrefix("Allow …") && $0.text.hasSuffix(".evil-site.net?") } && asked.filter { $0.role == "AXButton" }.map(\.text) == ["Allow for This Chat", "Always in coffee-store"], "and says whose site it is: \(asked.map(\.text))")
        let word = NetworkAnswer(NetSummary(), blocked: true, allowed: [long], whose: "for this chat")
        check(word.title.hasSuffix(".evil-site.net can be reached") && word.title.count < 70 && NetworkWords.block(long, harness: "Pi").title.count < 90, "The headline too: \(word.title)")

        // A flood while the question is open: the rows hold, and each still offers what it offered.
        let first = (0 ..< 3).map { networkViewFlow(Int64($0), "host-\($0).example", .command("curl"), outcome: .blocked, pass: true) }
        let still = NetStill(), before = NetPlace.list(first, harness: "Claude Code")
        still.hold(.init(places: before, sites: [], line: "3 attempts were stopped."))
        let flood = first + (10 ..< 900).map { networkViewFlow(Int64($0), $0 % 3 == 0 ? "host-1.example" : "flood-\($0).example", .command("curl"), outcome: .blocked, pass: true) }
        let now = still.rows(NetPlace.list(flood, harness: "Claude Code"), of: .stopped)
        check(now.rows.map(\.id) == before.map(\.id) && now.new > 500 && now.rows.map { $0.latest.first?.allowance } == before.map { $0.latest.first?.allowance } && still.kept?.line == "3 attempts were stopped.",
              "Hundreds of new sites neither move the row that is asked about nor change what it asks: \(now.new) wait")

        still.ask(.init(places: [], sites: [], line: "You allowed it. 9 attempts were stopped."))
        check(still.kept?.line == "You allowed it. 9 attempts were stopped." && still.kept?.places.count == 3, "The line under the headline is the one of when the question opened, and the rows are those that stood there")

        // The keys of a question, which come to the window behind it.
        func key(_ code: UInt16, _ letter: String = "\r", repeats: Bool = false, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: repeats, keyCode: code)!
        }
        let look = PopoverEscape.look, behind = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        behind.isReleasedWhenClosed = false
        defer { PopoverEscape.look = look; behind.close() }
        PopoverEscape.look = { ($0 === window, $0 === window ? behind : nil) }
        /// A question with these keys, each with the time before it: what was let through, and whether each key was the question's.
        func keys(_ keys: [(Duration, NSEvent)], in source: NSWindow? = nil) async throws -> (allowed: [String], taken: [Bool]) {
            var allowed: [String] = [], taken: [Bool] = []
            window.contentView = NSHostingView(rootView: NetQuestion(site: "a.example", whom: NetAllowance.both("a.example"), harness: "Claude Code", project: "coffee-store", tryOut: { _ in .fine },
                                                                     allow: { allowed.append("\($0) \($1)") }, close: {}))
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            for (wait, event) in keys {
                try await Task.sleep(for: wait)
                taken.append(QuestionKeys.takes(event, in: source ?? behind))
            }
            try await settle(window)
            return (allowed, taken)
        }
        let enter = key(36), moment = Duration.milliseconds(900), soon = Duration.milliseconds(50)
        let early = try await keys([(soon, enter)])
        check(early.allowed.isEmpty && early.taken == [false], "A Return that was meant for the composer as the question opened stays the composer's: \(early)")
        let held = try await keys([(soon, key(36, repeats: true)), (moment, key(36, repeats: true))])
        check(held.allowed.isEmpty && held.taken == [true, true], "One that is held down allows nothing and sends nothing: \(held)")
        let answer = try await keys([(moment, enter)]), other = try await keys([(moment, key(48, "\t")), (soon, enter)]), back = try await keys([(moment, key(125, "")), (soon, key(126, "")), (soon, enter)])
        check(answer.allowed == ["chat false"] && answer.taken == [true] && other.allowed == ["always false"] && back.allowed == ["chat false"], "A moment later Return allows it for the chat, and after Tab or an arrow for the project: \(answer), \(other), \(back)")
        let wrote = try await keys([(moment, key(7, "x")), (moment, enter)]), shortcut = try await keys([(moment, key(8, "c", .command)), (soon, enter)])
        check(wrote.allowed.isEmpty && wrote.taken == [false, false] && shortcut.taken == [false, true], "Whoever goes on writing sends the message with Return, and allows nothing: \(wrote)")
        let elsewhere = try await keys([(moment, enter)], in: NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true))
        check(elsewhere.taken == [false] && elsewhere.allowed.isEmpty, "A key in another window isn't its own")
        window.contentView = nil
        check(!QuestionKeys.takes(enter, in: behind), "and with the question gone Return is everybody's again")
    }

    /// The Keychain is locked as the app starts: the page says so, in the narrowest pane too, and no longer once it is open.
    private static func networkViewLocked(_ temp: URL) async throws {
        let vault = NetworkVaultStandIn()
        vault.state.withLock { $0.locked = true }
        NetworkBook.vault = vault
        defer { NetworkBook.vault = nil }
        let state = PickerState(store: Store(temp.appendingPathComponent("network-locked")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .ready) }, services: inert)
        state.networks.patience = .milliseconds(20)
        let chat = OpenChat.still(folder: home + "/Sites/network-locked", model: large, tool: "claude", phase: .running), hub = NetworkHub()
        hub.set(chat.id, NetSwitches(blocked: true))
        hub.untold[chat.id] = .init()
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: BrowserSplit.pane, height: 420), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        window.contentView = NSHostingView(rootView: NetworkPage(state: state, chat: chat).environment(\.networkHub, hub))
        func says(_ words: String) -> Bool { elements(window).contains { $0.text == "Block Internet" && $0.help.contains(words) } }
        let sentence = NetworkWords.untold(.reading, locked: true)
        check(await networkWaitUntil(.seconds(20)) { says(sentence) }, "Under Block Internet stands that the Keychain is locked: \(elements(window).filter { $0.text == "Block Internet" }.map(\.help))")
        vault.state.withLock { $0.locked = false }
        check(await networkWaitUntil(.seconds(20)) { !says(sentence) }, "and once it is open that is gone by itself")
    }

    /// A chat that tried 500 sites: a card shows the first few and the rest as asked for, and stays quick with all of them.
    private static func networkViewMany(_ temp: URL) async throws {
        let state = PickerState(store: Store(temp.appendingPathComponent("network-many")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .ready) }, services: inert)
        let chat = OpenChat.still(folder: home + "/Sites/network-many", model: large, tool: "claude", phase: .running), hub = NetworkHub()
        hub.set(chat.id, NetSwitches(blocked: true))
        func attempt(_ id: Int, _ host: String) { hub.record(networkViewFlow(Int64(id), host, .command("curl"), outcome: .blocked, chat: chat.id, pass: true)) }
        for n in 0 ..< 500 { attempt(n, "host-\(n).a-rather-long-name-of-a-site-nobody-would-ever-want-to-type.example.com") }
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: BrowserSplit.pane, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        window.contentView = NSHostingView(rootView: NetworkPage(state: state, chat: chat).environment(\.networkHub, hub))
        try await settle(window)
        func rows() -> [Element] { elements(window).filter { $0.role == "AXButton" && $0.value.hasPrefix("stopped") } }
        var found = rows()
        check(found.count == NetworkPage.most && found.first?.text.hasPrefix("host-499.") == true && elements(window).contains { $0.text == "500 sites" }, "Of 500 sites the first few are there, the newest first: \(found.count)")
        let allow = elements(window).filter { $0.text.hasPrefix("Allow …") && $0.text.hasSuffix("-want-to-type.example.com") && $0.role == "AXButton" }
        check(allow.count == NetworkPage.most && allow.allSatisfy { $0.frame.width > 40 } && found.allSatisfy { $0.frame.width > 150 && $0.frame.width < BrowserSplit.pane - 60 }, "A long name leaves the button its room in the narrowest pane: \(found.map(\.frame.width))")
        for _ in 0 ..< 5 {
            _ = elements(window).first { $0.text.hasPrefix("Show ") && $0.text.hasSuffix(" More") }?.press()
            try await settle(window)
        }
        found = rows()
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let height = window.contentView.map(all)?.compactMap { ($0 as? NSScrollView)?.documentView?.frame.height }.max() ?? 0
        check(height > 500 * 40 && !elements(window).contains { $0.text.hasPrefix("Show ") } && found.count > 5 && found.count < 100, "and all of them after a few clicks, of which those in view are drawn: \(height) points, \(found.count) rows")
        let clock = ContinuousClock(), took = clock.measure {
            for n in 0 ..< 5 {
                attempt(1_000 + n, "host-250.a-rather-long-name-of-a-site-nobody-would-ever-want-to-type.example.com")
                window.contentView?.layoutSubtreeIfNeeded()
            }
        } / 5
        check(took < .milliseconds(700), "An attempt more with 500 rows drawn takes \(took)")
    }

    /// Codex's single sites can't be blocked. One that was let through is let through no longer once its switch is off: the page says so,
    /// and the proxies hear of it.
    private static func networkViewCodex(_ temp: URL) async throws {
        let state = PickerState(store: Store(temp.appendingPathComponent("network-codex")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .ready) }, services: inert)
        let chat = OpenChat.still(folder: home + "/Sites/network-codex", model: large, tool: "codex", phase: .running), hub = NetworkHub(), site = "registry.npmjs.org"
        state.terminals.add(chat)
        hub.unruled = { state.unruled($0) }
        var told: [Set<String>] = []
        hub.allowances = { told.append(Set($0[chat.id]?.keys.map { $0 } ?? [])) }
        hub.set(chat.id, NetSwitches(blocked: true))
        state.allow(NetAllowance.both(site), in: chat, always: false, shares: false, on: hub)
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close(); state.terminals.close(chat) }
        window.contentView = NSHostingView(rootView: NetworkPage(state: state, chat: chat).environment(\.networkHub, hub))
        try await settle(window)
        func control() -> Element? { elements(window).first { $0.text == site && $0.role == "AXCheckBox" } }
        check(!hub.ruleable(chat.id) && control()?.value == "1" && hub.lets(chat.id, NetAllowance(host: site, commands: true)!), "In a Codex chat with Block Internet a site is let through, and its switch is on")
        _ = control()?.press()
        try await settle(window)
        check(control()?.value == "0" && NetAllowance.both(site).allSatisfy { !hub.lets(chat.id, $0) } && told.last == [] && hub.list(chat.id) == ChatSites(on: [site]) && hub.said.contains(chat.id),
              "Switched off it is let through no longer, though a Codex chat can have no site blocked, and it stays in the list: \(hub.list(chat.id))")
        check(elements(window).contains { $0.text.contains("Blocked, as everything else is") || $0.help.contains("Blocked, as everything else is") } && elements(window).contains { $0.text == "Nothing leaves this Mac" }, "and the page says so")
        // One that the project gave is this chat's own word from then on. The project keeps its own.
        hub.arrange(chat.id, allowing: true) { $0.allow(site, SitePass(commands: true), given: true) }
        state.say(site, on: false, in: chat, always: false, on: hub)
        check(hub.list(chat.id) == ChatSites(on: [site]), "The same for one from its project's list: \(hub.list(chat.id))")
    }

    /// A row under Stopped whose site the person has unblocked says so, and has Block again.
    private static func networkViewFreed() {
        let flow = { (stopped: NetStop) in NetFlow(id: 1, chat: UUID(), started: .now, ended: .now, host: "video.example", address: "video.example:443", port: 443, seenBy: .proxy, cause: .command("curl"), outcome: .blocked, stopped: stopped) }
        let site = NetPlace.list([flow(.site)], harness: "Claude Code")[0], internet = NetPlace.list([flow(.internet)], harness: "Claude Code")[0]
        check(NetPlaceRow.freed(site, .block("video.example", asks: false)) == "Let through from now on" && NetPlaceRow.freed(site, .unblock("video.example")) == nil && NetPlaceRow.freed(site, nil) == nil
              && NetPlaceRow.freed(internet, .block("video.example", asks: false)) == nil, "A site that was unblocked says under Stopped that it is let through from now on")
        check(NetPlaceRow.line(.other("Let through from now on"), site).hasPrefix("Let through from now on · "), "before what it was stopped for")
    }

    /// A web search that the model's server answers for Claude Code goes out from there: it is a row of its own, and nobody says that nothing left.
    private static func networkViewSearch(_ temp: URL) async throws {
        let state = PickerState(store: Store(temp.appendingPathComponent("network-search")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .ready) }, services: inert)
        let chat = OpenChat.still(folder: home + "/Sites/coffee-store", model: large, tool: "claude", phase: .running), other = OpenChat.still(folder: home + "/Sites/coffee-store", model: large, tool: "pi", phase: .running)
        for each in [chat, other] { state.terminals.add(each) }
        check(state.network.searches?(chat.id)?.server == "oMLX" && state.network.searches?(other.id) == nil, "On oMLX it is the server that searches for Claude Code, and for no harness that does so by itself")
        check(LocalSettings.searches([:]) == "DuckDuckGo and other search engines" && LocalSettings.searches(["web_search_provider": "brave", "web_search_brave_api_key": "x"]) == "Brave Search"
              && LocalSettings.searches(["web_search_provider": "searxng", "web_search_searxng_url": "https://search.example.org/x"]) == "search.example.org" && LocalSettings.searches(["web_search_provider": "new"]) == nil, "and where it looks is known by its settings")
        let hub = NetworkHub(), id = chat.id
        hub.searches = { $0 == id ? ("oMLX", "DuckDuckGo") : nil }
        hub.set(id, NetSwitches())
        hub.called(HookTool(phase: .pre, name: "WebSearch", id: "a"), chat: id)
        check(hub.visits[id] == nil, "Asked for and not answered, nothing went out yet")
        hub.called(HookTool(phase: .post, name: "WebSearch", id: "a"), chat: id)
        hub.called(HookTool(phase: .post, name: "WebSearch", id: "b"), chat: other.id)
        let summary = hub.summary(id), answer = NetworkAnswer(summary, blocked: false)
        check(answer.title == "1 web search went out" && answer.line == "By oMLX, for this chat. The chat’s own programs reached nothing." && hub.visits[other.id] == nil && NetworkStatus(summary: summary, blocked: false, watched: true).mode == .online,
              "Answered, the headline says who looked it up: “\(answer.title)” “\(answer.line)”")
        hub.called(HookTool(phase: .post, name: "WebSearch", id: "c"), chat: id)
        let row = NetPlace.list(hub.all(id), harness: "Claude Code").first { $0.server }
        check(row?.name == "Web search" && row?.why == "By oMLX, which asks DuckDuckGo" && row?.part == .out && row?.line == "By oMLX, which asks DuckDuckGo · 2 times" && row.map { [$0].ends } == .some(nil) && row?.latest.first.map(hub.unblockable) == .some(NetworkWords.searched),
              "It is a row of its own, with where it was looked up and no size that nobody knows: \(row?.line ?? "none")")
        check(NetworkAnswer(NetSummary(hosts: 1, sent: 1_000, searches: 2, searcher: "oMLX"), blocked: false).line == "↑ 1 KB ↓ 0 B. 2 web searches went out by oMLX too. The model runs on this Mac."
              && NetworkAnswer(NetSummary(searches: 1, searcher: "oMLX"), blocked: true).line == "1 web search went out before." && NetworkAnswer(NetSummary(searches: 1), blocked: false).line.hasPrefix("By the model’s server"), "beside other sites, and before the internet was blocked, too")
        for each in [chat, other] { state.terminals.close(each) }
    }

    /// The browser beside the chat has rows of its own: where its pages went, with Block, and what was kept from them, with Allow… for the
    /// browser alone.
    private static func networkViewBrowser(_ temp: URL) async throws {
        let state = PickerState(store: Store(temp.appendingPathComponent("network-browser")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .ready) }, services: inert)
        let chat = OpenChat.still(folder: home + "/Sites/coffee-store", model: large, tool: "claude", phase: .running), hub = NetworkHub(), id = chat.id
        state.terminals.add(chat)
        hub.set(id, NetSwitches())
        hub.enclosed.insert(id)
        func went(_ address: String, _ page: String, _ stopped: NetStop? = nil) { hub.visited(id, BrowserVisit(url: URL(string: address)!, page: page, stopped: stopped)) }
        for (address, page) in [("https://docs.example.org/a", "t1 1"), ("https://docs.example.org/b.css", "t1 1"), ("https://docs.example.org/c", "t1 2"), ("http://192.168.1.50:8080/", "t1 3"), ("http://localhost:5173/", "t1 4"), ("about:blank", "t1 5")] { went(address, page) }
        hub.record(networkViewFlow(1, "docs.example.org", .command("curl"), chat: id))
        let summary = hub.summary(id)
        check(summary.hosts == 1 && summary.pane == 0 && summary.paneNear == 1 && summary.browsed && hub.visits[id]?.count == 3, "One for each page and place, nothing of this Mac's, and a site that a program reached too counts once: \(summary)")
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 800), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close(); state.terminals.close(chat) }
        window.contentView = NSHostingView(rootView: NetworkPage(state: state, chat: chat).environment(\.networkHub, hub))
        try await settle(window)
        func row(_ name: String) -> Element? { elements(window).first { $0.role == "AXButton" && $0.text == name + ", The browser beside the chat" } }
        func button(_ name: String) -> [Element] { elements(window).filter { $0.role == "AXButton" && $0.text == name } }
        check(row("docs.example.org")?.value == "2 times" && row("192.168.1.50:8080")?.value == "reached" && !elements(window).contains { $0.text.hasSuffix("The browser beside the chat") && $0.value.contains(" B") } && button("Block docs.example.org").count == 2,
              "Its rows say who it was and how many pages, no size that nobody knows, and offer Block: \(row("docs.example.org")?.value ?? "none")")
        _ = button("Block docs.example.org").first?.press()
        try await settle(window)
        check(hub.list(id).off == ["docs.example.org"] && button("Unblock docs.example.org").count == 2, "Blocked there it is for the chat and its browser: \(hub.list(id))")

        // With the internet blocked: what a page was without, and by which rule.
        hub.arrange(id) { $0 = ChatSites() }
        hub.set(id, NetSwitches(blocked: true))
        went("https://fonts.googleapis.com/css", "t1 6", .internet)
        went("https://fonts.googleapis.com/css2", "t1 6", .internet)
        went("http://plain.example/", "t1 6", .internet)
        went("http://nas.local/", "t1 6", .lan)
        try await settle(window)
        let found = elements(window)
        check(row("fonts.googleapis.com")?.value == "stopped" && button("Allow fonts.googleapis.com").count == 1 && button("Allow plain.example").isEmpty && button("Allow nas.local").isEmpty
              && row("plain.example")?.help.contains(NetworkWords.onlySecure) == true && row("nas.local")?.help.contains(NetworkWords.lanOff) == true && found.contains { $0.text.hasPrefix("3 attempts were stopped.") },
              "What was kept from a page is under Stopped, with Allow… where a site can be allowed, and else with the reason: \(found.map(\.text))")
        state.allowInBrowser(["fonts.googleapis.com"], in: chat, always: false, shares: false, on: hub)
        hub.visited(id, BrowserVisit(url: URL(string: "https://fonts.googleapis.com/css")!, page: "t1 7"))
        try await settle(window)
        check(hub.list(id).passes["fonts.googleapis.com"] == SitePass(browser: true) && row("fonts.googleapis.com")?.value.hasPrefix("Allowed for this chat") == true && button("Block fonts.googleapis.com Again").first?.press() == true,
              "Allowed, it is under Went Out with the way back: \(row("fonts.googleapis.com")?.value ?? "none")")
        try await settle(window)
        check(hub.list(id).passes.isEmpty, "which takes it back")
        hub.forget(id)
        check(hub.visits[id] == nil, "A closed chat leaves none")
    }

    /// The switch of a site that is let through takes that back and no more: once the internet is open the site is reached like any other. It
    /// was blocked for itself, and stayed so, with ssh kept off the internet for it.
    private static func networkViewTakenBack(_ temp: URL) async throws {
        let state = PickerState(store: Store(temp.appendingPathComponent("network-back")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .ready) }, services: inert)
        let chat = OpenChat.still(folder: home + "/Sites/coffee-store", model: large, tool: "claude", phase: .running), hub = NetworkHub(), id = chat.id
        state.terminals.add(chat)
        hub.set(id, NetSwitches(blocked: true))
        hub.arrange(id) { $0.set("video.example", on: false) }
        for site in ["npm.example", "video.example"] { state.allow(NetAllowance.both(site), in: chat, always: false, shares: false, on: hub) }
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close(); state.terminals.close(chat) }
        window.contentView = NSHostingView(rootView: NetworkPage(state: state, chat: chat).environment(\.networkHub, hub))
        try await settle(window)
        func control(_ site: String) -> Element? { elements(window).first { $0.text == site && $0.role == "AXCheckBox" } }
        check(control("npm.example")?.value == "1" && control("npm.example")?.help == "Allowed · this chat. Block npm.example Again" && control("npm.example")?.press() == true, "The switch of an allowed site says what it does: \(control("npm.example")?.help ?? "none")")
        try await settle(window)
        check(hub.list(id) == ChatSites(on: ["npm.example", "video.example"], passes: ["video.example": SitePass(commands: true, harness: true, shut: true)]) && control("npm.example")?.value == "0" && control("npm.example")?.help.hasPrefix("Blocked, as everything else is") == true,
              "Switched off it is let through no longer, and is not blocked for itself: \(hub.list(id))")
        _ = control("video.example")?.press()
        try await settle(window)
        check(hub.list(id) == ChatSites(off: ["video.example"], on: ["npm.example"]) && control("video.example")?.help.hasPrefix("Blocked · this chat") == true, "One that was blocked before it was allowed is blocked again: \(hub.list(id))")
        hub.set(id, NetSwitches(rules: hub.rules[id] ?? NetRules()))
        try await settle(window)
        check(control("npm.example")?.value == "1" && control("video.example")?.value == "0", "With the internet open the one is reached like any other, and the other stays blocked")

        // Block Again at a row: out of the list, but for one that was blocked before.
        hub.set(id, NetSwitches(blocked: true, rules: hub.rules[id] ?? NetRules()))
        for site in ["npm.example", "video.example", "new.example"] { state.allow(NetAllowance.both(site), in: chat, always: false, shares: false, on: hub) }
        for site in ["new.example", "video.example"] { state.shutAgain(site, in: chat, row: true, on: hub) }
        check(hub.list(id).off == ["video.example"] && hub.list(id).on == ["npm.example"], "Block Again does the same: \(hub.list(id))")
        // Block in the menu is the person's word for good.
        hub.block(id, site: "npm.example")
        check(hub.list(id).off == ["video.example", "npm.example"] && hub.list(id).passes.isEmpty, "Blocked for itself it stays so")

        // The project's list, and a harness whose single sites can't be blocked.
        var project = ProjectNetwork(sites: [OwnSite(name: "video.example")])
        for site in ["video.example", "npm.example"] { project.allow(site, SitePass(commands: true)) }
        let stored = try JSONDecoder().decode(ProjectNetwork.self, from: JSONEncoder().encode(project.sound))
        for site in ["video.example", "npm.example"] { project.takeBack(site) }
        check(stored.list.first { $0.name == "video.example" }?.pass?.shut == true && stored.list.first { $0.name == "npm.example" }?.pass?.shut == false && project.sound.list == [OwnSite(name: "npm.example", on: true), OwnSite(name: "video.example")],
              "The project's list has it the same, and keeps which was blocked: \(project.sound.list)")
        let codex = UUID()
        hub.set(codex, NetSwitches(blocked: true))
        hub.give(codex, stored.list)
        hub.unruled = { $0 == codex }
        hub.shutAgain(codex, "video.example")
        check(hub.rules[codex] == nil && hub.list(codex).passes["video.example"] == nil && hub.list(codex).on.contains("video.example"), "A chat that can have no site blocked gets none by it: \(hub.list(codex))")
    }

    /// Always in the project, for a site that is let through in the chat: it is asked about before it is in every new chat.
    private static func networkViewAlways(_ temp: URL) async throws {
        let state = PickerState(store: Store(temp.appendingPathComponent("network-always")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .ready) }, services: inert)
        let chat = OpenChat.still(folder: home + "/Sites/coffee-store", model: large, tool: "claude", phase: .running), hub = NetworkHub(), still = NetStill(), npm = NetAllowance(host: "registry.npmjs.org", commands: true)!
        state.terminals.add(chat)
        hub.set(chat.id, NetSwitches(blocked: true))
        hub.record(networkViewFlow(1, npm.host, .command("npm install"), outcome: .blocked, chat: chat.id, pass: true))
        let places = NetPlace.list(hub.flows[chat.id] ?? [], harness: "Claude Code")
        // As with the pointer among the rows, where the row stays after the person let it through.
        still.hold(.init(places: places, sites: []))
        hub.allow(chat.id, [npm])
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close(); state.terminals.close(chat) }
        window.contentView = NSHostingView(rootView: NetworkPage(state: state, chat: chat, opened: Set(places.map(\.id)), still: still).environment(\.networkHub, hub))
        try await settle(window)
        let always = elements(window).first { $0.text == "Always in coffee-store…" && $0.role == "AXButton" }
        check(always?.press() == true, "The open row of an allowed site offers it for the project, with a question to come: \(elements(window).map(\.text))")
        try await settle(window)
        check(state.networks.of(chat.folder).network.list.isEmpty && hub.list(chat.id).given.isEmpty, "and lets nothing through in the project's chats before it is answered: \(state.networks.of(chat.folder).network.list)")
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
              && model.sums.hosts == 3 && model.line == "coffee-store, Codex · last 7 days, since it was opened · 3 sites · ↑ 23 KB ↓ 4 MB online",
              "Opened for one chat, the window shows that chat alone, with its harness and project chosen")
        check(model.nothing.hasPrefix("Nothing went out in this time since this chat was opened."), "and says of nothing since when that is, as a chat from before a quit has a row of its own")
        model.harness = "claude"
        await model.settled()
        check(model.nothing == "Nothing went out in this time." && model.chat == nil && store.asked.get().last?.chat == nil, "Another harness is no longer that chat")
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
        /// The pane's two pages in the bar, while it is open, and the button that opens and closes it.
        func sign(_ page: SidePane.Page) -> Element? { paneSign(found, page) }
        func side() -> Element? { paneButton(found) }
        /// What its tooltip says. On macOS 26 a tooltip in the toolbar doesn't reach VoiceOver, and the button's value says it.
        func tells() -> String { side().map { HeaderRoom.wide ? $0.value : $0.help } ?? "no button" }
        /// Which page the bar says is in view. Nil: the pane is closed.
        func says(_ page: SidePane.Page?) -> Bool {
            guard let page else { return side()?.text == "Show Side Pane" && SidePane.always.allSatisfy { sign($0) == nil } }
            return side()?.text == "Hide Side Pane" && SidePane.always.allSatisfy { sign($0)?.value.hasPrefix("In view") == ($0 == page) }
        }
        check(says(nil) && tells() == "Show the browser beside the chat (⌃⌘I). Online · 5 hosts. ↑ 332 KB ↓ 11.5 MB so far.",
              "While a chat is shown the bar has a button for the pane beside it, whose tooltip says how the chat is doing with the network: \(tells())")
        /// Each sign's tooltip, from the left: a view of its own over the sign.
        func tips() -> [String] {
            let views = ToolbarMarker.item(window, .pages)?.view?.descendants.compactMap { $0 as? BarTip.Tip } ?? []
            return views.filter { $0.bounds.width > 20 && $0.bounds.height > 20 }.sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }.map { $0.toolTip ?? "" }
        }
        func inView() -> Bool { barInView(window) && surfaceItem(window) != nil }
        check(inView(), "Chat | Terminal and the side pane's button are in view")
        // At once, as a zoom or a tiled window does: an item can go into the toolbar's menu with the buttons, and comes back.
        window.setContentSize(LauncherLayout.minimum)
        try await settled()
        check(inView(), "In the narrowest window too")
        window.setContentSize(LauncherLayout.chat)
        hub.blocked.insert(chat.id)
        try await settled()
        found = elements(window)
        check(tells().contains("Block Internet is on") && found.contains { $0.text == "Internet Blocked" }, "Blocked, the bar and the button's tooltip say so")
        hub.blocked.remove(chat.id)
        hub.unwatched.insert(chat.id)
        try await settled()
        found = elements(window)
        check(tells().contains("Shellstar does not see this chat's connections"),
              "A chat that runs without a proxy of its own says it is not watched, whatever the setting")
        hub.unwatched.remove(chat.id)

        // The pane has no row for its two pages: what it shows begins at its top.
        var pushed = try await pressPane(window) { browsers.shown == [chat.id] }
        try await settled()
        check(pushed == true && hub.tabs.isEmpty && browsers.shown == [chat.id], "The button opens the pane at the browser first")
        try await settled()
        found = elements(window)
        check(says(.browser) && sign(.browser)?.help.hasPrefix("The browser is in view (⌥⌘B hides it).") == true && inView(), "It says that the browser is in view and what hides it, and every item stays in view")
        check(found.filter { SidePane.always.map(\.rawValue).contains($0.text) && ["AXButton", "AXCheckBox", "AXRadioButton"].contains($0.role) }.count == 2, "Each page has one place, in the bar and nowhere else")
        /// How far the middle of the pane's first line is under the bar.
        func under(_ element: Element?) -> CGFloat { element.map { window.convertToScreen(window.contentLayoutRect).maxY - $0.frame.midY } ?? -1 }
        let address = under(found.first { $0.role == "AXButton" && $0.text == "Back" })
        check(abs(address - (8 + BrowserToolbar.button.height / 2)) < 1.5, "The browser's own row is the pane's first, right under the bar: its middle is \(address) points under it")
        check(sign(.network)?.press() == true && hub.tabs == [chat.id] && browsers.shown == [chat.id],
              "The network's sign turns to the chat's connections beside the terminal, the browser behind them")
        try await settled()
        found = elements(window)
        check(says(.network) && sign(.network)?.help.hasPrefix("The chat’s connections are in view. ") == true && inView() && tips() == [sign(.browser)?.help, sign(.network)?.help],
              "The bar says so then, and each page has its own tooltip, over itself: \(tips())")
        let headline = under(found.first { $0.text == "5 sites were reached" })
        check(abs(headline - address) < 2, "The Network page begins there too, its headline on the line where the address was, so that nothing jumps: \(headline) and \(address) points")
        check(found.contains { $0.text == "5 sites were reached" } && found.contains { $0.text.hasPrefix("↑ 332 KB ↓ 11.5 MB. The model runs on this Mac.") }, "The page answers first: how many sites were reached, and how much went")
        check(found.contains { $0.text == "api.anthropic.com, Claude Code’s usage statistics" && $0.value == "sent 316 KB, received 16 KB" } && found.contains { $0.text == "registry.npmjs.org, npm install" }
              && found.contains { $0.text == "Went Out" } && found.contains { $0.text == "5 sites" } && !found.contains { $0.text == "Stopped" },
              "Under it what went out, each row with who, why and how much, and nothing of what there isn't")
        let stayed = found.first { $0.text == "The model on this Mac" }
        check(stayed?.value == "Closed" && !found.contains { $0.text.hasPrefix("The model, ") } && stayed?.press() == true, "What stayed on this Mac is one line, which opens")
        try await settled()
        found = elements(window)
        check(found.contains { $0.text == "The model, Your prompts and the replies" } && found.first { $0.text == "The model on this Mac" }?.press() == true, "and shows it")

        // Its switches ask the window to start the chat again.
        func control(_ name: String) -> Element? { found.first { $0.text == name && $0.role == "AXCheckBox" } }
        check(control("Block Internet")?.value == "0" && control(NetworkWords.skip)?.value == "0" && control("Block Internet")?.help == "Keeps the chat to this Mac and the model on it. " + NetworkWords.blockHelp
              && !found.contains { $0.text == "Quiet" },
              "Block Internet and Skip Statistics and Updates are switches, off at first, and VoiceOver says the words under each and what switching costs")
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
        check(control(NetworkWords.skip) == nil && control("Local Network") != nil, "While it does, there is nothing to skip, and the local network has its switch")
        // Allowing: offered where it was stopped, said there once it counts, and taken back there. A site of the person's has a switch that isn't dead.
        for id: Int64 in 41 ... 43 {
            hub.record(NetFlow(id: id, chat: chat.id, started: Date(), ended: Date(), host: "mcp.example.com", address: "mcp.example.com:443", port: 443, seenBy: .proxy, chain: ["claude"], cause: .mcp("figma"),
                               outcome: .blocked, detail: NetToolServer.person, allowance: NetAllowance(host: "mcp.example.com", commands: false)))
        }
        // Its own statistics are not for letting through, and a name under a blocked one can't be.
        for id: Int64 in 44 ... 45 {
            hub.record(NetFlow(id: id, chat: chat.id, started: Date(), ended: Date(), host: "api.anthropic.com", address: "api.anthropic.com:443", port: 443, seenBy: .proxy, chain: ["claude"], cause: .harness("telemetry"), outcome: .blocked))
        }
        LocalNames.standIn(hosts: "127.0.0.1 shop.test")
        defer { LocalNames.stand.withLock { $0 = nil } }
        hub.arrange(chat.id) { $0.set("shop.test", on: true); $0.set("video.example.com", on: false, given: true); $0.set("a.video.example.com", on: true) }
        try await settled()
        found = elements(window)
        check(found.contains { $0.text == "mcp.example.com, figma, a tool you added" && $0.value == "stopped 3 times" } && found.contains { $0.text == "Stopped" } && found.contains { $0.text == "Allow mcp.example.com" && $0.role == "AXButton" && $0.enabled },
              "A stopped row has Allow without being opened")
        check(found.contains { $0.text == "api.anthropic.com, Claude Code’s usage statistics" && $0.value == "stopped 2 times" && $0.help.hasSuffix(NetworkWords.statistics) } && !found.contains { $0.text == "Allow api.anthropic.com" },
              "and one that can't be let through has none, and says why")
        check(control("video.example.com").map { $0.enabled && $0.value == "0" } == true && control("shop.test")?.value == "1" && control("shop.test")?.help == "On this Mac, not blocked. Block shop.test" && control("a.video.example.com") == nil
              && found.contains { $0.text.contains("Blocked with video.example.com") },
              "A blocked site has a switch that lets it through, a name of this Mac one that blocks it, and one that could do nothing isn't there")
        // Both ways, as often as one likes: once unblocked it had no switch any more.
        check(control("shop.test")?.press() == true && hub.list(chat.id).off.contains("shop.test"), "A name of this Mac is blocked by its switch: \(hub.list(chat.id))")
        // Blocked, its switch was dead under Block Internet. There is nothing to ask about it.
        try await settled()
        found = elements(window)
        check(control("shop.test").map { $0.enabled && $0.value == "0" && $0.help == "Blocked by its name · this chat. Unblock shop.test" } == true && control("video.example.com")?.help.hasSuffix(". Allow video.example.com…") == true && control("shop.test")?.press() == true
              && hub.list(chat.id).on.contains("shop.test"), "A name of this Mac that was blocked is unblocked by its switch, at once and without a question: \(hub.list(chat.id))")
        try await settled()
        found = elements(window)
        check(control("shop.test")?.value == "1", "and its switch stays, to block it again")
        func allow() { state.allow(NetAllowance.both("mcp.example.com"), in: chat, always: false, shares: false, on: hub) }
        func told(_ value: String) -> Bool { found.contains { $0.text == "mcp.example.com, figma, a tool you added" && $0.value == value } }
        // As with the pointer among the rows.
        NetStill.used?.hold(.init(places: NetPlace.list(hub.flows[chat.id] ?? [], harness: "Claude Code"), sites: state.stands(chat, on: hub)))
        allow()
        try await settled()
        found = elements(window)
        check(found.contains { $0.text == "Only mcp.example.com can be reached" } && found.contains { $0.text.hasPrefix("You allowed it for this chat, until you take it back.") && $0.text.hasSuffix(" 5 attempts were stopped.") }
              && told("Stopped 3 times, then you allowed it"), "Allowed, the headline and the row say so, the row in its place")
        check(found.first { $0.text == "Block mcp.example.com Again" }?.press() == true && hub.list(chat.id).passes.isEmpty, "and the same row takes it back")
        try await settled()
        found = elements(window)
        check(found.contains { $0.text == "Nothing leaves this Mac" } && told("stopped 3 times") && found.contains { $0.text == "Allow mcp.example.com" }, "Then nothing leaves this Mac again")
        allow()
        NetStill.used?.release(after: .zero)
        try await settled()
        found = elements(window)
        check(!found.contains { $0.text.hasPrefix("mcp.example.com, ") } && control("mcp.example.com")?.value == "1" && found.contains { $0.text.hasPrefix("api.anthropic.com, ") }, "With the pointer elsewhere it is among the person's sites alone, and what is stopped stays")
        state.takeBack("mcp.example.com", in: chat, on: hub)
        try await settled()
        found = elements(window)
        check(told("stopped 3 times") && control("mcp.example.com") == nil, "and taken back it is there again")
        LocalNames.stand.withLock { $0 = nil }
        hub.arrange(chat.id) { $0 = ChatSites() }
        hub.change(chat.id, blocked: false, quiet: false)
        // The person's sites: a switch each, and the row of a site says what can be done about it.
        hub.enclosed.insert(chat.id)
        hub.arrange(chat.id) { $0.set("youtube.com", on: false, given: true) }
        try await settled()
        found = elements(window)
        check(control("youtube.com")?.value == "0" && control("youtube.com")?.help.hasSuffix(". Unblock youtube.com") == true && found.contains { $0.text == "Add Site…" && $0.role == "AXButton" }
              && found.contains { $0.text == "Your Sites" } && !found.contains { $0.text.contains("proxy") }, "Your Sites is a list with a switch for each")
        check(control("youtube.com")?.press() == true && hub.list(chat.id) == ChatSites(on: ["youtube.com"]), "Switched on, the site may be reached, and stays in the list as this chat's own: \(hub.list(chat.id))")
        try await settled()
        found = elements(window)
        check(control("youtube.com")?.value == "1" && control("youtube.com")?.press() == true && hub.list(chat.id) == ChatSites(off: ["youtube.com"]), "and off again, in the same place")
        check(found.first { $0.text == "Block registry.npmjs.org" && $0.role == "AXButton" }?.press() == true && hub.list(chat.id).off == ["youtube.com", "registry.npmjs.org"], "The row of a site blocks it, without being opened: \(hub.list(chat.id))")
        try await settled()
        found = elements(window)
        check(found.first { $0.text == "registry.npmjs.org, npm install" }?.press() == true, "A row opens")
        try await settled()
        found = elements(window)
        check(found.contains { $0.text == "Always in \(URL(fileURLWithPath: folder).lastPathComponent)" && $0.role == "AXButton" } && found.first { $0.text == "Unblock registry.npmjs.org" }?.press() == true
              && hub.list(chat.id) == ChatSites(off: ["youtube.com"], on: ["registry.npmjs.org"]), "and undoes it there, or makes it the project's: \(hub.list(chat.id))")
        // Nothing is blocked any more, and the chat still runs in the sandbox of the site that was: the way out stands beside the words.
        hub.arrange(chat.id) { $0.set("youtube.com", on: true) }
        try await settled()
        found = elements(window)
        let starts = asked.count
        hub.restart = { asked.append(($1.blocked, $1.quiet)) }
        check(found.contains { $0.text == "Nothing is blocked any more, but ssh and a few other programs need a restart to get online." } && found.first { $0.text == "Restart" && $0.role == "AXButton" }?.press() == true && asked.count == starts + 1 && asked.last.map { $0 == (false, false) } == true,
              "With nothing blocked any more, what ssh still lacks comes with a restart, which one press asks for")
        hub.wait(chat.id, NetSwitches(), ends: true)
        try await settled()
        found = elements(window)
        check(found.contains { $0.text == "Nothing is blocked any more. ssh and a few other programs get online from the next message on." } && !found.contains { $0.text == "Restart" } && found.contains { $0.text == "Restart Now" },
              "While a reply is written it waits for its end, and can be had now")
        hub.unwait(chat.id)
        hub.restart = nil
        hub.arrange(chat.id) { $0 = ChatSites() }
        hub.enclosed.remove(chat.id)
        try await settled()
        found = elements(window)
        check(found.contains { $0.text == NetworkWords.noSites(blocked: false) } && found.contains { $0.text == "Block registry.npmjs.org" }, "With none of them one quiet line stands there, and the first is asked about")
        // "While the rest stays open" is not said where nothing is.
        let shut = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 90), styleMask: .borderless, backing: .buffered, defer: false)
        shut.isReleasedWhenClosed = false
        shut.contentView = NSHostingView(rootView: YourSites(stands: [], blocked: true, harness: "Claude Code", set: { _, _ in }, question: { _, _, _ in fatalError("Nobody asked") }, choices: { _ in [] }, sheet: { AddSite { _, _ in } }))
        try await settle(shut)
        let quiet = elements(shut).map(\.text)
        check(quiet.contains("None yet. Allow a site here while the rest stays blocked.") && !quiet.contains { $0.contains("stays open") }, "With the internet blocked it says what holds then: \(quiet)")
        shut.contentView = nil
        shut.close()
        check(found.first { $0.text == "registry.npmjs.org, npm install" }?.press() == true, "The row closes")
        try await settled()
        found = elements(window)
        pushed = try await pressPane(window) { browsers.shown.isEmpty }
        try await settled()
        check(pushed == true && hub.tabs.isEmpty && browsers.shown.isEmpty, "The button hides the pane")
        try await settled()
        found = elements(window)
        let gone = says(nil)
        pushed = try await pressPane(window) { hub.tabs == [chat.id] }
        try await settled()
        check(gone && pushed == true && hub.tabs == [chat.id] && SidePane(chat: chat.id, network: hub, browsers: browsers).page == .network,
              "And once more it opens at the connections at once, the browser not before them")
        // Each chat has its own pane, as it was left.
        let beside = OpenChat.still(folder: folder, model: large, tool: "pi", phase: .running)
        terminals.add(beside)
        state.show(beside)
        try await settled()
        found = elements(window)
        check(says(nil), "Another chat's pane is closed")
        state.show(chat)
        terminals.close(beside)
        try await settled()
        found = elements(window)
        check(says(.network), "And this one's is at the connections, where it was")
        // The browser off in Settings: it stays in the capsule, can't be pressed there and says why.
        browsers.policy.enabled = false
        try await settled()
        found = elements(window)
        check(says(.network) && sign(.browser)?.value.hasPrefix("Off") == true && sign(.browser)?.enabled == false && sign(.browser)?.help == SidePane.off && sign(.network)?.enabled == true && inView(),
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
        check(try await pressPane(window) { hub.tabs.isEmpty }, "The button can be pressed")
        try await settled()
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
        check(ToolbarMarker.item(window, .tools) == nil, "With no chat shown the toolbar has no button for the pane")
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
        let side = view?.items.first { $0.action == #selector(SidePaneMenu.toggleSidePane(_:)) }, names = view?.items.map(\.title) ?? []
        check(side?.title == "Show Side Pane" && side?.keyEquivalent == "i" && side?.keyEquivalentModifierMask == [.command, .control] && names.firstIndex(of: "Show Side Pane") == names.firstIndex(of: "Hide Sidebar").map { $0 + 1 }
              && (side?.target as? NSMenuItemValidation)?.validateMenuItem(side!) == false, "And Show Side Pane after the sidebar's item, with Control-Command-I: \(names)")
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
        var name: String, hub: NetworkHub, chat: OpenChat, opened: Set<String> = [], stayed = false, shapes = false, height: CGFloat = 640, held = false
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
        func tries(_ from: Int64, _ count: Int64, _ host: String, _ cause: NetCause, chain: [String] = ["claude"], detail: String? = nil) -> [NetFlow] {
            (0 ..< count).map { flow(from + $0, chat, host, cause, address: host + ":443", outcome: .blocked, chain: chain, detail: detail, pass: NetAllowance(host: host, commands: cause.kind == .command)) }
        }
        func local(_ from: Int64, _ ports: [Int], _ words: String, _ program: String) -> [NetFlow] {
            ports.enumerated().map { flow(from + Int64($0.offset), chat, "localhost", .command(words), port: $0.element, address: "127.0.0.1:\($0.element)", sent: 2_000, received: 48_000, chain: ["claude", "zsh", program]) }
        }
        let stopped = tries(400, 277, "stats.example.com", .unknown) + tries(700, 3, "files.example.net", .command("curl"), chain: ["claude", "zsh", "curl"]) + tries(710, 1, "docs.example.org", .tool("WebFetch"), detail: "https://docs.example.org/start")
            + tries(720, 4, "registry.npmjs.org", .command("npm install"), chain: ["claude", "zsh", "npm", "node"], detail: "npm install zod")
        let here = local(800, [5173, 5174, 24678], "npm run dev", "node") + local(810, [5432, 6379], "npm test", "node") + local(820, [3000, 9229], "node", "node")
        let mcp = flow(390, chat, "mcp.example.com", .mcp("Example"), sent: 3_000, received: 21_000, detail: NetToolServer.person, pass: NetAllowance(host: "mcp.example.com", commands: false))
        let tried = [model(chat, 862_000, 17_000)] + stopped
        let online = networkViewSample(chat.id, start: start)
        let near = online + [flow(20, chat, "localhost", .command("npm run dev"), port: 5173, address: "127.0.0.1:5173", sent: 2_000, received: 48_000, chain: ["claude", "zsh", "node"]),
                             flow(21, chat, nil, .command("psql"), port: 5432, address: "127.0.0.1:5432", sent: 900, received: 4_100, chain: ["claude", "zsh", "psql"]),
                             flow(22, chat, "192.168.1.50", .command("curl"), port: 8080, address: "192.168.1.50:8080", sent: 400, received: 12_000, chain: ["claude", "zsh", "curl"])]
        let sites = ["registry.npmjs.org", "github.com", "codeload.github.com", "nodejs.org", "esm.sh", "cdn.jsdelivr.net", "deno.land"]
        let busy = online + (0 ..< 212).map { n in
            flow(Int64(30 + n), chat, sites[n < 150 ? 0 : n % sites.count], .command(n < 150 || n % sites.count == 0 ? "npm install" : n % sites.count < 3 ? "git clone" : "curl"), sent: 1_100, received: 84_000, chain: ["claude", "zsh", "npm", "node"])
        }
        // As the owner sees it: one site let through, one of the project's blocked, one on this Mac, and much that was stopped.
        let mine = [OwnSite(name: "shop.test", on: true), OwnSite(name: "video.example.com")]
        let allowed = hub(chat, blocked, [model(chat, 862_000, 17_000), mcp] + stopped + here)
        allowed.give(chat.id, mine)
        allowed.arrange(chat.id) { $0.set("video.example.com", on: false, given: true) }
        allowed.allow(chat.id, NetAllowance.both("mcp.example.com"))
        let taken = hub(chat, blocked, [model(chat, 862_000, 17_000)] + stopped + here)
        taken.allow(chat.id, [npm])
        let opens = hub(chat, NetSwitches(rules: NetRules(sites: ["video.example.com"])), [model(chat, 862_000, 17_000)]
                        + (0 ..< 12).map { flow(400 + $0, chat, "stats.example.com", .unknown, sent: 420, received: 170) }
                        + [flow(420, chat, "downloads.example.com", .harness("update"), sent: 4_000, received: 10_300_000), mcp]
                        + (0 ..< 6).map { flow(430 + $0, chat, "registry.npmjs.org", .command("npm install"), sent: 1_500, received: 200_000, chain: ["claude", "zsh", "npm", "node"], detail: "npm install zod") }
                        + tries(440, 2, "www.video.example.com", .command("curl"), chain: ["claude", "zsh", "curl"]) + local(800, [5173, 5432, 6379], "npm run dev", "node"))
        opens.give(chat.id, mine)
        opens.enclosed.insert(chat.id)
        // The one site is on this Mac, and the chat still runs in the sandbox of one that was blocked; and the same name blocked, beside the others.
        let own = hub(chat, NetSwitches(), [model(chat, 862_000, 17_000), flow(430, chat, "registry.npmjs.org", .command("npm install"), sent: 9_000, received: 1_200_000, chain: ["claude", "zsh", "npm", "node"])])
        own.arrange(chat.id) { $0.set("shop.test", on: true) }
        own.enclosed.insert(chat.id)
        let shut = hub(chat, blocked, [model(chat, 862_000, 17_000)] + tries(710, 1, "docs.example.org", .tool("WebFetch"), detail: "https://docs.example.org/start"))
        shut.give(chat.id, mine)
        shut.arrange(chat.id) { $0.set("video.example.com", on: false, given: true); $0.set("shop.test", on: false) }
        shut.allow(chat.id, NetAllowance.both("registry.npmjs.org"))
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
        let reached = [flow(2, chat, "registry.npmjs.org", .command("npm install"), sent: 9_000, received: 1_200_000, chain: ["claude", "zsh", "npm", "node"]),
                   flow(3, chat, "www.youtube.com", .command("curl"), address: "www.youtube.com:443", outcome: .blocked, chain: ["claude", "zsh", "curl"])]
        let list = [OwnSite(name: "youtube.com"), OwnSite(name: "github.com", on: true)], ruled = NetRules(sites: ["youtube.com", "api.anthropic.com"])
        let sited = hub(chat, NetSwitches(rules: ruled), reached), rested = hub(chat, NetSwitches(blocked: true, rules: ruled), [model(chat, 31_000, 4_200)] + stopped.suffix(1)), pends = hub(chat, NetSwitches(), reached)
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
                NetworkPagePicture(name: "Near", hub: hub(chat, NetSwitches(), near), chat: chat, stayed: true), NetworkPagePicture(name: "Busy", hub: hub(chat, NetSwitches(), busy), chat: chat),
                NetworkPagePicture(name: "Blocked", hub: hub(chat, blocked, tried), chat: chat, shapes: true),
                NetworkPagePicture(name: "Opened", hub: hub(chat, blocked, tried), chat: chat, opened: ["0 registry.npmjs.org npm install"], shapes: true),
                NetworkPagePicture(name: "Allowed", hub: allowed, chat: chat, shapes: true, height: 720), NetworkPagePicture(name: "Taken", hub: taken, chat: chat, opened: ["0 registry.npmjs.org npm install"], stayed: true, height: 780, held: true),
                NetworkPagePicture(name: "Own-Site", hub: own, chat: chat, shapes: true), NetworkPagePicture(name: "Own-Site-Blocked", hub: shut, chat: chat, shapes: true),
                NetworkPagePicture(name: "Open", hub: opens, chat: chat, shapes: true, height: 720), NetworkPagePicture(name: "Waits", hub: waits, chat: chat, shapes: true),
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
        LocalNames.standIn(hosts: "127.0.0.1 shop.test shop2.test")
        defer { LocalNames.stand.withLock { $0 = nil } }
        let pages = networkViewPages(chat, other, hermes), changes = ["Open", "Own-Site-Blocked"].map { name in pages.first { $0.name == name }!.hub }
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

        /// As with the pointer among the rows.
        func still(_ each: NetworkPagePicture) -> NetStill {
            let still = NetStill()
            if each.held { still.hold(.init(places: NetPlace.list(each.hub.flows[each.chat.id] ?? [], harness: each.chat.harness.name), sites: state.stands(each.chat, on: each.hub))) }
            return still
        }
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
                try part(NetworkPage(state: state, chat: each.chat, opened: each.opened, stayed: each.stayed, still: still(each)).environment(\.networkHub, each.hub).background(BrowserSurface.colour),
                         "Network-Page-" + each.name + "-" + suffix, appearance, width: 400, height: each.height)
                guard each.shapes else { continue }
                try part(NetworkPage(state: state, chat: each.chat, opened: each.opened, stayed: each.stayed, still: still(each)).environment(\.networkHub, each.hub).background(BrowserSurface.colour),
                         "Network-Page-" + each.name + "-Narrow-" + suffix, appearance, width: BrowserSplit.pane, height: each.height)
                try part(NetworkPage(state: state, chat: each.chat, opened: each.opened, stayed: each.stayed, still: still(each)).environment(\.networkHub, each.hub).background(BrowserSurface.colour),
                         "Network-Page-" + each.name + "-Wide-" + suffix, appearance, width: 700, height: each.height)
            }
            try part(AddSite(project: "coffee-store", costs: NetworkWords.costs("Claude Code"), text: "youtube.com") { _, _ in }, "Network-Add-Site-" + suffix, appearance, width: 332)
            try part(AddSite(project: "coffee-store", text: "github.io") { _, _ in }, "Network-Add-Site-Refused-" + suffix, appearance, width: 332)
            let allows = AddSite.Allows(harness: "Claude Code") { _ in .fine }
            try part(AddSite(project: "coffee-store", allows: allows, text: "mcp.example.com") { _, _ in }, "Network-Add-Site-Allow-" + suffix, appearance, width: 332)
            // Another address for a site that is blocked in the project, one that is let through, and one of this Mac's.
            for (name, hub, old, new) in [("Blocked", changes[0], "video.example.com", "videos.example.org"), ("Allowed", changes[1], "registry.npmjs.org", "npm.example.com"), ("Own", changes[0], "shop.test", "shop2.test")] {
                let stands = state.stands(chat, on: hub)
                try part(AddSite(project: "coffee-store", allows: allows, change: .init(stand: stands.first { $0.name == old }!, stands: stands, blocked: hub.blocked.contains(chat.id)) { _, _, _ in }, text: new) { _, _ in }, "Network-Change-Address-" + name + "-" + suffix, appearance, width: 332)
            }
            for (name, moment) in [("Asks", NetQuestion.Moment.asks), ("Tries", .tries(.chat)), ("Shares", .shares(.chat)), ("Fails", .fails(.chat, "registry.npmjs.org didn’t answer."))] {
                try part(NetQuestion(site: "registry.npmjs.org", whom: [NetAllowance(host: "registry.npmjs.org", commands: true)!], harness: "Claude Code", project: "coffee-store", tryOut: { _ in try? await Task.sleep(for: .seconds(60)); return .fine },
                                     allow: { _, _ in }, close: {}, moment: moment), "Network-Question-" + name + "-" + suffix, appearance, width: 268)
            }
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
