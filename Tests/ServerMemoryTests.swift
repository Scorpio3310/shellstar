import AppKit
import Foundation
import SwiftUI
import Synchronization

// What a model server takes of the Mac's memory, measured from outside, on stand-ins that this program starts itself: each
// maps a file as llama.cpp maps a model's weights, writes memory as a context does, listens at a port and may start a
// program of its own. Part of SHELLSTAR_TEST_ONLY=engines; SHELLSTAR_RENDER_ONLY=server draws the bar with its figures.
extension Tests {
    /// The stand-in: "port address file megabytes", then, in the same words, what its child has. It ends with its input.
    static func modelServer(_ words: String) -> Never {
        let part = words.split(separator: "|").map { $0.split(separator: " ").map(String.init) }, own = part[0]
        let port = Int(own[0]) ?? 0, size = (Int(own[3]) ?? 0) << 20
        let file = open(own[2], O_RDONLY)
        var info = stat()
        if file >= 0, fstat(file, &info) == 0, info.st_size > 0, let map = mmap(nil, Int(info.st_size), PROT_READ, MAP_SHARED, file, 0), map != MAP_FAILED {
            var sum: UInt8 = 0
            for at in stride(from: 0, to: Int(info.st_size), by: Int(getpagesize())) { sum &+= map.load(fromByteOffset: at, as: UInt8.self) }
            if sum == 255 { usleep(1) }
        }
        if size > 0, let memory = malloc(size) { memset(memory, 7, size) }
        if port > 0 {
            let six = own[1].contains(":"), socket = Darwin.socket(six ? AF_INET6 : AF_INET, SOCK_STREAM, 0)
            var yes: Int32 = 1
            setsockopt(socket, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
            var bound: Int32 = -1
            if six {
                var address = sockaddr_in6()
                address.sin6_family = sa_family_t(AF_INET6)
                address.sin6_port = in_port_t(UInt16(port).bigEndian)
                inet_pton(AF_INET6, own[1], &address.sin6_addr)
                bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) } }
            } else {
                var address = sockaddr_in()
                address.sin_family = sa_family_t(AF_INET)
                address.sin_port = in_port_t(UInt16(port).bigEndian)
                inet_pton(AF_INET, own[1], &address.sin_addr)
                bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            }
            guard bound == 0, listen(socket, 4) == 0 else { print("taken"); exit(1) }
        }
        var child: Process?
        if part.count > 1 {
            let process = Process(), said = Pipe()
            process.executableURL = URL(fileURLWithPath: ProcessTree.executable(of: getpid()) ?? CommandLine.arguments[0])
            process.environment = ["SHELLSTAR_TEST_STANDIN": "server", "SHELLSTAR_TEST_THEN": part[1].joined(separator: " ")]
            process.standardInput = FileHandle.standardInput
            process.standardOutput = said
            try? process.run()
            _ = said.fileHandleForReading.availableData
            child = process
        }
        print("ready")
        fflush(stdout)
        while readLine() != nil {}
        child?.terminate()
        exit(0)
    }
    /// A stand-in that runs, until `stop`.
    private final class ModelServer {
        let process = Process(), input = Pipe(), ready: Bool
        init(_ words: String) throws {
            let output = Pipe()
            process.executableURL = URL(fileURLWithPath: ProcessTree.executable(of: getpid()) ?? CommandLine.arguments[0])
            process.environment = ["SHELLSTAR_TEST_STANDIN": "server", "SHELLSTAR_TEST_THEN": words]
            process.standardInput = input
            process.standardOutput = output
            try process.run()
            ready = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self).contains("ready")
        }
        func stop() {
            try? input.fileHandleForWriting.close()
            process.waitUntilExit()
        }
        /// Resident memory by `ps`, of it and what it started, in bytes.
        func resident() -> Int {
            let pids = ServerMeter.family(of: ProcessTree.entry(process.processIdentifier)!, in: ProcessTree.table()).map { String($0.pid) }
            let ps = Process(), output = Pipe()
            ps.executableURL = URL(fileURLWithPath: "/bin/ps")
            ps.arguments = ["-o", "rss=", "-p", pids.joined(separator: ",")]
            ps.standardOutput = output
            try? ps.run()
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            ps.waitUntilExit()
            return text.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }.reduce(0, +) << 10
        }
    }
    private static func freePort() throws -> Int {
        let stub = try StubServer()
        defer { stub.stop() }
        return stub.port
    }

    @MainActor static func serverMemory(_ temp: URL) async throws {
        try await serverMeasured(temp)
        try await serverChosen()
        serverFigures()
        try await serverInWindow(temp)
        serverReads()
    }

    /// The figure against what `ps` says, and what becomes of it when the server does something.
    private static func serverMeasured(_ temp: URL) async throws {
        let mb = 1 << 20
        func near(_ a: Int?, _ b: Int) -> Bool { a.map { abs($0 - b) < b / 12 } ?? false }
        func said(_ a: Int?) -> String { a.map { "\($0 / mb) MB" } ?? "-" }
        let weights = temp.appendingPathComponent("weights.gguf")
        try Data(count: 200 * mb).write(to: weights)
        let port = try freePort(), meter = ServerMeter()
        // Its own memory, and a file that it has mapped: the footprint has the first alone.
        let one = try ModelServer("\(port) 127.0.0.1 \(weights.path) 150")
        check(one.ready, "The stand-in listens")
        let took = await meter.memory(port: port, host: "127.0.0.1"), pid = one.process.processIdentifier, system = one.resident()
        let footprint = Int(ServerMeter.usage(pid)?.footprint ?? 0), mapped = ServerMeter.mapped(pid).values.reduce(0, +)
        check(near(took, system) && footprint < 190 * mb && mapped >= 200 * mb,
              "A server takes what it wrote and the weights it mapped, as ps has it: \(said(took)), ps \(said(system)), its footprint alone \(said(footprint))")
        for _ in 0 ..< 3 { _ = await meter.memory(port: port, host: "127.0.0.1") }
        let (searches, walks) = await (meter.searches, meter.walks)
        check(searches == 1 && walks == 1, "Looked at again, neither every program's sockets nor every page is read: \(searches), \(walks)")
        let local = await ServerMeter().memory(port: port, host: "localhost"), other = await ServerMeter().memory(port: port + 1, host: "127.0.0.1")
        check(near(local, system) && other == nil, "By the name localhost it is the same, and a port where nobody listens has no figure")
        let heavy = await ServerMeter().memory(port: port, host: "127.0.0.1", weights: 4 << 30), light = await ServerMeter().memory(port: port, host: "127.0.0.1", least: 1 << 30)
        check(heavy == nil && light == nil, "A program that takes less than its models weigh, or hardly anything, isn't where they are: no figure")

        // It goes, and another takes its port, with a model in a program of its own that maps the same file.
        one.stop()
        let gone = await meter.memory(port: port, host: "127.0.0.1")
        check(gone == nil, "A server that has gone takes nothing at once: \(said(gone))")
        let two = try ModelServer("\(port) 0.0.0.0 \(weights.path) 40|0 - \(weights.path) 180")
        defer { two.stop() }
        var next: Int?
        for _ in 0 ..< 60 where next == nil {
            next = await meter.memory(port: port, host: "127.0.0.1")
            if next == nil { try await Task.sleep(for: .milliseconds(100)) }
        }
        // ps has the file with each program that holds its pages at this moment. On a busy Mac that can be one of the two alone.
        let both = two.resident(), once = both > 500 * mb ? both - 200 * mb : both
        check(two.ready && near(next, once), "The next one at the port has a figure of its own, its child's memory in it and the file both have mapped once: \(said(next)), ps for the two \(said(both))")

        // A second server beside it.
        let second = try freePort(), three = try ModelServer("\(second) ::1 - 170")
        defer { three.stop() }
        let beside = await ServerMeter().memory(port: second, host: "::1"), still = await meter.memory(port: port, host: "127.0.0.1")
        check(near(beside, three.resident()) && near(still, once), "Two servers have a figure each: \(said(beside)) and \(said(still))")
        check(await ServerMeter().memory(port: second, host: "127.0.0.1") == nil, "One that listens on IPv6 alone isn't the one at 127.0.0.1")

        // launchd belongs to the system.
        let system1 = ProcessEntry(pid: 1, parent: 0, group: 1)
        check(ServerMeter.usage(1) == nil && ServerMeter.listening(system1, 80, "localhost").isEmpty && ServerMeter.mapped(1).isEmpty,
              "A program of another account can't be read, and has no figure")
    }

    /// Which program stands for a port, and when its pages are counted anew.
    private static func serverChosen() async throws {
        func entry(_ pid: pid_t, _ parent: pid_t) -> ProcessEntry { ProcessEntry(pid: pid, parent: parent, group: pid) }
        let main = entry(501, 1), worker = entry(502, 501), twin = entry(503, 501), other = entry(700, 1), table = [main, worker, twin, other]
        func listens(_ entry: ProcessEntry, _ own: Bool = true) -> ServerMeter.Listener { .init(entry: entry, own: own) }
        check(ServerMeter.first([listens(worker), listens(main), listens(twin)], in: table) == main, "Workers with the server's socket stand for the program that started them")
        check(ServerMeter.first([listens(other, false), listens(main)], in: table) == main, "Of two at one port the one bound to the address itself answers")
        check(ServerMeter.first([listens(other), listens(main)], in: table) == nil && ServerMeter.first([], in: table) == nil, "Two strangers that could both answer: none is guessed")
        check(ServerMeter.family(of: main, in: table) == [main, worker, twin], "What a server started is a part of it, and what it didn't isn't")
        let now = ContinuousClock.now, before = ServerMeter.Reading(mapped: [:], resident: 8 << 30, at: now)
        func again(_ seconds: Int, _ resident: UInt64) -> Bool { ServerMeter.moved(before, resident, now + .seconds(seconds)) }
        check(!again(5, 12 << 30) && !again(20, 8 << 30) && again(11, 9 << 30) && again(11, 7 << 30) && again(61, 8 << 30),
              "Its mapped files are looked through again once its memory changed much, never more often than every ten seconds")

        func endpoint(_ url: String, _ confirmed: String = "") -> EndpointEngine {
            EndpointEngine(settings: EndpointSettings(url: url, confirmed: confirmed), key: "", helper: "", live: EndpointLive())
        }
        let far = endpoint("http://studio.lan:8080", "http://studio.lan:8080"), near = endpoint("127.0.0.1:8080/v1"), six = endpoint("http://[::1]:8080")
        let ollama = OllamaEngine(base: URL(string: "http://localhost:11434")!, helper: "", folder: URL(fileURLWithPath: "/"))
        check(near.listens?.port == 8080 && near.listens?.host == "127.0.0.1" && six.listens?.host.contains("::1") == true && ollama.listens?.host == "localhost"
              && far.listens == nil && OMLXEngine(cli: "/nowhere").listens == nil, "A server on another computer is never looked for here, and oMLX says its own figures")
    }

    /// What the bar and the lists say.
    private static func serverFigures() {
        let gigabyte = 1 << 30
        func model(_ id: String, loaded: Bool = true, size: Int? = nil, footprint: Int? = nil, outside: Int? = nil) -> Model {
            Model(id: id, alias: "", loaded: loaded, loading: false, favorite: false, limit: 65536, reason: "", blocked: false, estimated: false,
                  size: size, footprint: footprint, outside: outside)
        }
        func bar(_ catalog: Catalog, _ server: Int? = nil, launched: String = "a") -> StatusItem? {
            StatusItem.line(launched: launched, facts: nil, catalog: catalog, server: server).first { $0.kind == .modelMemory }
        }
        let endpoint = Catalog(state: .ready, models: [model("a", size: 493 << 20)], engine: EngineKind.endpoint.name)
        let measured = bar(endpoint, 7_800_000_000)
        check(measured?.said == "Server 7.3 GB" && measured?.help == "Memory the server takes on this Mac with all it has loaded, contexts too. This model's weights are 493 MB of it",
              "An endpoint's figure is its server's, and is called so: \(measured?.said ?? "-"), \(measured?.help ?? "-")")
        check(bar(endpoint)?.said == "Model 493 MB", "Without one the weights stand as before, for a server on another computer too")
        let plain = Catalog(state: .ready, models: [model("a", loaded: false)], engine: EngineKind.endpoint.name)
        check(bar(plain, 5 * gigabyte)?.said == "Server 5 GB" && bar(plain) == nil, "A server that says nothing of memory has a figure where it can be measured, and nothing where it can't")
        check(bar(Catalog(state: .checking, engine: "Ollama"), 5 * gigabyte)?.said == "Server 5 GB", "So has a chat on another engine than the window's")

        let recorded = #"{"models":[{"name":"a","size":8419436133,"size_vram":0,"context_length":65536}]}"#
        let tags = #"{"models":[{"name":"a","size":522653767,"capabilities":["completion"],"details":{"context_length":131072}},{"name":"b","size":522653767,"capabilities":["completion"],"details":{"context_length":131072}}]}"#
        func ollama(_ running: String) -> Catalog? { try? OllamaEngine.read(tags: Data(tags.utf8), running: Data(running.utf8), tool: "opencode", server: 65536) }
        guard let slow = ollama(recorded) else { return check(false, "Ollama's list reads") }
        let word = bar(slow, 8 * gigabyte)
        check(word?.said == "Model 7.8 GB, 100% on CPU" && word?.brief == "7.8 GB" && word?.pressure == .normal
              && word?.help.contains("100% of it is on the processor, not in graphics memory, which is slower") == true && word?.help.hasPrefix("Memory the model takes, as Ollama counts it. ") == true && word?.help.hasSuffix("Measured on this Mac, its server takes 8 GB now") == true,
              "A model that Ollama runs on the processor says so quietly: \(word?.said ?? "-"), \(word?.help ?? "-")")
        check(bar(slow, 8 * gigabyte, launched: "b") == nil, "A chat whose model Ollama has let go of takes nothing, though its server holds another")
        check(slow.model("a")?.slowness == "100% on the processor, slow", "and in its row")
        let shares = [(10.0, 6.0, 40), (10, 10, nil), (10, 9.97, nil), (10, nil, nil), (nil, 3, nil), (10, 0, 100)] as [(Double?, Double?, Int?)]
        check(shares.allSatisfy { OllamaEngine.outside(size: $0.0, graphics: $0.1) == $0.2 }, "Its share is what ollama ps says, and nothing for a model wholly in graphics memory or an Ollama that doesn't tell")
        let pair = ollama(#"{"models":[{"name":"a","size":8589934592,"size_vram":8589934592},{"name":"nomic","size":1073741824,"size_vram":1073741824}]}"#)
        check(pair?.used == 9 * gigabyte && pair?.unlisted == 1 && pair.flatMap { bar($0) }?.said == "Model 8 GB, all models 9 GB", "With another model loaded, an embedding model too, the total stands where oMLX has its limit: \(pair.flatMap { bar($0) }?.said ?? "-")")
        let alone = ollama(#"{"models":[{"name":"a","size":8589934592,"size_vram":8589934592}]}"#)
        check(alone.flatMap { bar($0) }?.said == "Model 8 GB" && alone?.together == nil, "One model alone says it once")
        var changed = slow
        changed.mark("a", loaded: false)
        check(changed.model("a")?.outside == nil, "Unloaded, it is on no processor")

        // In a narrow bar the words after the figure go before a fact does.
        let layouts = ChatStatusBar.layouts(2, lead: true, brief: true)
        check(layouts.prefix(4) == [.init(count: 2), .init(count: 2, brief: true), .init(count: 1), .init(count: 1, brief: true)]
              && word?.said(tight: false, short: false, brief: true) == "Model 7.8 GB" && word?.said(tight: true, short: false, brief: true) == "7.8 GB"
              && measured?.said(tight: true, short: false) == "7.3 GB" && ChatStatusBar.layouts(3, lead: true).allSatisfy { !$0.brief },
              "With less room the bar says the figure alone, before it leaves one out")
    }

    /// The window asks only while its bar shows the figure, and drops it with the server.
    @MainActor private static func serverInWindow(_ temp: URL) async throws {
        let answer = Shared<Int?>(7_800_000_000), asked = Shared<[String]>([])
        var services = inert
        services.server = { engine, weights in
            asked.update { $0.append("\(engine.listens?.port ?? 0) \(weights)") }
            return answer.get()
        }
        let one = EndpointEngine(settings: EndpointSettings(url: "127.0.0.1:18701", preset: .llama, wires: ["chat"]), key: "", helper: "", live: EndpointLive())
        let list = Catalog(state: .ready, models: [Model(id: "a", alias: "", loaded: true, loading: false, favorite: false, limit: 65536, reason: "", blocked: false, estimated: false, size: 493 << 20)],
                           engine: EngineKind.endpoint.name)
        let state = PickerState(store: Store(temp.appendingPathComponent("server-window")), handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in list }, services: services,
                                engines: { kind, _ in FakeEngine(kind: kind, answer: { _ in list }) })
        let chat = OpenChat.still(folder: temp.path, model: "a", mode: .new, phase: .running, title: "Fix it", engine: one)
        state.terminals.add(chat)
        state.show(chat)
        state.attended = false
        await state.weigh()
        check(asked.get().isEmpty && state.server == nil, "A window nobody looks at measures nothing")
        state.attended = true
        await state.weigh()
        check(state.status(of: chat).first { $0.kind == .modelMemory }?.said == "Server 7.3 GB" && asked.get().last == "18701 0",
              "The bar has the server of the chat's own engine, though the window is on another: \(state.status(of: chat).map(\.said)), \(asked.get())")
        answer.set(nil)
        await state.weigh()
        check(state.server == nil && !state.status(of: chat).contains { $0.kind == .modelMemory }, "It goes with the server")
        answer.set(7_800_000_000)
        await state.weigh()
        let count = asked.get().count
        state.setStatusItem(.modelMemory, false)
        await state.weigh()
        check(state.server == nil && asked.get().count == count, "Taken off the bar, it is not measured")
        await state.settled()
        state.terminals.close(chat)
    }

    /// llama-server's word on how far it has read.
    private static func serverReads() {
        let live = EndpointLive(), start = Date()
        func look(_ after: Double, _ read: Int, task: Int = 1, slot: Int = 0) -> Double? {
            live.reading([.init(model: "a", slot: slot, task: task, read: read)], at: start.addingTimeInterval(after))["a"]
        }
        check(look(0, 0) == nil && look(1, 0) == nil && look(2, 0) == nil, "Until the first batch is read there is no speed")
        check(look(4, 2048) == 512 && look(5, 2048) == 512 && look(6, 2048) == 512, "A batch of 2,048 tokens in four seconds is 512 a second, also at the looks between two batches")
        check(look(8, 6144) == 1024, "and the next ones have their own")
        check(look(9, 0, task: 2) == nil && live.reading([], at: start.addingTimeInterval(10)).isEmpty && look(11, 4096, task: 2) == nil, "Another prompt begins anew")
        _ = live.reading([.init(model: "a", slot: 0, task: 3, read: 0), .init(model: "a", slot: 1, task: 4, read: 0)], at: start.addingTimeInterval(20))
        let two = live.reading([.init(model: "a", slot: 0, task: 3, read: 1000), .init(model: "a", slot: 1, task: 4, read: 500)], at: start.addingTimeInterval(21))
        check(two == ["a": 1500], "Two prompts at once are read as fast as both together: \(two)")
    }

    /// The bar with each engine's figures, wide and narrow.
    static func serverBars() -> [(String, [(String, [StatusItem])])] {
        func model(_ footprint: Int?, size: Int? = nil, outside: Int? = nil) -> Model {
            Model(id: "a", alias: "", loaded: true, loading: false, favorite: false, limit: 262144, reason: "", blocked: false, estimated: false, size: size, footprint: footprint, outside: outside)
        }
        func bar(_ engine: String, _ model: Model, used: Int = 0, more: Int = 0, server: Int? = nil, live: Pace? = nil) -> (String, [StatusItem]) {
            var list = Catalog(state: .ready, models: [model], engine: engine)
            (list.used, list.unlisted) = (used, more)
            return (engine, StatusItem.arranged(StatusItem.line(launched: "a", facts: ChatFacts(model: "a", tokens: 52 * 1024), catalog: list, live: live.map { ["a": $0] } ?? [:],
                                                               recent: ["a": Speed(generation: 58, prompt: 1180)], server: server)
                                                + StatusItem.load(SystemLoad(cpu: 12, gpu: 87, used: 44, total: 64)), as: StatusItem.Kind.allCases).filter { $0.kind != .model })
        }
        let gigabyte = 1 << 30
        return [("Endpoint", [bar("Custom Endpoint", model(nil, size: 20 * gigabyte), server: 31 * gigabyte, live: Pace(prompt: 1460))]),
                ("Ollama", [bar("Ollama", model(18 * gigabyte), used: 18 * gigabyte)]),
                ("Ollama-Two", [bar("Ollama", model(18 * gigabyte), used: 25 * gigabyte, more: 1)]),
                ("Ollama-Processor", [bar("Ollama", model(48 * gigabyte, outside: 40), used: 48 * gigabyte)])]
    }
    static func renderServer(_ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        func lead(_ engine: String) -> AnyView {
            AnyView(HStack(spacing: 5) {
                EngineDot(engine: .running, small: true)
                Text(engine).fontWeight(.medium)
                Image(systemName: "chevron.up.chevron.down").imageScale(.small).font(.caption2.weight(.semibold))
            }.foregroundStyle(ChatInk.secondary).fixedSize())
        }
        for (name, width) in [("Wide", 1100.0), ("Middle", 860), ("Narrow", 620)] {
            try render(AnyView(VStack(spacing: 14) {
                ForEach(serverBars(), id: \.0) { row in
                    VStack(spacing: 0) { Divider(); ChatStatusBar(items: row.1[0].1, lead: { _ in lead(row.1[0].0) }) }
                }
            }.padding(.vertical, 14)), "Server-" + name + "-" + suffix, CGSize(width: width, height: 180))
        }
    }
}
