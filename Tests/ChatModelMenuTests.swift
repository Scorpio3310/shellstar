import AppKit
import SwiftUI

extension Tests {
    /// The model's menu in the composer: each model's name alone with all that is known of it in words under it, in a line
    /// that macOS draws, and one effort marked, the one the next message goes with. Part of SHELLSTAR_TEST_ONLY=chatcommands.
    @MainActor static func chatModelItems() async throws {
        effortChoices()

        let sees = "Qwen4-35B-A3B-oQ6e-mtp", blind = "someone-coder-30b", unknown = "mystery"
        func model(_ id: String, _ size: Int?, loaded: Bool = false, _ traits: ModelTraits = ModelTraits()) -> Model {
            var model = Model(id: id, alias: "", loaded: loaded, loading: false, favorite: false, limit: size, reason: "", blocked: false, estimated: false)
            model.traits = traits
            return model
        }
        let catalog = Catalog(state: .ready, models: [model(sees, 512 * 1024, loaded: true, ModelTraits(vision: true, tools: true, thinking: true)),
                                                      model(blind, 128 * 1024, ModelTraits(vision: false, tools: true, thinking: false)), model(unknown, nil)])
        let folder = "/Users/someone/Sites/coffee-store", fake = FakeEngine(kind: .omlx, answer: { _ in catalog })
        let state = PickerState(store: Store(fm.temporaryDirectory.appendingPathComponent("shellstar-model-menu-" + UUID().uuidString)), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in catalog }, services: inert, engines: { kind, _ in kind == .omlx ? fake : FakeEngine(kind: kind, answer: { _ in Catalog(state: .offline) }) })
        state.catalog = catalog
        let chat = OpenChat.still(folder: folder, model: sees, tool: "claude", phase: .running)

        /// What the effort's panel lists, from the top: the levels, each with what stands at its end, then what another one costs, under
        /// the one that is on, and Ultracode.
        func effort(_ conversation: ChatSessionController) -> EffortChoices { EffortChoices(state, conversation, chat: chat) }
        func efforts(_ conversation: ChatSessionController) -> [(title: String, line: String?, on: Bool)] {
            let choices = effort(conversation)
            return choices.rows.map { ($0.title + ($0.note.isEmpty ? "" : " · " + $0.note), $0.on ? choices.cost : nil, $0.on) }
                + (choices.ultracode.map { [(ChatEffort.ultracode, choices.splits, $0)] } ?? [])
        }
        func said(_ conversation: ChatSessionController) -> [String] { efforts(conversation).map { ($0.on ? "✓ " : "") + $0.title } }
        /// What the button says.
        func button(_ conversation: ChatSessionController) -> String { effort(conversation).said() }
        let owns = ChatEffort.Owns()
        func running(_ engine: FakeChatEngine, _ owns: ChatEffort.Owns = ChatEffort.Owns()) async throws -> ChatSessionController {
            let conversation = ChatSessionController(harness: "claude", folder: folder, model: sees, owns: owns) { _ in engine }
            conversation.begin()
            _ = await chatModelSoon { conversation.running }
            return conversation
        }

        let levels = ["low", "medium", "high", "xhigh", "max"]
        let engine = FakeChatEngine(efforts: levels, standing: .init(now: "high", own: "high", returns: true)), conversation = try await running(engine, owns)
        let models = ModelChoices(state, chat: chat, conversation: conversation).rows
        check(models.map(\.model) == [sees, blind, unknown] && models.map(\.chosen) == [true, false, false], "Each model has its name alone for a title: \(models.map(\.model))")
        check(models.map(\.line) == ["oMLX · 512K · sees pictures, thinks, calls tools", "128K · calls tools, can’t see pictures", nil],
              "And under it, in words, all that is known of it: \(models.map { $0.line ?? "nothing" })")
        check(ChatModelMenu.line(catalog.models[0], conversation, in: catalog) == "512K · loaded · sees pictures, thinks, calls tools", "as the /model panel says it")

        check(said(conversation) == ["Low · quickest", "Medium", "✓ High · usual", "Extra High", "Max · slowest"], "Before one is chosen the harness's own effort is marked, and named as the usual one: \(said(conversation))")
        try await conversation.setEffort("low")
        check(said(conversation) == ["✓ Low · quickest", "Medium", "High · usual", "Extra High", "Max · slowest"] && conversation.effort == "low", "The one chosen is marked then: \(said(conversation))")
        check(button(conversation) == "Low", "The effort's button names it")
        try await conversation.setEffort("high")
        let asked = await engine.asked.filter { $0.hasPrefix("effort") }
        check(said(conversation) == ["Low · quickest", "Medium", "✓ High · usual", "Extra High", "Max · slowest"] && conversation.effort == nil && asked == ["effort low", "effort of its own"],
              "Its own chosen again is its own: the chat asks for none any more: \(asked)")
        check(owns.own("claude", sees) == "high", "What it said its own is, is kept")
        await engine.stand(.init(now: "max", own: "max", returns: true))
        check(await chatModelSoon { said(conversation) == ["Low · quickest", "Medium", "High", "Extra High", "✓ Max · usual"] }, "A harness that is at another by itself has that one marked: \(said(conversation))")
        await conversation.end()

        // Codex with a model it doesn't know says no level of its own.
        let silent = FakeChatEngine(efforts: ["low", "medium", "high"], standing: .init(returns: true)), codex = try await running(silent)
        check(said(codex) == ["✓ Default · usual", "Low · quickest", "Medium", "High · slowest"], "Where the harness doesn't say its own, a Default is marked: \(said(codex))")
        try await codex.setEffort("medium")
        await silent.stand(.init(now: "medium", returns: true))
        check(await chatModelSoon { said(codex) == ["Default · usual", "Low · quickest", "✓ Medium", "High · slowest"] }, "It stays there to go back to: \(said(codex))")
        try await codex.setEffort(nil)
        await silent.stand(.init(returns: true))
        check(await chatModelSoon { said(codex) == ["✓ Default · usual", "Low · quickest", "Medium", "High · slowest"] } && codex.effort == nil, "And going back marks it again: \(said(codex))")
        check(button(codex) == "Default Effort", "The button says that it is the harness's own: \(button(codex))")
        try await codex.setEffort("medium")
        check(button(codex) == "Medium", "And the effort chosen, as long as it is on")
        await codex.end()

        // After a quit nothing runs, and which efforts there are isn't known: the one of the records stands alone.
        let resting = ChatSessionController(harness: "claude", folder: folder, model: sees, owns: ChatEffort.Owns()) { _ in FakeChatEngine(efforts: levels) }
        check(said(resting).isEmpty && effort(resting).none == "Known once Claude Code has run with this model" && button(resting) == "Effort", "Before a program of its harness has said its efforts, the button is grey and says why: \(effort(resting).none ?? "nothing")")
        // Said once by another chat, they can be chosen on a project's page, before anything runs.
        let heard = ChatEffort.Owns()
        heard.keep(levels: levels, "claude", sees)
        heard.keep("high", "claude", sees)
        let fresh = ChatSessionController(harness: "claude", folder: folder, model: sees, owns: heard) { _ in FakeChatEngine(efforts: levels) }
        check(said(fresh) == ["Low · quickest", "Medium", "✓ High · usual", "Extra High", "Max · slowest"] && button(fresh) == "High", "A chat that has not begun lists what the harness said last: \(said(fresh))")
        try await fresh.setEffort("max")
        check(said(fresh).last == "✓ Max · slowest" && button(fresh) == "Max", "One chosen there is the one it begins with: \(said(fresh))")
        let again = ChatSessionController(harness: "claude", folder: folder, model: sees, owns: heard) { _ in FakeChatEngine(efforts: levels) }
        again.take(effort: fresh.effort, ultracode: true)
        check(again.effort == "max" && again.ultracode == nil, "It goes along when the page's chat is made again, as after a change of model")
        try await fresh.setEffort("high")
        check(fresh.effort == nil, "And the harness's own is none")
        heard.keepSplits("claude", sees)
        check(fresh.ultracode == false && efforts(fresh).last?.title == "Ultracode", "Ultracode as well, once the harness said that it has it")
        try await fresh.setUltracode(true)
        again.take(effort: nil, ultracode: fresh.ultracodeChosen)
        check(fresh.ultracode == true && again.ultracode == true, "and it goes along too")
        resting.load(ChatHistory(turns: [], effort: "low"))
        check(said(resting) == ["✓ Low"] && efforts(resting)[0].line?.hasSuffix("once Claude Code runs") == true, "A chat from last time says the one it goes on with: \(said(resting))")
        check(button(resting) == "Low", "And so does the button")

        // Its own, as the last chat heard it: the records of a chat at that level don't say whether it was chosen.
        owns.keep("high", "claude", sees)
        for (level, returns) in [("high", true), ("high", false), ("low", true), ("low", false)] {
            let late = FakeChatEngine(efforts: levels, standing: .init(now: level, own: nil, returns: returns))
            let back = ChatSessionController(harness: "claude", folder: folder, model: sees, owns: owns) { _ in late }
            back.load(ChatHistory(turns: [], effort: level))
            check(said(back) == (level == "high" ? ["Low · quickest", "Medium", "✓ High · usual", "Extra High", "Max · slowest"] : ["✓ Low · quickest", "Medium", "High · usual", "Extra High", "Max · slowest"]) && button(back) == (level == "high" ? "High" : "Low"),
                  "After a quit the button names the effort, and the panel which one is the harness's own: \(said(back)) \(button(back))")
            back.begin()
            check(await chatModelSoon { back.running && said(back) == (level == "high" ? ["Low · quickest", "Medium", "✓ High · usual", "Extra High", "Max · slowest"] : ["✓ Low · quickest", "Medium", "High · usual", "Extra High", "Max · slowest"]) },
                  "And once it runs the menu knows its own too: \(said(back))")
            try await back.setEffort("high")
            let last = await late.asked.last { $0.hasPrefix("effort") }
            check(last == (returns ? "effort of its own" : "effort high") && back.effort == nil && effort(back).rows.first(where: \.on)?.note == "usual",
                  "Its own is asked for as such, or by its name where the harness has no other way back: \(last ?? "-")")
            check(owns.own("claude", sees) == (returns ? nil : "high"), "What was kept goes once the harness is at its own and says it anew")
            owns.keep("high", "claude", sees)
            await back.end()
        }

        // What another effort costs is under the one that is on, once there is something to read again.
        check(ChatEffort.again(turns: 0, local: true) == nil && ChatEffort.again(turns: 3, local: false) == nil && ChatEffort.again(turns: 1, local: true) != nil,
              "Another effort costs a reading once there is a conversation and the model runs on this Mac")
        let long = FakeChatEngine(efforts: levels, standing: .init(now: "high", own: "high", returns: true)), talk = try await running(long)
        try await talk.send("Hello")
        _ = await chatModelSoon { !talk.turns.isEmpty }
        let costs = efforts(talk).filter { $0.line != nil }
        check(costs.count == 1 && costs[0].on && costs[0].line == ChatEffort.again(turns: 1, local: true) && ChatEffort.again(turns: 1, local: true) == "Changing it makes the model read the chat again",
              "The menu says so under the effort that is on: \(costs.map { "\($0.title): \($0.line ?? "")" })")
        await talk.end()

        // Ultracode: a switch of its own under the efforts, only where the harness has it.
        /// The last thing in the panel.
        func last(_ conversation: ChatSessionController) -> [String] {
            efforts(conversation).suffix(1).map { ($0.on ? "✓ " : "") + $0.title + ($0.line.map { " / " + $0 } ?? "") }
        }
        let words = "Ultracode / Splits big tasks among agents. Slow on this Mac"
        // A program of its own for each start.
        let programs = (0 ..< 2).map { _ in FakeChatEngine(efforts: levels, standing: .init(now: "high", own: "high", returns: true)) }, splitting = programs[0]
        var next = programs[...]
        let task = ChatSessionController(harness: "claude", folder: folder, model: sees, owns: ChatEffort.Owns()) { _ in next.popFirst() ?? programs[1] }
        task.begin()
        _ = await chatModelSoon { task.running }
        check(last(task).last?.contains("Max") == true && task.ultracode == nil && button(task) == "High", "A harness without it has no switch for it: \(last(task))")
        await splitting.splits(false)
        check(await chatModelSoon { task.ultracode == false } && last(task) == [words], "One that has it has the switch under them, off at first, with what it does and costs: \(last(task))")
        try await task.setUltracode(true)
        check(last(task) == ["✓ " + words] && button(task) == "High · Ultracode" && said(task).filter { $0.hasPrefix("✓") } == ["✓ High · usual", "✓ Ultracode"],
              "On, it is marked beside the effort, which stays: \(last(task)) \(said(task))")
        try await task.setEffort("low")
        check(task.ultracode == true && button(task) == "Low · Ultracode" && effort(task).said(least: true) == "Low"
              && EffortChoices.said(nil, ultracode: true, least: true) == "Ultra" && EffortChoices.said("Low", ultracode: false, least: false) == "Low",
              "The button says both, and in the narrowest column one word")
        check(ChatEffort.splits(here: false) == "Splits big tasks among agents", "Only a model on this Mac makes it slow")
        // Each start of the program begins with it: a conversation gone on with has it off otherwise.
        await task.end()
        check(last(task).last == "✓ " + words, "With nothing running it still says so")
        task.begin()
        _ = await chatModelSoon { task.running }
        let begun = await programs[0].starts + programs[1].starts
        check(begun.map(\.ultracode) == [nil, true] && begun.map(\.effort) == [nil, "low"], "A program that starts again starts with it: \(begun.map { $0.ultracode.map(String.init) ?? "-" })")
        await programs[1].splits(true)
        await programs[1].splits(false)
        check(await chatModelSoon { task.ultracode == false } && task.ultracodeChosen == false, "Turned off by a command in the chat, it stays off")
        await task.end()
        // And so does a chat after a quit, whose harness's records say nothing of it.
        let kept = KeptChat(folder: folder, harness: "claude", model: sees, session: "11111111-1111-4111-8111-111111111111", surface: .chat, ultracode: true)
        let read = try JSONDecoder().decode(KeptChat.self, from: JSONEncoder().encode(kept)), row = OpenChat.kept(read, font: .monospacedSystemFont(ofSize: 12, weight: .regular), theme: .dark)
        let after = ChatSessionController(harness: "claude", folder: folder, model: sees, owns: ChatEffort.Owns()) { _ in FakeChatEngine(efforts: levels) }
        if let left = row.leftChatView { after.keep(left) }
        check(read == kept && after.ultracode == true && last(after).last == "✓ " + words, "After a quit the chat still says it, before its program runs: \(last(after))")
        try await after.setUltracode(false)
        check(after.ultracode == nil && after.ultracodeChosen == false, "And it can be turned off there")
        check(ChatSurface.terminalWords("claude", permission: .ask, effort: "low", ultracode: true) == ["--permission-mode", "default", "--effort", "ultracode"]
              && ChatSurface.terminalWords("codex", permission: .ask, effort: nil, ultracode: true) == ChatSurface.terminalWords("codex", permission: .ask, effort: nil),
              "In its terminal Claude Code starts with its own word for it")
    }

    private static func chatModelSoon(_ limit: Duration = .seconds(10), _ done: () -> Bool) async -> Bool {
        let clock = ContinuousClock(), end = clock.now + limit
        while !done() {
            if clock.now >= end { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    /// Whatever the harness says and the person chose, one effort is marked, and never two.
    private static func effortChoices() {
        let lists: [[String]] = [["low", "medium", "high"], ["off", "minimal", "low"], ["low", "high", "default"]], levels: [String?] = [nil, "low", "high", "off", "xhigh", "default"]
        var wrong: [String] = []
        for efforts in lists {
            // Only a harness that lists its own as a level says that it is at that one.
            let levels = levels.filter { $0 != "default" || efforts.contains("default") }
            for chosen in levels { for now in levels { for own in levels { for returns in [false, true] {
                let lines = ChatEffort.choices(efforts, chosen: chosen, standing: .init(now: now, own: own, returns: returns)), on = lines.filter(\.on)
                let ids = lines.map { $0.id ?? "" }
                if on.count != 1 || on[0].id != (now ?? chosen ?? (efforts.contains("default") ? "default" : nil)) || Set(ids).count != ids.count || !efforts.allSatisfy(ids.contains) || lines.filter({ $0.title == "Default" }).count > 1 || lines.filter(\.usual).count > 1 {
                    wrong.append("\(efforts) \(chosen ?? "-") \(now ?? "-") \(own ?? "-") \(returns): \(lines.map(\.title))")
                }
            } } } }
        }
        check(wrong.isEmpty && ChatEffort.choices([], chosen: "low", standing: .init(now: "low")).isEmpty, "One effort is marked, the one the next message goes with, and none where none is taken: \(wrong.prefix(3))")
        check(ChatEffort.choices(["low", "high", "default"], chosen: nil, standing: .init(now: "default", own: "default")).map(\.title) == ["Default", "Low", "High"],
              "A harness that lists its own as a level has it once, first")
        check(ChatEffort.choices(["low", "medium", "high"], chosen: nil, standing: .init(now: "xhigh", own: "xhigh", returns: true)).map { $0.title + ($0.usual ? "!" : "") } == ["Low", "Medium", "High", "Extra High!"],
              "A level of the harness's settings that isn't among those it is asked for is there too")
    }
}
