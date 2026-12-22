import AppKit
import SwiftUI

/// The pictures of the speed that the app counts, in the bar under a chat on Ollama and in the row under a reply:
/// SHELLSTAR_RENDER_ONLY=writing draws these alone, as build/Preview-Writing-<name>-<Light or Dark>.png.
extension Tests {
    static func renderWriting(_ store: Store, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        var services = inert
        services.pace = { _ in nil }
        services.present = { _ in true }
        var catalog = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: medium)
        catalog.engine = "Ollama"
        let known = catalog, ollama = OllamaEngine(base: URL(string: "http://127.0.0.1:1")!, helper: "/nowhere", folder: URL(fileURLWithPath: "/nowhere"))
        let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected launch during render") }, chats: { _ in sample }, fetch: { _, _ in known },
                                services: services, engines: { _, _ in ollama })
        state.catalog = known
        let folder = home + "/Sites/coffee-store"
        state.projects = [Project(path: folder, time: Int(Date().timeIntervalSince1970) - 120, pinned: false)]
        state.path = folder
        state.attended = true
        state.onScreen = true
        state.terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        let gigabyte = UInt64(Tests.gigabyte)
        state.load.run(false)
        state.load.take(LoadSample(processors: [[0, 0, 0, 0]], gpu: 91, used: 38 * gigabyte, total: 64 * gigabyte))
        state.load.take(LoadSample(processors: [[14, 0, 86, 0]], gpu: 91, used: 38 * gigabyte, total: 64 * gigabyte))
        func turn(_ seconds: Double) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        func spin(_ done: () -> Bool) { let end = Date().addingTimeInterval(5); while !done(), Date() < end { turn(0.01) } }
        let window = AnyView(PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder()))
            .environment(\.browserHub, BrowserHub(persistent: false)).environment(\.networkHub, NetworkHub()).environment(\.browserPaintsGlass, true)
            .environment(\.appearsActive, true))
        ChatHeader.drawnActive = true
        defer { ChatHeader.drawnActive = false }
        let answer = "The cart is read while the last write is still under way, so the page sees a file that ends in the middle of a line. "
            + "Writing to a temporary file and renaming it fixes that: a reader then finds the old cart or the new one, and never half of either.\n\n"
            + "- `save()` writes `cart.json.tmp` and renames it.\n- `load()` stays as it is."

        /// One turn of a chat on this harness, at 24 tokens a second, while it writes or once it is over.
        func scene(_ harness: String, tells: Int?, writes: Bool) throws {
            let engine = FakeChatEngine(harness: harness)
            let chat = OpenChat.still(folder: folder, model: medium, tool: harness, mode: .resume, phase: .running, title: "Why does the cart lose an item?", engine: ollama)
            chat.note(session: "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d")
            state.terminals.add(chat)
            let talk = ChatSessionController(harness: harness, folder: folder, model: medium, permission: .acceptEdits, session: chat.session) { _ in engine }
            chat.enterChat(talk, resting: false)
            talk.load(nil)
            state.show(chat)
            Task { try? await talk.send("Why does the cart lose an item?") }
            spin { talk.status == .working && talk.transcript.openTurn?.items.isEmpty == false }
            let meter = talk.meter, id = talk.transcript.openTurn?.id, now = Date(), words = answer.split(separator: " ", omittingEmptySubsequences: false).map { $0 + " " }
            for index in 0 ..< 240 { meter.take(.textDelta(id: "m", index % 2 == 0 ? " so" : " far"), turn: id, at: now.addingTimeInterval(2 + Double(index) / 24)) }
            meter.look(at: now.addingTimeInterval(12))
            let counted = ChatEvent.usage(ChatUsage(context: 21 * 1024, window: 64 * 1024))
            if writes {
                Task { await engine.say(.textDelta(id: "text", words.prefix(34).joined())); await engine.say(counted) }
                spin { talk.transcript.item("text") != nil && talk.transcript.usage?.context != nil }
                talk.turnBegan = Date().addingTimeInterval(-12)
            } else {
                if let tells { meter.take(.usage(ChatUsage(input: 4000, output: tells)), turn: id, at: now.addingTimeInterval(12)) }
                meter.take(.turnEnded(.endTurn, usage: nil), turn: nil, at: now.addingTimeInterval(12))
                let figures = meter.figures[id ?? ""], newest = meter.newest
                Task { for event in [.text(id: "text", answer), counted, .turnEnded(.endTurn, usage: nil)] { await engine.say(event) } }
                spin { talk.transcript.openTurn == nil && talk.status == .idle }
                if let id { meter.figures[id] = figures; talk.took[id] = 12 }
                meter.newest = newest
            }
            turn(0.1)
        }
        try scene("claude", tells: nil, writes: true)
        try render(window, "Writing-While-" + suffix, CGSize(width: 1000, height: 560))
        try scene("claude", tells: 251, writes: false)
        try render(window, "Writing-After-" + suffix, CGSize(width: 1000, height: 560))
        try scene("opencode", tells: nil, writes: false)
        try render(window, "Writing-AfterCounted-" + suffix, CGSize(width: 1000, height: 560))
    }
}
