import AppKit
import Foundation
import SwiftUI

// The model suggested on a Mac that has none (`FirstModel`): the table, the words, when they show and when never, and that nothing is
// asked of the internet. Every engine here is made up or a server on this Mac. SHELLSTAR_TEST_ONLY=firstmodel runs these alone.
extension Tests {
    @MainActor static func firstModel(_ temp: URL) async throws {
        firstModelTable()
        firstModelWords()
        try await firstModelShows(temp)
        try await firstModelAsksNobody(temp)
        try await firstModelPage(temp)
        try await firstModelProject(temp)
        try await firstModelScript(temp)
    }
    private static func day(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }
    private static let now12 = day(2026, 12, 28)
    /// A table of the checks' own: a row that is taken out or changed before a release must not fail what is checked here of the rest.
    private static let rows = [
        FirstModel(16 ..< 32, "Small 9B", by: "Acme", omlx: .init("Jundot/Small-9B-oQ4e", 8.1), ollama: .init("small:9b", 7.7), cache: 1.4, given: 12.7, note: "for small, clear tasks"),
        FirstModel(32 ..< 64, "Middle-27B", by: "Example", "MIT", omlx: .init("Jundot/Middle-27B-oQ4e", 17.5), ollama: .init("middle:27b", 19.4), cache: 4.3, given: 26.8, heavy: true),
        FirstModel(64 ..< .max, "Large-35B", by: "Acme", omlx: .init("mlx-community/Large-35B-oQ4e", 35.2), ollama: .init("large:35b", 36.7), cache: 1.3, given: 51),
    ]
    private static func said(_ memory: Int, _ chip: String = "Apple M4 Pro", _ engine: EngineKind = .omlx, _ now: Date = now12, _ table: [FirstModel] = rows) -> FirstModel.Said? {
        FirstModel.said(memory: memory, chip: chip, engine: engine, now: now, table: table)
    }

    // MARK: The table

    @MainActor private static func firstModelTable() {
        // The table that ships.
        for row in FirstModel.table {
            let least = Double(row.macs.lowerBound)
            check(row.macs.lowerBound >= FirstModel.least && ["Apache 2.0", "MIT"].contains(row.licence), "A row is for a Mac that has room, under a free licence · \(row.name)")
            check(["Jundot/", "mlx-community/"].contains { row.omlx.name.hasPrefix($0) } && row.omlx.name.split(separator: "/").count == 2 && row.ollama.name.split(separator: ":").count == 2 && !row.ollama.mac.isEmpty,
                  "It has a build for oMLX by oMLX's maker or mlx-community, and a tag at Ollama · \(row.name)")
            for engine in [EngineKind.omlx, .ollama] {
                let page = FirstModel.Said(model: row, memory: row.macs.lowerBound, engine: engine).page
                check(page?.scheme == "https" && page?.host == (engine == .omlx ? "huggingface.co" : "ollama.com") && page?.path.hasSuffix(engine == .omlx ? row.omlx.name : row.ollama.name) == true, "and a page on each · \(page?.absoluteString ?? "none")")
            }
            check(fits(row) && row.given < least, "Its weights, a twentieth more and 64K of context fit into what macOS gives on its smallest Mac · \(row.name)")
        }
        check(FirstModel.table.indices.dropFirst().allSatisfy { FirstModel.table[$0 - 1].macs.lowerBound < FirstModel.table[$0].macs.lowerBound }, "The rows go from the least memory to the most, as a Mac gets the last one that is for it")
        for memory in [16, 24, 31, 32, 48, 64, 96, 128, 512] {
            guard let one = FirstModel.said(memory: memory, chip: "Apple M5 Max", engine: .omlx, now: now12), let model = one.model else { continue }
            check(one.title == "\(model.name) by \(model.maker) fits this Mac's \(memory) GB." && fits(model) && model.macs.lowerBound <= memory, "What ships is true on \(memory) GB: \(one.title)")
        }
        // One row for all from 32 GB on, until another stands from 64 GB on: that is the one line that brings it in or takes it out.
        let wide = FirstModel(32 ..< .max, "Middle-27B", by: "Example", omlx: .init("Jundot/Middle-27B-oQ4e", 17.5), ollama: .init("middle:27b", 19.4), cache: 4.3, given: 26.8)
        check([32, 63, 64, 512].allSatisfy { said($0, table: [rows[0], wide])?.model == wide } && said(63, table: [rows[0], wide, rows[2]])?.model == wide && said(64, table: [rows[0], wide, rows[2]])?.model == rows[2] && said(16, table: [rows[0], wide])?.model == rows[0],
              "A row for more memory goes before one for all, and without it that one stands")
        // The rule itself: 30 GB of weights on a Mac of 32 would not.
        check(!fits(FirstModel(32 ..< 64, "Too-Large", by: "Acme", omlx: .init("Jundot/x", 30), ollama: .init("x:1", 30), cache: 1, given: 26.8)), "A row whose weights don't fit there doesn't pass")

        for (memory, name) in [(16, "Small 9B"), (24, "Small 9B"), (31, "Small 9B"), (32, "Middle-27B"), (48, "Middle-27B"), (63, "Middle-27B"), (64, "Large-35B"), (96, "Large-35B"), (128, "Large-35B"), (512, "Large-35B")] {
            check(said(memory)?.model?.name == name && said(memory)?.title.hasSuffix(" fits this Mac's \(memory) GB.") == true, "\(memory) GB is \(name), and the line has the Mac's own number: \(said(memory)?.title ?? "nothing")")
        }
        check(said(8)?.model == nil && said(8)?.title == "8 GB of memory is too little for a model that does well in a harness." && said(15)?.model == nil && said(8)?.symbol == "info.circle", "Under 16 GB it says that there is too little for any")
        // A row that is taken out leaves its Macs without a word, and no other's.
        for gone in rows.indices {
            var fewer = rows
            fewer.remove(at: gone)
            check(rows.indices.allSatisfy { said(rows[$0].macs.lowerBound, table: fewer)?.model == ($0 == gone ? nil : rows[$0]) } && said(rows[gone].macs.lowerBound, table: fewer) == nil && said(8, table: fewer) != nil,
                  "With the row of \(rows[gone].name) taken out its Macs get none, and neither a smaller one's nor a larger one's")
        }
        check(said(32, "Apple M4", .endpoint) == nil && said(0) == nil, "None for a custom endpoint")

        for (chip, slow) in [("Apple M4", "M4"), ("Apple M1", "M1"), ("Apple M12", "M12"), ("Apple M4 Pro", nil), ("Apple M2 Max", nil), ("Apple M5 Ultra", nil), ("Apple processor", nil), ("Apple M", nil), ("Mac", nil), ("Apple M4x", nil), ("", nil)] as [(String, String?)] {
            check(said(32, chip)?.slow == slow && (said(32, chip)?.detail.contains("slow on an ") == true) == (slow != nil), "\"\(chip)\" is \(slow.map { "slow with a large dense model: \($0)" } ?? "not called slow")")
        }
        check(said(16, "Apple M4")?.slow == nil && said(64, "Apple M4")?.slow == nil, "nor is one with a model that is quick on it")

        // Half a year after its month the table ends by itself.
        let end = (year: FirstModel.month.year + (FirstModel.month.month > 6 ? 1 : 0), month: (FirstModel.month.month + 5) % 12 + 1)
        let last = Calendar(identifier: .gregorian).range(of: .day, in: .month, for: day(end.year, end.month, 1))!.count
        check(said(32, now: day(end.year, end.month, last, 23)) != nil && said(32, now: day(end.year, end.month, last).addingTimeInterval(86_400)) == nil && said(8, now: day(end.year + 1, end.month, 1)) == nil,
              "It suggests until \(last).\(end.month).\(end.year), and not a day longer")
        if FirstModel.month == (2026, 12) { check(FirstModel.holds(day(2027, 6, 30, 23)) && !FirstModel.holds(day(2027, 7, 1, 0)), "which for December 2026 is 30 June 2027") }
    }
    private static func said(_ memory: Int, now: Date) -> FirstModel.Said? { said(memory, "Apple M4 Pro", .omlx, now) }
    private static func said(_ memory: Int, table: [FirstModel]) -> FirstModel.Said? { said(memory, "Apple M4 Pro", .omlx, now12, table) }
    private static func fits(_ row: FirstModel) -> Bool { [row.omlx, row.ollama].allSatisfy { $0.size * 1.05 + row.cache <= row.given } }

    // MARK: The words

    @MainActor private static func firstModelWords() {
        let dated = "suggested in " + FirstModel.dated
        let omlx = said(32, "Apple M4")!, ollama = said(32, "Apple M4 Pro", .ollama)!, small = said(16, "Apple M4", .ollama)!, large = said(96)!
        check(omlx.title == "Middle-27B by Example fits this Mac's 32 GB." && omlx.detail == "17.5 GB from Hugging Face · slow on an M4 · " + dated, "The two lines on oMLX: \(omlx.detail)")
        check(ollama.detail == "About 19 GB from ollama.com · " + dated && small.detail == "About 8 GB from ollama.com · for small, clear tasks · " + dated, "On Ollama a size is about right: \(small.detail)")
        check(omlx.sentence == "Middle-27B by Example fits this Mac's 32 GB: 17.5 GB from Hugging Face, slow on an M4, \(dated)." && ollama.sentence.contains(": about 19 GB from ollama.com, "), "The same in a sentence: \(omlx.sentence)")
        check(said(8)!.detail == "As of \(FirstModel.dated). For a model on another computer, choose Custom Endpoint." && said(8)!.sentence == said(8)!.title && said(8)!.words.isEmpty && said(8)!.page == nil,
              "Too little memory has a way out, and nothing to get")

        check(omlx.heading == "Get Middle-27B with oMLX" && omlx.copied == "Jundot/Middle-27B-oQ4e" && omlx.words.contains("\n\nJundot/Middle-27B-oQ4e\n\n") && omlx.words.contains("downloads 17.5 GB from huggingface.co")
              && omlx.words.hasSuffix("The model is Example's, free to use under the MIT licence. This build is by oMLX's maker.") && large.words.hasSuffix("the Apache 2.0 licence. This build is by mlx-community, on Hugging Face."),
              "The alert on oMLX has the name to paste, the size, the licence and whose build it is")
        check(ollama.heading == "Get Middle-27B with Ollama" && ollama.copied == "ollama pull middle:27b" && ollama.words.contains("\n\nollama pull middle:27b\n\n") && ollama.words.contains("downloads about 19 GB from ollama.com") && !ollama.words.contains("This build"),
              "On Ollama it has the line for Terminal")
        var inside = ollama, own = ollama, app = omlx
        inside.program = "/Applications/Ollama.app/Contents/Resources/ollama"
        own.program = "/opt/homebrew/bin/ollama"
        app.app = URL(fileURLWithPath: "/Applications/oMLX.app")
        check(inside.copied == "'/Applications/Ollama.app/Contents/Resources/ollama' pull middle:27b" && inside.words.contains(inside.copied) && own.copied == ollama.copied, "A program that only Ollama's app has is named by its place: \(inside.copied)")
        check(omlx.take == "Copy Name" && app.take == "Copy Name and Open oMLX" && ollama.take == "Copy Command", "The first button says what it does")

        for (memory, engine) in [(8, EngineKind.omlx), (16, .omlx), (32, .omlx), (96, .omlx), (16, .ollama), (32, .ollama), (96, .ollama)] {
            for one in [said(memory, "Apple M4", engine), said(memory, "Apple M4", engine, now12, FirstModel.table)].compactMap({ $0 }) {
                let all = [one.title, one.detail, one.sentence, one.heading, one.words].joined(separator: " ").lowercased()
                check(!["best", "recommend", "smart", "newest", "latest", "will work", "tokens"].contains { all.contains($0) }, "Neither the best nor recommended nor a speed, on \(memory) GB with \(engine.name)")
                if let model = one.model {
                    let size = engine == .omlx ? String(format: "%.1f GB", model.omlx.size) : "bout \(Int(model.ollama.size.rounded())) GB"
                    check([one.title, one.sentence].allSatisfy { $0.contains(model.name) && $0.contains(model.maker) } && [one.detail, one.sentence, one.words].allSatisfy { $0.contains(size) } && [one.detail, one.sentence].allSatisfy { $0.hasSuffix(FirstModel.dated) || $0.hasSuffix(FirstModel.dated + ".") },
                          "Both places have the same name, maker, size and month · \(model.name) on \(engine.name)")
                }
            }
        }
        for engine in EngineKind.allCases {
            var none = Catalog(state: .empty)
            none.engine = engine.name
            let (first, second) = FirstModel.lines(none.need)
            check(first + " " + second == none.need && first.hasSuffix(".") && !second.isEmpty, "Today's sentence in two lines is word for word the same: \(first) | \(second)")
        }
    }

    // MARK: When it shows, and when never

    private static func listed(_ id: String, blocked: Bool = false, remote: String? = nil) -> Model {
        Model(id: id, alias: "", loaded: false, loading: false, favorite: false, limit: blocked ? 32_768 : 262_144, reason: blocked ? "Requires 48K" : "", blocked: blocked, estimated: false, remote: remote)
    }
    /// A window on engines that answer what a check says. What each was asked is in its log.
    @MainActor private static func firstWindow(_ store: Store, _ answers: Shared<[EngineKind: Catalog]>, ollama: Bool = true) -> (PickerState, [EngineKind: EngineLog]) {
        let logs: [EngineKind: EngineLog] = [.omlx: EngineLog(), .ollama: EngineLog(), .splash: EngineLog(), .endpoint: EngineLog()]
        let fakes = Dictionary(uniqueKeysWithValues: EngineKind.allCases.map { kind in
            (kind, FakeEngine(kind: kind, answer: { _ in answers.get()[kind] ?? Catalog(state: .offline) }, log: logs[kind]!) as any Engine)
        })
        var services = inert
        services.ollama = { _ in ollama }
        services.harnesses = { _, _ in nil }
        let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { await $0.catalog(for: $1) }, services: services, engines: { kind, _ in fakes[kind] ?? FakeEngine(kind: kind, answer: { _ in Catalog(state: .offline, engine: kind.name) }) })
        (state.firstModels.memory, state.firstModels.chip, state.firstModels.table) = (32, "Apple M4 Pro", rows)
        state.firstModels.now = { now12 }
        state.firstModels.open = { _ in check(false, "No address is opened without a click") }
        state.firstModels.start = { _ in check(false, "nor an app") }
        return (state, logs)
    }
    /// The window's engine answers, and whatever is asked after that has its answer too.
    @MainActor private static func answered(_ state: PickerState) async {
        await state.refresh()
        for _ in 0 ..< 40 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(40))
    }

    @MainActor private static func firstModelShows(_ temp: URL) async throws {
        let empty = Catalog(state: .empty), root = temp.appendingPathComponent("first-model")
        func store(_ name: String) -> Store { Store(root.appendingPathComponent(name)) }

        let answers = Shared<[EngineKind: Catalog]>([.omlx: empty, .ollama: empty])
        let (state, logs) = firstWindow(store("plain"), answers)
        check(state.firstModel == nil, "Nothing is suggested before the engine has answered")
        state.catalog = empty
        check(state.firstModel == nil, "nor before the other one has")
        await answered(state)
        check(state.firstModel?.model?.name == "Middle-27B", "With no model on either engine it is")
        for _ in 0 ..< 3 { await answered(state) }
        check(logs[.ollama]!.all.count == 1, "The other engine was asked once: \(logs[.ollama]!.all)")
        for one in [Catalog.State.checking, .offline, .timeout, .auth, .loading, .invalid] {
            state.catalog = Catalog(state: one)
            check(state.firstModel == nil, "Nothing while the engine is \(one)")
        }
        state.catalog = Catalog(state: .ready, models: [listed("small-4B", blocked: true)])
        check(state.firstModel == nil && !state.catalog.need.isEmpty, "Nor where all models are too small: that person has models")
        answers.set([.omlx: Catalog(state: .ready, models: [listed("mine")]), .ollama: empty])
        await answered(state)
        check(state.firstModel == nil, "Once a model is there the line has gone")

        // On Ollama a model in the cloud is a model.
        let (cloud, _) = firstWindow(store("cloud"), Shared([.omlx: Catalog(state: .ready, models: [listed("far:cloud", remote: "ollama.com")]), .ollama: empty]))
        await answered(cloud)
        check(cloud.firstModel == nil, "One in the cloud alone is a list with a model in it")

        // The other engine.
        for (what, there, answer, shows) in [("lists a model", true, Catalog(state: .ready, models: [listed("theirs")]), false),
                                             ("lists one in the cloud alone", true, Catalog(state: .ready, models: [listed("far:cloud", remote: "ollama.com")]), true),
                                             ("lists one that is too small", true, Catalog(state: .ready, models: [listed("small-4B", blocked: true)]), false),
                                             ("is stopped", true, Catalog(state: .offline), true), ("doesn't answer in time", true, Catalog(state: .timeout), true),
                                             ("wants another key", true, Catalog(state: .auth), false), ("isn't on this Mac", false, Catalog(state: .ready, models: [listed("theirs")]), true)] {
            let (one, log) = firstWindow(store("other-" + UUID().uuidString), Shared([.omlx: empty, .ollama: answer]), ollama: there)
            await answered(one)
            check((one.firstModel != nil) == shows && (there || log[.ollama]!.all.isEmpty), "Where the other engine \(what), \(shows ? "one" : "none") is suggested")
        }
        // One that starts just now is asked again, and until it has said there is nothing.
        let later = Shared<[EngineKind: Catalog]>([.omlx: empty, .ollama: Catalog(state: .loading)])
        let (waits, waited) = firstWindow(store("starts"), later)
        await answered(waits)
        check(waits.firstModel == nil && waited[.ollama]!.all.count == 1, "While the other one starts, nothing is suggested")
        later.set([.omlx: empty, .ollama: empty])
        await answered(waits)
        check(waits.firstModel != nil, "and once it lists none, it is")

        // From the other side: the window on Ollama, oMLX with a model and without.
        for (list, shows) in [(empty, true), (Catalog(state: .ready, models: [listed("theirs")]), false)] {
            let kept = store("ollama-\(shows)")
            try kept.setEngine(.ollama)
            let (one, _) = firstWindow(kept, Shared([.omlx: list, .ollama: empty]))
            one.reload()
            await answered(one)
            check(one.engine.kind == .ollama && (one.firstModel != nil) == shows && (!shows || one.firstModel?.copied == "ollama pull middle:27b"), "On Ollama it is the same the other way round: \(shows)")
        }
        let own = store("endpoint")
        try own.setEngine(.endpoint)
        try own.saveEndpoint(EndpointSettings(url: "http://127.0.0.1:8080", preset: .generic, wires: ["chat"]))
        let (endpoint, _) = firstWindow(own, Shared([.endpoint: empty, .omlx: empty, .ollama: empty]))
        endpoint.reload()
        await answered(endpoint)
        check(endpoint.engine.kind == .endpoint && endpoint.catalog.state == .empty && endpoint.firstModel == nil, "A custom endpoint gets none")

        let splashed = store("splash")
        try splashed.setEngine(.splash)
        let (splash, _) = firstWindow(splashed, Shared([.splash: empty, .omlx: empty, .ollama: empty]))
        splash.reload()
        await answered(splash)
        check(splash.engine.kind == .splash && splash.catalog.state == .empty && splash.firstModel == nil && ProjectWord.of(splash).act == .source, "Splash has its own suggestions, behind Get a Model…")

        // An engine that has stopped since still has what it listed.
        let both = Shared<[EngineKind: Catalog]>([.omlx: Catalog(state: .ready, models: [listed("theirs")]), .ollama: empty]), moved = store("stopped-since")
        let (stopped, asked) = firstWindow(moved, both)
        await answered(stopped)
        both.set([.omlx: Catalog(state: .offline), .ollama: empty])
        await answered(stopped)
        try moved.setEngine(.ollama)
        stopped.reload()
        await answered(stopped)
        check(stopped.engine.kind == .ollama && stopped.catalog.state == .empty && stopped.firstModel == nil, "Models of an engine that has stopped since are still there: \(asked[.omlx]!.all.count) looks")

        // Never again once a model was chosen, wherever that was.
        for kind in EngineKind.allCases {
            let kept = store("had-" + kind.rawValue)
            check(!kept.hadModel, "A new settings folder never had a model")
            try kept.assign("/tmp/elsewhere", model: "once-here", engine: kind)
            let (one, _) = firstWindow(kept, Shared([.omlx: empty, .ollama: empty]))
            await answered(one)
            check(kept.hadModel && one.firstModel == nil, "One project's model on \(kind.name) is enough for none to be suggested again")
        }
        let config = store("had-config")
        try fm.createDirectory(at: config.dir, withIntermediateDirectories: true)
        try Data("MODEL=\"from-the-menu\"\n".utf8).write(to: config.dir.appendingPathComponent("config"))
        let torn = store("had-torn")
        try fm.createDirectory(at: torn.dir, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: torn.dir.appendingPathComponent(Store.models(.omlx)))
        for (kept, why) in [(config, "the Terminal menu's model"), (torn, "a file that can't be read")] {
            let (one, _) = firstWindow(kept, Shared([.omlx: empty, .ollama: empty]))
            await answered(one)
            check(one.firstModel == nil, "So is \(why)")
        }

        // Without a row, and once the table is too old, the words are today's.
        let (plain, _) = firstWindow(store("today"), Shared([.omlx: empty, .ollama: empty]))
        await answered(plain)
        let today = "oMLX lists no chat model. Download one in oMLX. Claude Code needs one with a context window of 48K or more."
        check(plain.firstModel != nil && plain.catalog.need == today, "The panel and Choose Model say what they said: \(plain.catalog.need)")
        plain.firstModels.now = { day(2099, 1, 1) }
        check(plain.firstModel == nil, "An old app is silent")
        plain.firstModels.now = { now12 }
        plain.firstModels.table = Array(rows.dropFirst())
        plain.firstModels.memory = 16
        check(plain.firstModel == nil && plain.catalog.need == today, "and a Mac of 16 GB without a row reads that there is no model and what to do, and of none that won't fit")
        plain.firstModels.memory = 8
        check(plain.firstModel?.model == nil && plain.firstModel != nil, "A Mac with too little memory has its own words")
        plain.getFirstModel()
        check(plain.firstModels.asked == nil, "and nothing to get")
    }

    // MARK: Nobody is asked

    /// Real engines in front of servers that list nothing: what each hears is what it hears without all this.
    @MainActor private static func firstModelAsksNobody(_ temp: URL) async throws {
        let omlx = try StubServer(), ollama = try StubServer()
        defer { omlx.stop(); ollama.stop() }
        omlx.answers.withLock { $0 = ["GET /health": (200, #"{"status":"healthy","default_model":""}"#), "GET /v1/models/status": (200, #"{"models":[]}"#)] }
        ollama.answers.withLock { $0 = ["GET /api/tags": (200, #"{"models":[]}"#), "GET /api/ps": (200, #"{"models":[]}"#), "GET /api/version": (200, #"{"version":"0.40.26"}"#)] }
        var settings = LocalSettings()
        settings.port = omlx.port
        settings.token = "made-up-key"
        let local = settings, there = OllamaEngine(base: URL(string: "http://127.0.0.1:\(ollama.port)")!, helper: "/nowhere", folder: temp)
        var services = inert
        services.ollama = { _ in true }
        services.harnesses = { _, _ in nil }
        let store = Store(temp.appendingPathComponent("first-model/asks"))
        let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] },
                                fetch: { engine, tool in engine.kind == .omlx ? await Catalog.fetch(tool, settings: local) : await engine.catalog(for: tool) },
                                services: services, engines: { kind, _ in kind == .ollama ? there as any Engine : OMLXEngine(cli: "/Applications/oMLX.app/Contents/MacOS/omlx-cli") })
        let opened = Shared<[String]>([])
        let board = NSPasteboard(name: .init("shellstar-first-model-\(getpid())"))
        defer { board.releaseGlobally() }
        (state.firstModels.memory, state.firstModels.chip, state.firstModels.table, state.firstModels.board) = (32, "Apple M4", rows, board)
        state.firstModels.now = { now12 }
        state.firstModels.open = { (url: URL) in opened.set(opened.get() + [url.absoluteString]) }
        state.firstModels.start = { (url: URL) in opened.set(opened.get() + [url.path]) }
        for _ in 0 ..< 4 { await answered(state) }
        for _ in 0 ..< 100 where state.firstModel == nil { try await Task.sleep(for: .milliseconds(50)) }
        check(state.firstModel?.slow == "M4", "Two real servers that list nothing: one is suggested")
        let heard = Set((omlx.asked.withLock { $0 } + ollama.asked.withLock { $0 }).map { String($0.split(separator: "|")[0]).trimmingCharacters(in: .whitespaces) })
        check(heard.isSubset(of: ["GET /health", "GET /v1/models/status", "GET /api/tags", "GET /api/ps", "GET /api/version"]) && ollama.asked.withLock { $0.count { $0.contains("/api/tags") } } == 1,
              "The servers hear what they hear without it, and the other one once: \(heard.sorted())")
        check(opened.get().isEmpty && board.string(forType: .string) == nil, "Without a click nothing is opened and nothing copied")

        // The clicks, one after another.
        state.getFirstModel()
        let before = omlx.asked.withLock { $0.count } + ollama.asked.withLock { $0.count }
        guard var asked = state.firstModels.asked else { return check(false, "Get It… asks") }
        check(opened.get().isEmpty && asked.copied == "Jundot/Middle-27B-oQ4e", "Get It… only says how")
        asked.app = URL(fileURLWithPath: "/Applications/oMLX.app")
        state.copyFirstModel(asked)
        check(board.string(forType: .string) == "Jundot/Middle-27B-oQ4e" && board.pasteboardItems?.count == 1 && opened.get() == ["/Applications/oMLX.app"], "The first button copies the name, alone and whole, and opens oMLX")
        asked = said(32, "Apple M4", .ollama)!
        state.copyFirstModel(asked)
        check(board.string(forType: .string) == "ollama pull middle:27b" && opened.get().count == 1, "On Ollama it copies the line and opens nothing")
        check(before == omlx.asked.withLock { $0.count } + ollama.asked.withLock { $0.count } && ![board.string(forType: .string) ?? "", asked.words, asked.page?.absoluteString ?? ""].contains { $0.contains("made-up-key") },
              "No click asks a server for anything, and the engine's key is in none of it")

        // The sources: this piece has no way to the internet, and nothing in the app has an engine download a model.
        let sources = try fm.contentsOfDirectory(at: URL(fileURLWithPath: "Sources"), includingPropertiesForKeys: nil).filter { $0.pathExtension == "swift" }
        // The benchmark's own sources name them to refuse them.
        let app = sources.filter { !$0.lastPathComponent.hasPrefix("Bench") }
        let own = try String(contentsOf: URL(fileURLWithPath: "Sources/FirstModel.swift"), encoding: .utf8)
        check(!["URLSession", "URLRequest", "ServerLink", "NWConnection", "Process()", "contentsOf:"].contains { own.contains($0) }, "FirstModel.swift asks no server and starts no program")
        check(!["env[", "environment", "getenv"].contains { own.contains($0) }, "and goes by the Mac itself: no variable names another")
        // As a part of a model's name the registry stands in OllamaEngine.swift, never as an address.
        let pulls = try app.filter { let text = try String(contentsOf: $0, encoding: .utf8); return ["/api/pull", "hf/download", "huggingface.co/api", "://registry.ollama.ai"].contains { text.contains($0) } }.map(\.lastPathComponent)
        check(app.count > 100 && pulls.isEmpty, "No source of the app has an engine download a model, or asks where models are kept: \(pulls)")
    }
}

// MARK: The window without a project

extension Tests {
    /// Every element of a window as VoiceOver has it: what it is called, and how it is pressed.
    @MainActor private static func spoken(_ window: NSWindow) -> [(node: FirstModelAccessibility, words: String)] {
        func walk(_ object: NSObject, _ depth: Int = 0) -> [(node: FirstModelAccessibility, words: String)] {
            guard depth < 60 else { return [] }
            let node = unsafeBitCast(object, to: FirstModelAccessibility.self)
            func says(_ selector: Selector) -> Bool { object.responds(to: selector) }
            let children = says(#selector(FirstModelAccessibility.accessibilityChildren)) ? (node.accessibilityChildren?() ?? []).compactMap { $0 as? NSObject } : []
            let label = says(#selector(FirstModelAccessibility.accessibilityLabel)) ? node.accessibilityLabel?() ?? "" : ""
            let value = says(#selector(FirstModelAccessibility.accessibilityValue)) ? node.accessibilityValue?() as? String ?? "" : ""
            return [(node, (label.isEmpty ? value : label).replacingOccurrences(of: "\u{A0}", with: " "))] + children.flatMap { walk($0, depth + 1) }
        }
        window.contentView?.layoutSubtreeIfNeeded()
        return walk(window)
    }
    @MainActor private static func listening<Result: Sendable>(_ work: @MainActor () async throws -> Result) async rethrows -> Result {
        func asked(_ on: Bool) { _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: on), with: "AXEnhancedUserInterface") }
        asked(true)
        defer { asked(false) }
        return try await work()
    }
    @MainActor private static func window(_ root: some View, _ size: CGSize = CGSize(width: 760, height: 1000)) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: root)
        return window
    }
    private static func soon(_ done: @MainActor () -> Bool) async -> Bool {
        for _ in 0 ..< 200 {
            if await done() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return await done()
    }

    @MainActor static func firstModelPage(_ temp: URL) async throws {
        let empty = Catalog(state: .empty), root = temp.appendingPathComponent("first-model")
        let answers = Shared<[EngineKind: Catalog]>([.omlx: empty, .ollama: empty])
        let (state, _) = firstWindow(Store(root.appendingPathComponent("page-welcome")), answers)
        let page = window(ProjectDetail(state: state))
        defer { page.close() }
        try await listening {
            @MainActor func words() -> [String] { spoken(page).map(\.words) }
            @MainActor func has(_ text: String) -> Bool { words().contains { $0.contains(text) } }
            await answered(state)
            let said = state.firstModel!
            let line = "oMLX has no model yet. " + said.sentence
            check(await soon { has(line) && has("Get Middle-27B") }, "The page without a project has the suggestion, and a button that says what it gets: \(words().filter { !$0.isEmpty })")
            check(words().contains { $0.contains(line) }, "It is one element for VoiceOver")
            check(!has("lists no chat model"), "and today's sentence isn't there beside it")
            check(said.title.keptGB == "Middle-27B by Example fits this Mac's 32\u{A0}GB." && said.detail.keptGB.hasPrefix("17.5\u{A0}GB from"), "No line ends between a number and its GB")
            let button = spoken(page).first { $0.words == "Get Middle-27B" }
            let pressed = button?.node.accessibilityPerformPress?() ?? false
            check(await soon { state.firstModels.asked != nil }, "The button asks how to get it: pressed \(pressed)")
            check(state.firstModels.asked?.words.contains(said.copied) == true, "with the name in the words")
            state.firstModels.asked = nil

            // A Mac without a row, one with too little memory, and an app whose table is too old.
            state.firstModels.table = Array(rows.prefix(1))
            state.weighFirstModel()
            state.catalog = Catalog(state: .checking)
            state.catalog = empty
            let need = state.catalog.need
            check(await soon { has(need) } && !has("Middle-27B") && !has("Get "), "Without a row for this Mac the page has today's sentence, whole: \(words().filter { $0.contains("model") })")
            state.firstModels.table = rows
            state.firstModels.memory = 8
            state.catalog = Catalog(state: .checking)
            state.catalog = empty
            check(await soon { has("8 GB of memory is too little") && has("choose Custom Endpoint") } && !words().contains { $0.hasPrefix("Get ") }, "With too little memory it says so, without a button")
            // A model is there: the line has gone.
            state.firstModels.memory = 32
            answers.set([.omlx: Catalog(state: .ready, models: [listed("mine")]), .ollama: empty])
            await answered(state)
            check(await soon { !has("fits this Mac") } && !has("Get ") && state.catalog.state == .ready, "Once the engine lists one the suggestion has gone")
        }
    }

    /// The line under a project's field says the same, for somebody who opened a folder first.
    @MainActor static func firstModelProject(_ temp: URL) async throws {
        let empty = Catalog(state: .empty), folder = temp.appendingPathComponent("first-model/project/shop")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let (state, _) = firstWindow(Store(temp.appendingPathComponent("first-model/page-project")), Shared([.omlx: empty, .ollama: empty]))
        state.projects = [Project(path: folder.path)]
        state.path = folder.path
        await answered(state)
        let said = state.firstModel!, word = ProjectWord.of(state)
        check(word.text == "oMLX has no model yet." && word.rest == "Middle-27B by Example fits this Mac's 32 GB: 17.5 GB from Hugging Face, suggested in \(FirstModel.dated)." && word.rest == said.sentence,
              "Under a project's field it stands in one sentence: \(word.text) \(word.rest)")
        check(word.button == "Get It…" && word.act == .firstModel && word.spoken == "Get Middle-27B" && word.tone == .warning, "with the same button, in the place for what is wrong")
        state.act(on: word) {}
        check(state.firstModels.asked?.model == said.model, "which says how to get it")
        state.firstModels.asked = nil
        state.firstModels.memory = 8
        let little = ProjectWord.of(state)
        check(little.text == word.text && little.rest == "8 GB of memory is too little for a model that does well in a harness." && little.act == .source, "Too little memory: the way to every other model stays")
        state.firstModels.table = []
        state.firstModels.memory = 32
        let today = ProjectWord.of(state)
        check(today.text == state.catalog.need && today.rest.isEmpty && today.act == .source && today.button == "Get a Model…", "Without a row for this Mac it says what it says today: \(today.text)")
        state.firstModels.table = rows
        let line = window(ProjectWordView(state: state, word: word) {}.frame(width: 420), CGSize(width: 420, height: 200))
        defer { line.close() }
        try await listening {
            check(await soon { spoken(line).contains { $0.words == "Get Middle-27B" } && spoken(line).contains { $0.words == word.text + " " + word.rest } }, "It is read whole, in one element beside its button: \(spoken(line).map(\.words).filter { !$0.isEmpty })")
        }
    }

    /// The page without a project and a project's page with no model yet, on Macs of every size: SHELLSTAR_RENDER_ONLY=firstmodel draws these alone.
    static func renderFirstModel(_ store: Store, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let empty = Catalog(state: .empty), folder = store.dir.appendingPathComponent("coffee-store")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, memory, chip, engine) in [("16", 16, "Apple M4", EngineKind.omlx), ("32", 32, "Apple M4 Pro", .omlx), ("32-M4", 32, "Apple M4", .omlx), ("64", 64, "Apple M4 Max", .omlx), ("8", 8, "Apple M2", .omlx),
                                             ("16-Ollama", 16, "Apple M4", .ollama), ("96", 96, "Apple M5 Ultra", .omlx), ("None", 16, "Apple M4", .omlx)] {
            let own = Store(store.dir.appendingPathComponent("\(suffix)-\(name)"))
            if engine == .ollama { try own.setEngine(.ollama) }
            let (state, _) = firstWindow(own, Shared([.omlx: empty, .ollama: empty]))
            (state.firstModels.memory, state.firstModels.chip, state.firstModels.table) = (memory, chip, FirstModel.table.filter { name != "None" || !$0.macs.contains(memory) })
            state.reload()
            Task { await state.refresh() }
            func wait() { let end = Date(timeIntervalSinceNow: 5); while Date() < end, state.catalog.state != .empty || state.firstModels.bare == nil { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.03)) } }
            wait()
            let sizes = [("", LauncherLayout.standard), ("-Small", LauncherLayout.minimum)]
            for (compact, size) in sizes where compact.isEmpty || ["16", "32-M4", "8", "None"].contains(name) {
                try render(AnyView(PickerView(state: state)), "Welcome-\(suffix)-NoModel-\(name)\(compact)", size)
            }
            state.projects = [Project(path: folder.path)]
            state.path = folder.path
            for (compact, size) in sizes where compact.isEmpty || ["16", "16-Ollama", "8"].contains(name) {
                try render(AnyView(PickerView(state: state)), "Page-NoModel-\(name)\(compact)-\(suffix)", size)
            }
        }
    }
}

// MARK: Before a release

extension Tests {
    /// `Tests/first-model.sh` against a server of this Mac's: it reads every row, and says which one is off. The run of the checks never starts
    /// it on the real ones.
    static func firstModelScript(_ temp: URL) async throws {
        let server = try StubServer()
        defer { server.stop() }
        func run(_ words: [String]) async throws -> (code: Int32, said: String) {
            try await Task.detached {
                let process = Process(), output = Pipe()
                process.executableURL = URL(fileURLWithPath: "/bin/bash")
                process.arguments = ["Tests/first-model.sh"] + words
                process.environment = ["PATH": "/usr/bin:/bin", "FIRST_MODEL_HUB": "http://127.0.0.1:\(server.port)", "FIRST_MODEL_REGISTRY": "http://127.0.0.1:\(server.port)", "no_proxy": "*"]
                process.standardOutput = output
                process.standardError = output
                try process.run()
                let said = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                return (process.terminationStatus, said)
            }.value
        }
        let rows = try await run(["--rows"])
        check(rows.code == 0 && rows.said == FirstModel.table.map { "\($0.name)\t\($0.omlx.name)\t\($0.ollama.name)\n" }.joined() && server.asked.withLock { $0.isEmpty }, "first-model.sh reads every row of the table, and asks nobody for that: \(rows.said)")
        for file in ["Tests/run.sh", "Tests/parallel.py", "Tests/suite.sh", "build-app.sh"] {
            let text = try String(contentsOf: URL(fileURLWithPath: file), encoding: .utf8)
            check(!text.contains("first-model.sh"), "\(file) doesn't start it")
        }

        let file = temp.appendingPathComponent("first-model-row.swift")
        func table() throws {
            try Data("""
                static let month = (year: 2026, month: 12)
                    FirstModel(16 ..< 32, "Small 9B", by: "Acme", omlx: Build("Jundot/Small", 8.1), ollama: Build("small:9b", 7.7, mac: "9b-mlx"), cache: 1.4, given: 12.7, note: "x"),
                """.utf8).write(to: file)
        }
        func hub(_ size: Int = 8_100_000_000, licence: String = "apache-2.0", gated: String = "false") -> String {
            #"{"id":"Jundot/Small","gated":\#(gated),"private":false,"cardData":{"license":"\#(licence)","base_model":"acme/small"},"siblings":[{"size":\#(size)},{"rfilename":"x"}]}"#
        }
        func manifest(_ size: Int) -> String { #"{"layers":[{"mediaType":"application/vnd.ollama.image.tensor","digest":"sha256:a","size":\#(size)},{"mediaType":"application/vnd.ollama.image.license","digest":"sha256:b","size":10}]}"# }
        let good: [String: (Int, String)] = [
            "GET /api/models/Jundot/Small?blobs=true": (200, hub()), "GET /api/models/acme/small": (200, #"{"id":"acme/small","cardData":{"license":"apache-2.0"}}"#),
            "GET /v2/library/small/manifests/9b": (200, manifest(1)), "GET /v2/library/small/manifests/9b-mlx": (200, manifest(7_710_000_000)),
            "GET /v2/library/small/blobs/sha256:b": (200, "Apache License\nVersion 2.0, January 2004"),
        ]
        func tries(_ change: [String: (Int, String)] = [:]) async throws -> (code: Int32, said: String) {
            server.answers.withLock { $0 = good.merging(change) { $1 } }
            return try await run([file.path])
        }
        try table()
        let holds = try await tries()
        check(holds.code == 0 && holds.said.contains("1 rows, all hold") && !holds.said.contains("OFF"), "A row that holds passes: \(holds.said)")
        check(!server.asked.withLock { $0 }.contains { $0.contains("sha256:a") || $0.contains("resolve") }, "and no part of a model is asked for")
        for (what, change) in [("a size that moved", ["GET /api/models/Jundot/Small?blobs=true": (200, hub(8_700_000_000))]), ("another licence", ["GET /api/models/Jundot/Small?blobs=true": (200, hub(licence: "other"))]),
                               ("a sign-in", ["GET /api/models/Jundot/Small?blobs=true": (200, hub(gated: #""manual""#))]), ("a build that has gone", ["GET /api/models/Jundot/Small?blobs=true": (404, "{}")]),
                               ("another licence of the model itself", ["GET /api/models/acme/small": (200, #"{"id":"acme/small","cardData":{"license":"other"}}"#)]),
                               ("a tag that has gone", ["GET /v2/library/small/manifests/9b": (404, "{}")]), ("another size at Ollama", ["GET /v2/library/small/manifests/9b-mlx": (200, manifest(8_400_000_000))]),
                               ("another licence at Ollama", ["GET /v2/library/small/blobs/sha256:b": (200, "Community licence")])] as [(String, [String: (Int, String)])] {
            let one = try await tries(change)
            check(one.code == 1 && one.said.contains("OFF"), "It finds \(what): \(one.said.split(separator: "\n").first { $0.hasPrefix("OFF") } ?? "nothing")")
        }
    }
}

/// What the checks ask of an element of the accessibility tree that SwiftUI builds.
@objc private protocol FirstModelAccessibility {
    @objc optional func accessibilityChildren() -> [Any]?
    @objc optional func accessibilityLabel() -> String?
    @objc optional func accessibilityValue() -> Any?
    @objc optional func accessibilityPerformPress() -> Bool
}
