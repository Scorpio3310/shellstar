import AppKit
import SwiftUI

/// Splash as an engine of its own: found, listed, started with the model that is asked for, switched, left alone where the app didn't start it,
/// and ended with the app. On a stand-in for its program (Tests/Fixtures/engines/splash-stand-in.py), never on anybody's Splash.
/// SHELLSTAR_TEST_ONLY=splash runs these alone. SHELLSTAR_RENDER_ONLY=splash draws its panel and its settings, into build.
extension Tests {
    @MainActor static func splash(_ temp: URL) async throws {
        let root = temp.appendingPathComponent("splash", isDirectory: true)
        // One part alone, by its name.
        if let part = ProcessInfo.processInfo.environment["SHELLSTAR_SPLASH_PART"] {
            let parts: [String: @MainActor (URL) async throws -> Void] = ["early": splashEarly, "quit": splashQuit, "wakes": splashWakes, "outside": splashOutside, "back": splashBack, "owner": splashOwner, "two": splashTwo, "answers": splashAnswers, "told": splashTold]
            return try await parts[part]!(root)
        }
        try splashPlaces(root)
        splashList()
        splashReads()
        splashReal()
        splashSays()
        try await splashDrafts(root)
        try splashRooms(root)
        try await splashStarts(root)
        try await splashFails(root)
        try await splashForeign(root)
        try await splashEnds(root)
        try await splashStale(root)
        try splashRecipes(root)
        try await splashEndpoint(root)
        try await splashHelper(root)
        try await splashBar(root)
        try await splashGets(root)
        try await splashContexts(root)
        try await splashWindow(root)
        try await splashEarly(root)
        try await splashQuit(root)
        try await splashWakes(root)
        try await splashOutside(root)
        try await splashBack(root)
        try await splashOwner(root)
        try await splashTwo(root)
        try splashMenu()
        try await splashAnswers(root)
        try await splashTold(root)
    }

    /// A stand-in in a folder of its own, and an engine of the app's on it.
    final class SplashRig: Sendable {
        let dir: URL, folder: URL, engine: SplashEngine
        init(_ root: URL, _ name: String, owner: pid_t = getpid(), at place: URL? = nil) throws {
            dir = place ?? root.appendingPathComponent(name, isDirectory: true)
            folder = root.appendingPathComponent(name + "-app", isDirectory: true)
            for each in [dir, folder] { try fm.createDirectory(at: each, withIntermediateDirectories: true) }
            let script = dir.appendingPathComponent("splash.py")
            if !fm.fileExists(atPath: script.path) { try fm.copyItem(at: URL(fileURLWithPath: "Tests/Fixtures/engines/splash-stand-in.py"), to: script) }
            var site = SplashSite(program: ["/usr/bin/python3", "-I", script.path], root: dir, runtime: dir.appendingPathComponent("runtime"), models: dir.appendingPathComponent("models"),
                                  folder: folder, log: folder.appendingPathComponent("splash.log"))
            site.environment = ["PATH": "/usr/bin:/bin", "HOME": dir.path]
            site.owner = owner
            engine = SplashEngine(folder: folder, helper: "/nowhere/helper", given: site)
        }
        var site: SplashSite { engine.site }
        func list(_ models: String...) throws {
            try models.map { "\($0)  2.32 GB  0f6074d4fb75\n" }.joined().write(to: dir.appendingPathComponent("list.txt"), atomically: true, encoding: .utf8)
        }
        func behave(_ models: [String: [String: Any]]) throws { try JSONSerialization.data(withJSONObject: models).write(to: dir.appendingPathComponent("behave.json")) }
        var calls: [String] { ((try? String(contentsOf: dir.appendingPathComponent("calls.txt"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
        /// Started by somebody else, as in a terminal.
        func stranger(_ model: String, port: Int) throws -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = ["-I", dir.appendingPathComponent("splash.py").path, "serve", "--model", model, "--port", String(port)]
            process.environment = site.environment
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            return process
        }
        func server() -> SplashServer? { SplashServer.running(site).first }
    }
    /// A program that listens at a port.
    final class PortHolder {
        private let descriptor: Int32
        init(_ port: Int) throws {
            descriptor = socket(AF_INET, SOCK_STREAM, 0)
            var on: Int32 = 1, address = sockaddr_in()
            setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = in_port_t(port).bigEndian
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
            guard bound == 0, listen(descriptor, 8) == 0 else { throw POSIXError(.EADDRINUSE) }
        }
        func end() { close(descriptor) }
    }
    static func splashSoon(_ limit: Duration = .seconds(30), _ done: () async -> Bool) async -> Bool {
        let end = ContinuousClock.now + limit
        while ContinuousClock.now < end { if await done() { return true }; try? await Task.sleep(for: .milliseconds(20)) }
        return await done()
    }
    static let qwen = "mlx-community/Qwen3.8-27B-4bit", gguf = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"

    // MARK: What there is

    private static func splashPlaces(_ root: URL) throws {
        // Homebrew's program is a small script that names the folder of its parts.
        let brew = root.appendingPathComponent("places/bin"), parts = root.appendingPathComponent("places/libexec")
        for folder in [brew, parts.appendingPathComponent("install"), parts.appendingPathComponent("python/bin")] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        try "".write(to: parts.appendingPathComponent("install/launcher.py"), atomically: true, encoding: .utf8)
        try "{}".write(to: parts.appendingPathComponent("release.json"), atomically: true, encoding: .utf8)
        func program(_ url: URL, _ text: String) throws {
            try text.write(to: url, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        try program(parts.appendingPathComponent("python/bin/python3"), "#!/bin/sh\n")
        try program(brew.appendingPathComponent("splash"), "#!/bin/sh\nexec \"\(parts.path)/python/bin/python3\" -s -u \"\(parts.path)/install/launcher.py\" \"$@\"\n")
        let found = SplashSite.program(["PATH": "/nowhere:" + brew.path])
        check(found == [brew.path + "/splash"], "Splash is found on the PATH: \(found ?? [])")
        check(found.flatMap(SplashSite.root(of:))?.standardizedFileURL.path == parts.standardizedFileURL.path, "and its parts by what Homebrew's script says: \(found.flatMap(SplashSite.root(of:))?.path ?? "-")")
        // Splash's app has no such program, only the parts.
        let app = SplashSite.program(["SHELLSTAR_SPLASH": parts.path])
        check(app == [parts.path + "/python/bin/python3", "-s", "-u", parts.path + "/install/launcher.py"], "The parts in Splash's app are run as its own app runs them: \(app ?? [])")
        check(app.flatMap(SplashSite.root(of:))?.path == parts.path, "and are its parts: \(app.flatMap(SplashSite.root(of:))?.path ?? "-")")
        check(SplashSite.program(["SHELLSTAR_SPLASH": "/nowhere/splash"]) == nil, "One that is named and isn't there is none")
        let site = SplashSite.make(root, values: ["SHELLSTAR_SPLASH": parts.path, "SHELLSTAR_SPLASH_HOME": "/home"])
        check(site.runtime.path == "/home/Library/Application Support/Splash/runtime" && site.models.path == "/home/Library/Application Support/Splash/models", "Its locks and models are where a release keeps them: \(site.runtime.path)")
        let words = site.words(["serve", "--model", "a/b"]) ?? []
        check(words.suffix(3) == ["serve", "--model", "a/b"] && words.contains("SPLASH_APP_PID=\(getpid())") && zip(words, words.dropFirst()).contains { $0 == "-u" && $1 == "SPLASH_API_KEY" } && words.first == ChatShell.account.path,
              "The app starts it by the account's shell, as its own, and without a key of the person's: \(words)")
        try fm.removeItem(at: parts.appendingPathComponent("release.json"))
        check(SplashSite.make(root, values: ["SHELLSTAR_SPLASH": parts.path]).runtime.path == parts.path + "/build/runtime", "One that was built from its source has its locks in its own folder")
    }

    private static func splashList() {
        let text = "welcome from a shell\n\(qwen)                 20.32 GB  0f6074d4fb75\n\(gguf)  37.10 GB  0f6074d4fb75, aa6074d4fb75\nowner/Gone-4bit  3.00 GB  0f6074d4fb75  files missing\n"
        let found = SplashShelf.parse(text)
        check(found == [SplashModel(id: qwen, bytes: 20_320_000_000), SplashModel(id: gguf, bytes: 37_100_000_000)], "Splash's own list is read, without what lacks files: \(found)")
        check(SplashShelf.parse("No installed models.\n").isEmpty, "Without a model there is none")
        let suggested = SplashSuggestion.parse("""
            # MODEL	NAME	MEMORY	SIZE	ABOUT
            unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M	Qwen4-35B-A3B	24	37	Newest, 1M-token context
            mlx-community/Qwen4-35B-A3B-4bit	Qwen4-35B-A3B	24	33	Newest, 1M-token context
            unsloth/Qwen4-35B-A3B-GGUF:UD-Q2_K_XL	Qwen4-35B-A3B	16	29	Newest, 1M-token context
            mlx-community/Qwen3.8-27B-4bit	Qwen3.8-27B	36	20	Strongest at this size, slower
            --model	Sly	1	1	Not a name
            """)
        check(suggested.map(\.size) == [37, 33, 29, 20], "What Splash suggests is read: \(suggested.map(\.id))")
        check(SplashSuggestion.fitting(suggested, memory: 32).map(\.id) == ["unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"] && SplashSuggestion.fitting(suggested, memory: 16).map(\.size) == [29]
              && SplashSuggestion.fitting(suggested, memory: 48).count == 2 && SplashSuggestion.fitting(suggested, memory: 8).isEmpty, "and for a Mac's memory one of each model")
    }

    /// The list of models, by what runs.
    private static func splashReads() {
        let listed = [SplashModel(id: qwen, bytes: 20_000_000_000), SplashModel(id: gguf, bytes: 37_000_000_000)]
        let said = SplashSaid(id: gguf, context: 262_144, vision: true, thinks: true, off: true, efforts: ["low", "high"])
        func list(_ server: SplashServer?, _ said: SplashSaid? = nil, _ status: SplashStatus? = nil, known: [String: SplashSaid] = [:], tool: String = "claude") -> Catalog {
            SplashEngine.read(listed, server: server, said: said, status: status, known: known, tool: tool)
        }
        let rest = list(nil)
        check(rest.state == .ready && rest.models.map(\.id) == [qwen, gguf] && rest.models.allSatisfy { !$0.loaded && !$0.loading && !$0.blocked && !$0.served }, "With no server every model can be chosen, and the engine counts as there")
        var own = SplashServer(pid: 77, port: 8001, model: gguf, phase: .warming, own: true)
        let coming = list(own)
        check(coming.models.map(\.id) == [gguf, qwen] && coming.models[0].loading && !coming.models[0].loaded, "One that starts loads its model")
        own.phase = .ready
        let there = list(own, said, SplashStatus(bytes: 40_000_000_000))
        check(there.models[0].loaded && there.models[0].limit == 262_144 && !there.models[0].estimated && there.models[0].footprint == 40_000_000_000 && there.used == 40_000_000_000
              && there.models[0].traits.vision == true && there.models[0].traits.efforts == ["low", "high"] && there.models[0].traits.switchable == true, "One that runs says its window, what it can do and what it takes")
        check(ModelProfile.of(gguf, in: there).vision.source == .engine && !there.models[1].blocked, "in the engine's own words, and the others can be had")
        let resting = list(own, said, SplashStatus(released: true)), rests = resting.model(gguf)
        check(rests?.loaded == false && rests?.loading == false && rests?.limit == 262_144 && resting.used == 0, "After ten idle minutes its weights are gone, and it is not called loaded")
        check(list(own, said, SplashStatus(released: true, restoring: true)).models[0].loading, "On their way back it loads")
        let small = SplashSaid(id: gguf, context: 16_384)
        check(list(own, small, SplashStatus()).models.first { $0.id == gguf }?.blocked == true && list(nil, known: [gguf: small]).models.allSatisfy { !$0.blocked },
              "A window that is too small keeps a harness off once it is certain. What it was the last time is only a guess")
        let theirs = SplashServer(pid: 78, port: 8000, model: "owner/Other-4bit", phase: .ready)
        let foreign = list(theirs, SplashSaid(id: "owner/Other-4bit", context: 131_072), SplashStatus())
        check(foreign.models.map(\.id) == ["owner/Other-4bit", qwen, gguf] && !foreign.models[0].blocked && foreign.models[0].loaded && foreign.models.dropFirst().allSatisfy(\.blocked),
              "A server of the person's own has its model to offer, and no other")
        check(list(theirs, SplashSaid(keyed: true)).models[0].reason.contains("Custom Endpoint"), "One that wants a key says where that goes")
        check(SplashEngine.read([], server: nil, said: nil, status: nil, known: [:], tool: "claude").state == .empty, "Without a model there is none to choose")
    }

    /// What a real one said of itself on 30 December 2026: Mistral 5 Nano from a folder, with 50 GB at the most.
    private static func splashReal() {
        let said = SplashSaid.read(["id": "mlx-community/NemoChonk-Nano-95B-A7B-Preview-oQ4e-mtp", "owned_by": "splash", "max_model_len": 81_905, "context_length": 81_905, "vision": true, "input_modalities": ["text", "image"],
                                    "reasoning": ["thinks": true, "efforts": ["low", "high", "max"], "default": "high", "off": false] as [String: Any]])
        check(said?.context == 81_905 && said?.thinks == true && said?.off == false && said?.efforts == ["low", "high", "max"], "A real one's answer is read: \(String(describing: said))")
        let profile = ModelProfile(id: said?.id ?? "", traits: said?.traits ?? ModelTraits(), context: said?.context)
        check(profile.thinking.value == .always && profile.thinking.source == .engine && profile.sees && profile.efforts == ["low", "high", "max"], "It always thinks, by its own word, at three efforts")
        check((Recipe.piModel(profile, context: 81_905)["compat"] as? [String: String])?["thinkingFormat"] == "openai", "Pi asks it by effort, as it has no switch")
    }

    /// `/status` in the words of a chat's turn.
    private static func splashSays() {
        func status(_ active: String, _ weights: String = #""released":false,"restoring":false"#) -> SplashStatus? {
            SplashStatus.read(Data(#"{"active_requests":[\#(active)],"weights":{\#(weights)},"memory_actual":{"current_bytes":21474836480},"instance":{"model":"a/b"}}"#.utf8))
        }
        let reads = status(#"{"id":4,"phase":"prefill","prompt_tokens":31000,"prompt_processed":12400,"generated_tokens":0}"#)
        check(reads?.model == "a/b" && reads?.bytes == 21_474_836_480 && reads?.turn.reading?.done == 12_400 && reads?.turn.reading?.total == 31_000 && reads?.turn.requests == 1, "How far a prompt is read is said")
        check(ChatTurnPhase.of(doing: "Working", engine: reads?.turn, waiting: 1).share == 0.4, "and shows as a bar")
        check(status(#"{"id":4,"phase":"decode","prompt_tokens":31000,"prompt_processed":31000,"generated_tokens":80}"#)?.turn.writing?.tokens == 80, "and what it has written")
        check(status(#"{"id":4,"phase":"waiting_resources"}"#)?.turn.queued == 1, "One that waits for memory waits")
        let wakes = status(#"{"id":4,"phase":"queued"}"#, #""released":true,"restoring":true"#)
        check(wakes.map { ChatTurnPhase.of(doing: "Working", engine: $0.turn, waiting: 1).words } == "Loading model", "While its weights come back a chat says that the model loads")
        check(SplashStatus.read(Data("{}".utf8)) == nil && SplashStatus.read(Data("[".utf8)) == nil, "An answer that is none says nothing")
        let live = EndpointLive(), now = Date()
        _ = status(#"{"id":4,"phase":"decode","generated_tokens":80}"#)?.pace(live, at: now)
        let pace = status(#"{"id":4,"phase":"decode","generated_tokens":180}"#)?.pace(live, at: now + 2)
        check(pace?["a/b"]?.generation == 50, "Two looks make its speed: \(String(describing: pace))")
        check(EngineTurnActivity.says(SplashEngine(folder: URL(fileURLWithPath: "/nowhere"), helper: "")) && !EngineTurnActivity.says(FakeEngine(kind: .ollama, answer: { _ in Catalog(state: .ready) })), "It is asked for that, as oMLX is")
    }

    /// The draft of a model that lies in oMLX's folder: found where it may be, and said to be missing before anything starts.
    @MainActor private static func splashDrafts(_ root: URL) async throws {
        let all = [SplashFamily(name: "Qwen3.8-27B", drafts: ["incoai/Qwen3.8-27B-DFlash2"]), SplashFamily(name: "Qwen4-35B-A3B", drafts: ["incoai/Qwen4-35B-A3B-DFlash2", "RadixArk/Qwen4-35B-A3B-Dflash2"]),
                   SplashFamily(name: "Qwen3.5-122B-A10B", drafts: ["incoai/Ornith-1.5-122B-DFlash2"]), SplashFamily(name: "Muse-Glimmer-1.5-30B", drafts: ["meta-models/Muse-Glimmer-1.5-30B-assistant"]),
                   SplashFamily(name: "NemoChonk-Nano-95B-A7B", drafts: ["tlwu/NemoChonk-Nano-95B-A7B-DFlash2"])]
        let named = ["mlx-community/NemoChonk-Nano-95B-A7B-Preview-oQ4e-mtp", "mlx-community/Muse-Glimmer-1.5-30B-MLX-4bit", "ornith-ai/Ornith-1.5-122B-MLX-4bit", next4, "owner/Other-7B"].map { SplashFamily.of($0, among: all)?.name }
        check(named == ["NemoChonk-Nano-95B-A7B", "Muse-Glimmer-1.5-30B", "Qwen3.5-122B-A10B", "Qwen4-35B-A3B", nil], "A model's family is known by its name: \(named)")
        let rig = try SplashRig(root, "drafts"), omlx = root.appendingPathComponent("omlx-models"), hub = root.appendingPathComponent("hub")
        func files(_ folder: URL) throws {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            for name in ["config.json", "model.safetensors"] { try Data(repeating: 1, count: 2_000).write(to: folder.appendingPathComponent(name)) }
        }
        let family = all[1]
        check(family.draft(folders: [omlx], hub: hub.path) == nil, "Without its draft there is none")
        try files(omlx.appendingPathComponent("RadixArk/Qwen4-35B-A3B-Dflash2"))
        let old = omlx.appendingPathComponent("RadixArk/Qwen4-35B-A3B-Dflash2").path
        check(family.draft(folders: [omlx], hub: hub.path) == .folder(old), "One it had before stands in, where it lies in oMLX's folder")
        let cached = hub.appendingPathComponent("models--incoai--Qwen4-35B-A3B-DFlash2")
        try files(cached.appendingPathComponent("snapshots/abc123"))
        check(family.draft(folders: [omlx], hub: hub.path) == .folder(old), "Files that nothing names are none")
        try fm.createDirectory(at: cached.appendingPathComponent("refs"), withIntermediateDirectories: true)
        try "abc123".write(to: cached.appendingPathComponent("refs/main"), atomically: true, encoding: .utf8)
        check(family.draft(folders: [omlx], hub: hub.path) == .hub, "Its own goes before, where Hugging Face's programs keep it")

        // As the installed Splash says it itself.
        try splashParts(rig, "\(qwen)\tQwen3.8-27B\t36\t22\tStrongest at this size, slower\n\(next4)\tQwen4-35B-A3B\t24\t33\tNewest\n")
        try rig.list()
        try files(omlx.appendingPathComponent(qwen))
        try files(omlx.appendingPathComponent(next4))
        let found = await SplashShelf.shared.models(rig.site, folders: [omlx])
        check(found.map(\.id) == [qwen, next4] && found.allSatisfy { $0.folder == omlx.appendingPathComponent($0.id).path }, "Models of oMLX's folder that Splash suggests are there to choose: \(found)")
        check(found[0].lacks == "incoai/Qwen3.8-27B-DFlash2" && found[1].lacks == nil && found[1].draft == old, "of one the draft is missing, of the other it is in oMLX's folder too: \(found.map { $0.lacks ?? $0.draft ?? "-" })")
        check(found.map(\.streams) == [false, true], "Which has experts to read from the disk the installed Splash says: \(found.map(\.streams))")
        check(SplashRoom.of(found[0], beside: []) == .draft("incoai/Qwen3.8-27B-DFlash2") && !rig.calls.contains { $0.hasPrefix("serve") }, "That is known before anything starts")
        check(await SplashServer.bring(found[1], rig.site) == .done && rig.calls.last?.contains("--model-dir \(omlx.appendingPathComponent(next4).path) --draft-model \(old) --port") == true, "The other starts with both folders: \(rig.calls.last ?? "-")")
        _ = await SplashStarts.shared.stop(rig.site)
        check(rig.server() == nil, "and is stopped again")
    }
    private static let next4 = "mlx-community/Qwen4-35B-A3B-4bit"
    /// Splash's parts beside the stand-in: its installer, the families it knows, what it suggests, and a Python.
    static func splashParts(_ rig: SplashRig, _ suggested: String) throws {
        let install = rig.dir.appendingPathComponent("install"), python = rig.dir.appendingPathComponent("python/bin")
        for folder in [install, python, rig.dir.appendingPathComponent("models")] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        try fm.copyItem(at: URL(fileURLWithPath: "Tests/Fixtures/engines/splash-models-stand-in.py"), to: install.appendingPathComponent("models.py"))
        try """
            from types import SimpleNamespace as Family
            import json
            models = Family(run_engine=lambda words, what: json.dumps({}))
            option_report = lambda facts: {"Qwen3.8-27B": {"unusable": ["--expert-memory", "--kv-disk"]}, "Qwen4-35B-A3B": {"unusable": []}}
            FAMILIES = (Family(name="Qwen3.8-27B", draft_repo="incoai/Qwen3.8-27B-DFlash2", former_drafts=()),
                        Family(name="Qwen4-35B-A3B", draft_repo="incoai/Qwen4-35B-A3B-DFlash2", former_drafts=("RadixArk/Qwen4-35B-A3B-Dflash2",)))
            """.write(to: install.appendingPathComponent("families.py"), atomically: true, encoding: .utf8)
        try "#!/bin/sh\nexec /usr/bin/python3 \"$@\"\n".write(to: python.appendingPathComponent("python3"), atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: python.appendingPathComponent("python3").path)
        try suggested.write(to: install.appendingPathComponent("suggested-models.tsv"), atomically: true, encoding: .utf8)
    }

    /// The memory for a start beside what other engines hold, on a Mac that can give 72 GB to models.
    private static func splashRooms(_ root: URL) throws {
        let gigabyte = 1 << 30, mac = UInt64(72 * gigabyte), held = [SplashRoom.Held(kind: .omlx, model: "Big-30B", bytes: 39 * gigabyte / 2)]
        func room(_ gigabytes: Int?, _ held: [SplashRoom.Held]) -> SplashRoom { SplashRoom.of(SplashModel(id: qwen, bytes: gigabytes.map { $0 * 1_000_000_000 }), beside: held, mac: mac) }
        check(room(58, []) == .free(nil), "Alone Splash takes what it plans for itself")
        check(room(20, held) == .free(52), "Beside another engine's model it gets what is left, as it plans for the whole Mac otherwise: \(room(20, held))")
        check(room(58, held) == .full(held), "Where both don't fit, that one has to go first: nothing starts")
        check(room(nil, held) == .free(52), "Of a model whose size nobody knows Splash says itself whether it fits")
        // As on the owner's Mac: Mistral 5 Nano beside a small one, and beside so much that nothing is left for it.
        func streamed(_ gigabytes: Int, beside: Int) -> SplashRoom {
            SplashRoom.of(SplashModel(id: "mlx-community/NemoChonk-Nano-95B-A7B-Preview-oQ4e-mtp", bytes: gigabytes * 1_000_000_000, streams: true), beside: [.init(kind: .omlx, model: "Big-30B", bytes: beside * gigabyte)], mac: mac)
        }
        check(streamed(58, beside: 20) == .tight(52, [.init(kind: .omlx, model: "Big-30B", bytes: 20 * gigabyte)]), "One with experts starts with what is left, and reads the others from the disk: \(streamed(58, beside: 20))")
        check(streamed(58, beside: 2) == .free(70), "where it fits it just starts")
        check(streamed(58, beside: 60) == .full([.init(kind: .omlx, model: "Big-30B", bytes: 60 * gigabyte)]), "and with next to nothing left it doesn't")
        func streams(_ id: String, _ card: String?) throws -> Bool? {
            let folder = root.appendingPathComponent("cards/" + UUID().uuidString)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            if let card { try card.write(to: folder.appendingPathComponent("config.json"), atomically: true, encoding: .utf8) }
            return SplashShelf.card(folder).experts
        }
        check(try streams("a", #"{"text_config":{"num_experts":128}}"#) == true && streams("b", #"{"n_routed_experts":64}"#) == true && streams("c", #"{"num_local_experts":1}"#) == false && streams("d", #"{"hidden_size":8}"#) == nil && streams("e", nil) == nil,
              "A model's own card says it too, where it says anything")
        check(SplashRoom.words(qwen, held) == "There isn’t enough memory for \(qwen) beside what other engines hold. Unloading Big-30B in oMLX frees 19.5 GB.", "It is said in one sentence, with what frees how much: \(SplashRoom.words(qwen, held))")
    }

    // MARK: Starting

    @MainActor private static func splashStarts(_ root: URL) async throws {
        let rig = try SplashRig(root, "starts")
        try rig.list(qwen, gguf)
        try rig.behave([qwen: ["load": 0.6], gguf: ["load": 0.3]])
        let before = await rig.engine.catalog(for: "claude")
        check(before.state == .ready && before.models.map(\.id) == [qwen, gguf] && before.models[0].size == 2_320_000_000 && rig.calls == ["list"], "Its models are listed without a server: \(before.models.map(\.id)), \(rig.calls)")
        _ = await rig.engine.catalog(for: "claude")
        check(rig.calls == ["list"], "Splash is asked for them once: \(rig.calls)")
        let model = rig.dir.appendingPathComponent("models/owner", isDirectory: true)
        try fm.createDirectory(at: model, withIntermediateDirectories: true)
        _ = await rig.engine.catalog(for: "claude")
        check(rig.calls == ["list", "list"], "and again once its folder of models has changed: \(rig.calls)")

        let start = Task { await rig.engine.change(.load, qwen) }, second = Task { await rig.engine.prepare(qwen) }
        var seen = false
        check(await splashSoon { seen = await rig.engine.catalog(for: "claude").models.first?.loading == true; return seen }, "While it starts its model loads")
        let outcomes = await [start.value, second.value]
        check(outcomes == [.done, .done] && rig.calls.count == 3, "Two that ask for it wait for the one start: \(outcomes), \(rig.calls)")
        let first = rig.server(), port = first?.port ?? 0
        check(first?.own == true && first?.model == qwen && first?.phase == .ready && SplashServer.ports.contains(port), "It runs, it is the app's, and not at oMLX's port: \(String(describing: first))")
        check(rig.calls.last == "serve --model \(qwen) --port \(port) --offline", "Nothing is asked of the internet for it: \(rig.calls.last ?? "-")")
        let there = await rig.engine.catalog(for: "claude"), loaded = there.model(qwen)
        check(loaded?.loaded == true && loaded?.limit == 131_072 && loaded?.footprint == 21_474_836_480, "The list says so: \(String(describing: loaded))")
        check(rig.engine.target?.base == "http://127.0.0.1:\(port)" && rig.engine.port() == port, "Harnesses are told where it is")
        let stands = await [rig.engine.stands(qwen), rig.engine.stands(gguf)], holds = await [rig.engine.holds([qwen]), rig.engine.holds([gguf])], active = await rig.engine.activity()
        check(stands == [true, false] && holds == [true, false] && active == 0, "It says which it has: \(stands) \(holds)")

        // Another model.
        let switched = await rig.engine.change(.load, gguf), next = rig.server()
        check(switched == .done && next?.model == gguf && next?.port == port && next?.pid != first?.pid && SplashServer.running(rig.site).count == 1 && ProcessTree.entry(first?.pid ?? 0).map(\.zombie) != false,
              "Another model takes its place, at the same address, and the first is gone: \(switched) \(String(describing: next))")
        check(await rig.engine.catalog(for: "claude").models.first { $0.id == qwen }?.limit == 131_072, "What the first said of itself is remembered")
        // Asked for another before the first is there: that one is no longer waited for.
        try rig.behave([qwen: ["load": 5], gguf: ["load": 0.1]])
        let slow = Task { await rig.engine.change(.load, qwen) }
        check(await splashSoon { rig.server()?.model == qwen }, "A slow one is on its way")
        let quick = await rig.engine.change(.load, gguf), left = await slow.value
        check(quick == .done && left == .pending && rig.server()?.model == gguf, "The newer wish holds: \(quick) \(left)")
        // Its weights gone, a load brings them back without another start.
        let count = rig.calls.count, link = ServerLink(base: rig.engine.base)!
        let gave = await SplashStatus.release(link)
        link.close()
        let asleep = await rig.engine.holds([gguf]), wakes = await rig.engine.change(.load, gguf), awake = await rig.engine.holds([gguf])
        check(gave == .done && asleep == false && wakes == .done && awake == true && rig.calls.count == count, "A model that rests is woken, not started anew: \(gave) \(String(describing: asleep)) \(wakes) \(String(describing: awake))")
        let gone = await rig.engine.change(.unload, gguf)
        check(gone == .done && rig.server() == nil, "Unload stops the app's own server: \(gone)")
        check(await rig.engine.health() == .ready && rig.engine.present(), "and the engine is no less there")
        check(rig.engine.port() == port, "Its address stands until it starts again")
        // Somebody else listens there by now: the next one takes another.
        let listener = try rig.stranger("owner/Other-4bit", port: port)
        check(await splashSoon { rig.server()?.phase == .ready }, "Another server at that port")
        listener.terminate()
        listener.waitUntilExit()
        let taken = try PortHolder(port)
        check(await rig.engine.change(.load, gguf) == .done && rig.server()?.port != port && rig.engine.port() == rig.server()?.port, "Taken by another program, it starts at another port: \(rig.server()?.port ?? 0)")
        taken.end()
        _ = await rig.engine.change(.unload, gguf)
    }

    @MainActor private static func splashFails(_ root: URL) async throws {
        let rig = try SplashRig(root, "fails")
        try rig.list(qwen)
        func outcome(_ behave: [String: Any]) async throws -> String {
            try rig.behave([qwen: behave])
            guard case .failed(let words) = await rig.engine.change(.load, qwen) else { return "no failure" }
            return words
        }
        let large = try await outcome(["failure": ["kind": "memory_budget", "bound": "device_memory", "required_bytes": 30 << 30, "budget_bytes": 21 << 30, "message": "…"]])
        check(large.contains("needs 30 GB of memory, and this Mac can give it 21 GB"), "What it lacks is said in figures: \(large)")
        check(rig.engine.failure(qwen)?.memory == true && rig.engine.failure(qwen) == nil, "and known as a want of memory, once")
        let full = try await outcome(["failure": ["kind": "host_memory", "message": "x"]])
        check(full.contains("isn’t enough free memory"), "So is what other programs hold: \(full)")
        let device = try await outcome(["failure": ["kind": "device", "message": "Splash needs Apple GPU family 9 or newer (M3 or later)"]])
        check(device == "Splash can’t run on this Mac: Splash needs Apple GPU family 9 or newer (M3 or later).", "A Mac it can't run on: \(device)")
        let draft = try await outcome(["failure": ["kind": "model", "message": "no draft was given, and preparing local files asks no Hub; run 'hf download incoai/Qwen3.8-27B-DFlash2' (hf comes with 'pip install -U huggingface_hub')"]])
        check(draft.hasSuffix("Get a Model… in the model’s panel has it.") && rig.engine.failure(qwen)?.draft == "incoai/Qwen3.8-27B-DFlash2", "What is missing is named, with where to get it: \(draft)")
        let silent = try await outcome(["quit": 3])
        check(silent.hasPrefix("Splash stopped as it started") && silent.contains("splash.log"), "One that ends without a word: \(silent)")
        check(rig.server() == nil, "and none is left")
        check(await rig.engine.catalog(for: "claude").models.first.map { !$0.loading && !$0.blocked } == true, "The model can be tried again")
    }

    /// A server that somebody else started.
    @MainActor private static func splashForeign(_ root: URL) async throws {
        let rig = try SplashRig(root, "foreign")
        try rig.list(qwen, gguf)
        try rig.behave([gguf: ["status": ["active": [["id": 1, "phase": "decode", "generated_tokens": 5]]]]])
        guard let port = (8101 ... 8199).first(where: SplashServer.free) else { return check(false, "No port is free") }
        let theirs = try rig.stranger(qwen, port: port)
        defer { theirs.terminate() }
        check(await splashSoon { rig.server()?.phase == .ready }, "Somebody's own Splash runs")
        let list = await rig.engine.catalog(for: "claude")
        check(rig.server()?.own == false && list.model(qwen)?.loaded == true && list.model(qwen)?.blocked == false && list.model(gguf)?.blocked == true && rig.engine.port() == port, "It is used where it is, with its model alone")
        let same = await rig.engine.change(.load, qwen), other = await rig.engine.change(.load, gguf)
        check(same == .done && rig.calls.count { $0.hasPrefix("serve") } == 1, "It isn't started twice: \(rig.calls)")
        check({ if case .failed(let words) = other { words.contains("didn’t start it") } else { false } }() && theirs.isRunning, "and never stopped for another model: \(other)")
        let freed = await rig.engine.change(.unload, qwen)
        check(freed == .done && theirs.isRunning, "Unload has it give its memory back, and it runs on: \(freed)")
        check(await rig.engine.holds([qwen]) == false, "Its model is out of memory then")
        theirs.terminate()
        check(await splashSoon { rig.server() == nil }, "It ends where it was started")
        let busy = try rig.stranger(gguf, port: port)
        defer { busy.terminate() }
        check(await splashSoon { rig.server()?.phase == .ready }, "Another one, at work")
        let refused = await rig.engine.change(.unload, gguf), active = await rig.engine.activity()
        check(refused == .failed("Splash is busy with a request. Unload this model when that is done.") && active == 1, "keeps its model, and says why: \(refused)")
    }

    /// The server's end with the app's, also after a crash.
    @MainActor private static func splashEnds(_ root: URL) async throws {
        func app() throws -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sleep")
            process.arguments = ["600"]
            try process.run()
            return process
        }
        let crashed = try app(), rig = try SplashRig(root, "ends", owner: crashed.processIdentifier)
        try rig.list(qwen)
        check(await rig.engine.change(.load, qwen) == .done && rig.server()?.own == true, "A server of an app that runs")
        crashed.terminate()
        check(await splashSoon { rig.server() == nil }, "ends with it, by itself")
        // One that didn't hear of it is ended by the next start of the app.
        let hung = try app(), deaf = try SplashRig(root, "deaf", owner: hung.processIdentifier)
        try deaf.list(qwen)
        try deaf.behave([qwen: ["deaf": true]])
        check(await deaf.engine.change(.load, qwen) == .done, "One that hears nothing")
        var next = deaf.site
        next.owner = getpid()
        await SplashServer.sweep(next)
        check(deaf.server() != nil, "While whoever started it runs, it is left alone")
        hung.terminate()
        hung.waitUntilExit()
        await SplashServer.sweep(next)
        check(deaf.server() == nil, "Once that one is gone, the next start of the app ends it")
    }

    /// Files that a server left, and a number that is another program's by now.
    @MainActor private static func splashStale(_ root: URL) async throws {
        let rig = try SplashRig(root, "stale")
        try rig.list(qwen)
        let other = Process()
        other.executableURL = URL(fileURLWithPath: "/bin/sleep")
        other.arguments = ["600"]
        try other.run()
        defer { other.terminate() }
        try fm.createDirectory(at: rig.site.runtime, withIntermediateDirectories: true)
        let pid = other.processIdentifier
        try #"{"pid":\#(pid),"model":"\#(qwen)","port":8001,"host":"127.0.0.1"}"#.write(to: rig.site.runtime.appendingPathComponent("serve-8001.lock"), atomically: true, encoding: .utf8)
        try #"{"pid":\#(pid),"phase":"ready"}"#.write(to: rig.site.runtime.appendingPathComponent("serve-8001.json"), atomically: true, encoding: .utf8)
        check(SplashServer.running(rig.site).isEmpty, "A lock that nobody holds is no server, whoever has its number now")
        SplashNote(pid: pid, started: 1, port: 8001, model: qwen, owner: getpid(), ownerStarted: 0).write(rig.folder)
        await SplashServer.sweep(rig.site)
        let stopped = await SplashServer.stop(SplashServer(pid: pid, port: 8001, model: qwen, own: true), rig.site)
        check(!stopped && other.isRunning, "and the program that has the number is never ended")
        check(await rig.engine.change(.load, qwen) == .done && other.isRunning, "Splash starts all the same")
        _ = await rig.engine.change(.unload, qwen)
        // The door that a chat with Block Internet has shut to it: every port of Splash's.
        check(EngineDoor.routes(.splash).contains(.init("POST", "/v1/responses")) && !EngineDoor.routes(.splash).contains(.init("POST", "/v1/memory/release")), "Such a chat asks its model by a door, and can't have it unloaded")
        check(EngineDoor.runsSplash(["/x/python/bin/python3", "-u", "-P", "-m", "server.server", "/m", "--serve-record", "/r"]) && EngineDoor.runsSplash(["python3", "-s", "-u", "/x/install/launcher.py", "serve", "--model", "a/b"])
              && !EngineDoor.runsSplash(["python3", "-m", "server.server"]) && !EngineDoor.runsSplash(["python3", "/x/install/launcher.py", "list"]), "Its server is known by its words, as its program is Python")
    }

    // MARK: Harnesses

    private static func splashRecipes(_ root: URL) throws {
        let folder = root.appendingPathComponent("recipes"), plain = Recipe.Target(base: "http://127.0.0.1:8001", name: "Splash")
        var splash = plain
        splash.splash = true
        func plan(_ tool: String, _ target: Recipe.Target, options: [String] = []) throws -> EngineRun.Plan {
            try Recipe.plan(EngineRun.Launch(tool: tool, model: qwen, options: options), target: target, context: 131_072, models: [(qwen, 131_072)], folder: folder, environment: [:])
        }
        let codex = try plan("codex", splash).arguments
        check(zip(codex, codex.dropFirst()).contains { $0 == "-c" && $1 == "web_search=\"disabled\"" }, "Codex offers no search of the web, which Splash refuses: \(codex)")
        check(try !plan("codex", plain).arguments.contains { $0.hasPrefix("web_search") }, "On other servers it goes by its own settings")
        let claude = try plan("claude", splash, options: ["--haiku", gguf])
        check(claude.arguments.starts(with: ["--disallowedTools", "LSP,WebSearch"]) && claude.environment["ANTHROPIC_DEFAULT_HAIKU_MODEL"] == qwen && claude.environment["CLAUDE_CODE_SUBAGENT_MODEL"] == qwen,
              "Claude Code goes without its search too, and all of it runs on the one model there is: \(claude.arguments)")
        check(try plan("claude", plain, options: ["--haiku", gguf]).environment["ANTHROPIC_DEFAULT_HAIKU_MODEL"] == gguf, "On other servers each tier has its own")
        let engine = SplashEngine(folder: root, helper: "", given: SplashSite(program: nil, root: nil, runtime: root.appendingPathComponent("none"), models: root, folder: root, log: root))
        let refused = Harness.known.compactMap { harness in EngineRun.refusal(harness.id, on: engine).map { _ in harness.id } }
        let ollama = Harness.known.compactMap { harness in EngineRun.refusal(harness.id, on: OllamaEngine(base: URL(string: "http://127.0.0.1:11434")!, helper: "", folder: root)).map { _ in harness.id } }
        check(engine.target?.splash == true && refused == ollama, "It runs the harnesses that Ollama does: \(refused)")
        check(BenchEngine.refusal("claude", on: engine, benchmark: true)?.contains("Splash") == true, "The benchmark says that it doesn't run on it")
    }

    /// Splash that the person started, given as a custom endpoint.
    @MainActor private static func splashEndpoint(_ root: URL) async throws {
        let rig = try SplashRig(root, "endpoint")
        guard let port = (8101 ... 8199).first(where: SplashServer.free) else { return check(false, "No port is free") }
        let theirs = try rig.stranger(qwen, port: port)
        defer { theirs.terminate() }
        check(await splashSoon { rig.server()?.phase == .ready }, "It runs")
        var settings = EndpointSettings(url: "http://127.0.0.1:\(port)")
        let found = await EndpointEngine.examine(settings, key: "")
        check(found.preset == .splash && found.wires == .all && found.preset.name == "Splash", "It is known for what it is: \(found)")
        (settings.preset, settings.wires) = (found.preset, found.wires.names)
        let engine = EndpointEngine(settings: settings, key: "", helper: "", live: EndpointLive())
        let list = await engine.catalog(for: "claude"), model = list.models.first
        check(model?.loaded == true && model?.served == false && model?.limit == 131_072 && model?.footprint == 21_474_836_480 && model?.traits.efforts == ["low", "high", "xhigh"], "Its model says what it can do and what it takes: \(String(describing: model))")
        check(engine.target?.splash == true && engine.target?.name == "Splash" && EngineTurnActivity.says(engine), "Harnesses get the same recipes, and chats the same words")
        check(await SplashSaid.window(engine) == 131_072, "and its window is asked for before a message, as the person may start it again with another")
        let active = await engine.activity(), gone = await engine.change(.unload, qwen), rests = await engine.holds([qwen]), back = await engine.change(.load, qwen), holds = await engine.holds([qwen])
        check(active == 0 && gone == .done && rests == false && back == .done && holds == true && theirs.isRunning, "It gives its memory back and takes it again: \(gone) \(back)")
    }

    /// The app's helper, which becomes the harness.
    @MainActor private static func splashHelper(_ root: URL) async throws {
        let rig = try SplashRig(root, "helper"), bin = rig.dir.appendingPathComponent("bin"), store = Store(rig.folder)
        try rig.list(qwen, gguf)
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        try "#!/bin/sh\n".write(to: bin.appendingPathComponent("claude"), atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent("claude").path)
        func step(_ model: String, _ more: [String: String] = [:]) async -> EngineRun.Step {
            await EngineRun.step(["launch", "claude", "--model", model], engine: rig.engine, store: store, environment: ["PATH": bin.path + ":/usr/bin:/bin", "HOME": rig.dir.path].merging(more) { $1 })
        }
        let started = await step(qwen)
        guard case .become(_, _, let values) = started else { return check(false, "A chat in the Terminal app starts Splash with its model: \(started)") }
        check(rig.server()?.model == qwen && values["ANTHROPIC_BASE_URL"] == "http://127.0.0.1:\(rig.server()?.port ?? 0)" && values["CLAUDE_CODE_MAX_CONTEXT_TOKENS"] == "131072",
              "A chat in the Terminal app starts Splash with its model, and is told its window: \(values["ANTHROPIC_BASE_URL"] ?? "-")")
        // In the window the app starts it, and the helper waits for that.
        let before = rig.calls.count, waits = Task { await step(gguf, [SplashEngine.keptVariable: "1"]) }
        try? await Task.sleep(for: .milliseconds(500))
        check(rig.calls.count == before && rig.server()?.model == qwen, "In the app's window the helper starts nothing")
        _ = await rig.engine.change(.load, gguf)
        guard case .become(_, _, let kept) = await waits.value else { return check(false, "but goes on once the app has started it") }
        check(kept["ANTHROPIC_MODEL"] == gguf && kept[SplashEngine.keptVariable] == nil, "but goes on once the app has started it, and says nothing of that to the harness")
        // By a chat's door: only what the door answers counts.
        let link = rig.engine.base
        var doored = rig.engine
        doored.door = (link, "key")
        let there = await doored.catalog(for: "claude")
        check(there.models.map(\.id) == [gguf] && there.models[0].limit == 131_072 && !doored.has(.loadUnload) && doored.target?.key == "key", "By its door a chat sees the one model that runs: \(there.models.map(\.id))")
        check(await doored.arrives(gguf, kept: true, patience: .seconds(5)) == nil, "and is told once it is there")
        try rig.behave([qwen: ["failure": ["kind": "host_memory", "message": "x"]]])
        let fails = Task { await step(qwen, [SplashEngine.keptVariable: "1"]) }
        _ = await rig.engine.change(.load, qwen)
        let said = await fails.value
        check({ if case .say(let words, 1) = said { words.contains("isn’t enough free memory") } else { false } }(), "A start that failed is said in the terminal too: \(said)")
        let none = EngineRun.list(rig.engine) { _ in nil }
        check(none.contains("claude") && none.contains("(not installed)"), "It lists the harnesses")
    }

    // MARK: The status bar

    /// The bar under a chat on Splash: the context, both speeds while it works, and the memory it holds, all from its own `/status`. What is
    /// over, or of a server that rests, is not there.
    @MainActor private static func splashBar(_ root: URL) async throws {
        let rig = try SplashRig(root, "bar"), folder = root.appendingPathComponent("bar/coffee-store").path
        try fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try rig.list(qwen)
        /// What the server says of itself from now on.
        func says(_ active: [[String: Any]], _ more: [String: Any] = [:]) throws {
            try JSONSerialization.data(withJSONObject: (["active": active, "released": false] as [String: Any]).merging(more) { $1 }).write(to: rig.dir.appendingPathComponent("status.json"), options: .atomic)
        }
        try says([])
        var services = inert
        services.pace = { await $0.pace() }
        services.server = Services().server
        let state = PickerState(store: Store(root.appendingPathComponent("bar-config")), handoff: { _ in }, chats: { _ in [] }, fetch: { await $0.catalog(for: $1) }, services: services,
                                engines: { kind, _ in kind == .splash ? rig.engine as any Engine : FakeEngine(kind: kind, answer: { _ in Catalog(state: .offline) }) })
        state.projects = [Project(path: folder)]
        state.path = folder
        state.take(.splash, model: qwen)
        await state.settled()
        check(await splashSoon { rig.server()?.phase == .ready && state.changesElsewhere.isEmpty }, "Its server runs")
        await state.refresh()
        let chat = OpenChat.still(folder: folder, model: qwen, tool: "claude", phase: .running, title: "Round the total", activity: .working, engine: rig.engine)
        state.terminals.add(chat)
        state.network.set(chat.id, NetSwitches())
        state.terminals.show(chat)
        state.onScreen = true
        var clock = Date()
        func bar() -> [StatusItem] { StatusItem.line(launched: qwen, facts: nil, catalog: state.catalog, live: state.pace) }
        func item(_ kind: StatusItem.Kind) -> StatusItem? { bar().first { $0.kind == kind } }
        func look() async { clock += 2; await state.follow(at: clock) }
        func seconds(_ time: Double) async { try? await Task.sleep(for: .seconds(time)) }

        check(state.catalog.model(qwen)?.limit == 131_072 && state.listedWindow(chat) == 131_072, "The context is held against the window that Splash gave the model")
        check(item(.modelMemory)?.text == "20 GB" && item(.modelMemory)?.help == "Memory the model takes, as Splash counts it", "The model's memory is what Splash holds, not what its files weigh: \(item(.modelMemory)?.text ?? "-"), \(item(.modelMemory)?.help ?? "-")")
        await look()
        check(state.pace.isEmpty && item(.speed) == nil && item(.prefill) == nil, "At rest there is no speed: \(bar().map(\.text))")

        try says([["id": 1, "phase": "prefill", "prompt_tokens": 31_000, "prompt_processed": 2_000, "generated_tokens": 0]])
        await look()
        await seconds(0.5)
        try says([["id": 1, "phase": "prefill", "prompt_tokens": 31_000, "prompt_processed": 12_400, "generated_tokens": 0]])
        await look()
        let reads = item(.prefill)
        check(reads?.live == true && (state.pace[qwen]?.prompt ?? 0) > 1_000 && item(.speed)?.live != true, "While it reads a prompt the bar says how fast, now: \(reads?.text ?? "-")")
        let turn = await EngineTurnActivity.read(rig.engine, model: [qwen])
        check(turn?.reading.map { ChatTurnPhase.reading($0).share } == 0.4 && ChatTurnPhase.reading(turn?.reading).detail == "12,400 of 31,000 tokens read", "and the line under the message how far it is: \(String(describing: turn?.reading))")

        try says([["id": 1, "phase": "decode", "prompt_tokens": 31_000, "prompt_processed": 31_000, "generated_tokens": 20]])
        await look()
        await seconds(0.5)
        try says([["id": 1, "phase": "decode", "prompt_tokens": 31_000, "prompt_processed": 31_000, "generated_tokens": 60]])
        await look()
        let writes = item(.speed)
        check(writes?.live == true && (10 ... 81).contains(state.pace[qwen]?.generation ?? 0) && item(.prefill)?.live != true, "While it writes the bar says how fast, now, and nothing of the prompt any more: \(writes?.text ?? "-")")

        // The figures of the server's own that go on standing there after a reply are not asked for.
        try says([], ["metrics": ["decode_tokens_per_second": 44.5, "prefill_tokens_per_second": 1_800]])
        await look()
        check(state.pace.isEmpty && item(.speed) == nil && item(.prefill) == nil, "Once the reply is over nothing is live, whatever the server goes on saying: \(bar().map(\.text))")

        // It gave its memory back, and then it ended.
        try says([], ["released": true])
        await state.refresh()
        check(item(.modelMemory) == nil && state.catalog.used == 0, "A model that rests takes nothing: \(item(.modelMemory)?.text ?? "none")")
        let weighed = await services.server(rig.engine, 0)
        check(weighed == nil, "also in the bar of a chat whose project is on another engine: \(String(describing: weighed))")
        try says([])
        let held = await services.server(rig.engine, 0)
        check(held == 21_474_836_480, "where it is Splash's own figure too: \(String(describing: held))")
        _ = await rig.engine.change(.unload, qwen)
        await state.refresh()
        await look()
        check(state.pace.isEmpty && item(.modelMemory) == nil && item(.speed) == nil, "Of a server that is gone nothing stands: \(bar().map(\.text))")
        state.terminals.close(chat)
    }

    // MARK: Getting and deleting

    /// Models got and deleted by Splash's own installer, on a stand-in for that too.
    @MainActor private static func splashGets(_ root: URL) async throws {
        let rig = try SplashRig(root, "gets"), install = rig.dir.appendingPathComponent("install")
        try splashParts(rig, """
            \(qwen)\tQwen3.8-27B\t36\t22\tStrongest at this size, slower
            unsloth/Qwen3.8-27B-GGUF:UD-IQ3_XXS\tQwen3.8-27B\t24\t16\tStrongest at this size, slower
            \(gguf)\tQwen4-35B-A3B\t24\t37\tNewest, 1M-token context
            """)
        func goes(_ behave: [String: Any]) throws { try JSONSerialization.data(withJSONObject: behave).write(to: rig.dir.appendingPathComponent("installer.json")) }
        func desk() -> SplashDesk {
            let desk = SplashDesk(rig.folder)
            (desk.given, desk.pause) = (rig.site, .milliseconds(20))
            return desk
        }
        let first = desk(), changes = Shared(0)
        first.changed = { changes.update { $0 += 1 } }
        check(first.knows && !SplashDesk(root.appendingPathComponent("nowhere")).knows, "A Splash whose installer says how far it is can get models here")
        check(first.suggestions(memory: 48).map(\.id) == [qwen, gguf] && first.suggestions(memory: 32).map(\.size) == [16, 37], "For each model the variant for this Mac")
        let lines = SplashModelsSheet.lines(first, memory: 48, here: [gguf])
        check(lines.map(\.size) == [22_000_000_000, 37_000_000_000] && lines.map(\.here) == [false, true], "with its size, and which is here already")

        // One that comes, step by step.
        try goes(["wait": 0.15])
        first.get(qwen, size: 22_000_000_000)
        check(first.loads[qwen]?.runs == true, "It begins with the click")
        check(await splashSoon { first.loads[qwen]?.share.map { $0 > 0.2 && $0 < 1 } == true }, "and says how far it is")
        let words = first.loads[qwen]?.words ?? ""
        check(words.hasSuffix(" of 22 GB"), "of the size that stood beside it: \(words)")
        first.cancel(qwen)
        check(first.loads[qwen]?.phase == .stopped && first.loads[qwen]?.words.hasPrefix("Stopped at") == true, "Cancel stops it: \(first.loads[qwen]?.words ?? "-")")
        check(await splashSoon { !rig.calls.isEmpty && ProcessTree.table().allSatisfy { !ProcessTree.arguments(of: $0.pid).contains(install.appendingPathComponent("models.py").path) } }, "and nothing of it runs on")
        // Go On at once after Cancel, while the run before is still on its way out.
        first.get(qwen, size: 22_000_000_000)
        first.cancel(qwen)
        first.get(qwen, size: 22_000_000_000)
        check(await splashSoon { first.loads[qwen]?.share.map { $0 > 0.4 && $0 < 1 } == true }, "Go On right after Cancel goes on: \(String(describing: first.loads[qwen]))")
        first.cancel(qwen)
        // As after a quit.
        let second = desk()
        second.look()
        check(second.loads[qwen]?.phase == .stopped, "The app's next start knows of it")
        second.get(qwen, size: 22_000_000_000)
        check(await splashSoon { second.loads[qwen] == nil }, "and it goes on to its end: \(String(describing: second.loads[qwen]))")
        // The one that was stopped at once may not have got as far as to say so.
        let asked = rig.calls.filter { $0.hasPrefix("models") }
        check(Set(asked) == ["models --model \(qwen) prepare --json-progress"] && (3 ... 4).contains(asked.count), "by the installer's own words: \(rig.calls)")
        check(await rig.engine.catalog(for: "claude").models.map(\.id) == [qwen], "Then it is among Splash's models")
        let third = desk()
        third.look()
        check(third.loads.isEmpty, "and no download is left")

        // What goes wrong.
        for (error, said) in [(["kind": "disk", "needed": 37_000_000_000, "available": 12_000_000_000, "message": "x"], "It needs 37 GB on the disk, and 12 GB is free."),
                              (["kind": "offline", "message": "x"], "Splash couldn’t reach Hugging Face. What has come so far is kept."),
                              (["kind": "auth", "message": "x"], "Hugging Face lets only accounts with access have unsloth/Qwen4-35B-A3B-GGUF. “hf auth login” in the Terminal app signs you in.")] as [([String: Any], String)] {
            try goes(["error": error])
            third.get(gguf, size: 37_000_000_000)
            check(await splashSoon { third.loads[gguf]?.runs == false } && third.loads[gguf]?.words == said, "Why it didn't come: \(third.loads[gguf]?.words ?? "-")")
        }
        try goes([:])
        third.get(gguf)
        check(await splashSoon { third.loads[gguf] == nil }, "It can be tried again")
        let before = rig.calls.count
        third.get("--revision")
        check(third.loads.isEmpty && rig.calls.count == before, "What is no model's name is not asked for")

        // The draft that a model of oMLX's folder lacks.
        let theirs = SplashModel(id: qwen, bytes: 20_000_000_000, folder: "/omlx/" + qwen)
        third.lacks("incoai/Qwen3.8-27B-DFlash2", for: theirs, asker: .main)
        check(third.wanting?.words == "Splash writes this model with a small second one, its draft, which isn’t on this Mac: incoai/Qwen3.8-27B-DFlash2, about 2 GB, from Hugging Face. Splash starts once it is here.", "The draft is asked about before a start: \(third.wanting?.words ?? "-")")
        let line = SplashModelsSheet.lines(third, memory: 48, here: []).first
        check(line?.id == "incoai/Qwen3.8-27B-DFlash2" && line?.size == 2_000_000_000 && line?.draftFor == qwen, "A draft that is missing stands first, with about its size: \(String(describing: line))")
        let arrived = Shared<[String]>([])
        third.arrived = { id in arrived.update { $0.append(id) } }
        if let wanting = third.wanting { third.fetch(wanting) }
        check(await splashSoon { third.loads.isEmpty && third.missing.isEmpty } && rig.calls.last == "models component --kind draft --repo incoai/Qwen3.8-27B-DFlash2", "It is got alone: \(rig.calls.last ?? "-")")
        check(arrived.get() == [qwen] && third.wanting == nil, "and then its model starts: \(arrived.get())")

        // Deleted, after one question.
        let model = SplashModel(id: qwen, bytes: 20_320_000_000)
        check(SplashDesk.question(model).contains("20.3 GB") && SplashDesk.question(model).contains("another app that uses it loses it too"), "The question names the size and who else loses it: \(SplashDesk.question(model))")
        check(await third.delete(theirs)?.contains("oMLX’s folder") == true, "One of oMLX's folder is not Splash's to delete")
        check(await rig.engine.change(.load, qwen) == .done, "It runs")
        check(await third.delete(model) == "Splash runs \(qwen) now. Unload it first.", "One that runs stays")
        _ = await rig.engine.change(.unload, qwen)
        try goes(["error": ["kind": "", "message": "\(qwen) is being served: stop it, then remove it"]])
        let refused = await third.delete(model)
        check(refused == "\(qwen) is still here: \(qwen) is being served: stop it, then remove it", "A refusal is said: \(refused ?? "-")")
        check(rig.calls.count { $0.contains("remove") } == 1, "Only the last of them asked Splash")
        try goes([:])
        let gone = await third.delete(model), left = await rig.engine.catalog(for: "claude").models.map(\.id)
        check(gone == nil && left == [gguf], "Deleted, it is off the list: \(gone ?? "") \(left)")
    }

    /// A context window chosen for a model: given as it starts, and the longest that fits offered where it is too long.
    @MainActor private static func splashContexts(_ root: URL) async throws {
        func offers(_ window: Int?) -> [String] { SplashModel(id: qwen, window: window).contexts.map(Catalog.size) }
        check(offers(1_048_576) == ["128K", "256K", "1M"] && offers(262_144) == ["128K", "256K"] && offers(nil) == ["128K", "256K"] && offers(40_960).isEmpty, "Two that an agent can work with, and the whole one where it is longer: \(offers(1_048_576))")
        let rig = try SplashRig(root, "contexts"), folder = root.appendingPathComponent("contexts/coffee-store").path, card = rig.dir.appendingPathComponent("models/" + qwen)
        for each in [folder, card.path] { try fm.createDirectory(atPath: each, withIntermediateDirectories: true) }
        try #"{"text_config":{"max_position_embeddings":1048576}}"#.write(to: card.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        try rig.list(qwen)
        try rig.behave([qwen: ["most": 98_400, "model": ["max_model_len": 81_905, "context_length": 81_905]]])
        var services = inert
        services.activity = { await $0.activity() }
        let state = PickerState(store: Store(root.appendingPathComponent("contexts-config")), handoff: { _ in }, chats: { _ in [] }, fetch: { await $0.catalog(for: $1) }, services: services,
                                engines: { kind, _ in kind == .splash ? rig.engine as any Engine : FakeEngine(kind: kind, answer: { _ in Catalog(state: .offline) }) })
        state.projects = [Project(path: folder)]
        state.path = folder
        state.take(.splash, model: qwen)
        await state.settled()
        check(await splashSoon { rig.server()?.phase == .ready && state.changesElsewhere.isEmpty }, "It runs with what Splash gave it")
        await state.refresh()
        func row() -> ModelChoices.Row? { ModelChoices(state, conversation: nil).rows.first { $0.model == qwen } }
        check(row()?.contexts == [131_072, 262_144, 1_048_576] && row()?.context == nil && state.catalog.model(qwen)?.limit == 81_905, "Its row has the windows to choose from, and Splash's own choice stands: \(String(describing: row()?.contexts))")
        state.choose(context: 262_144, for: qwen)
        check(await splashSoon { state.splashDesk.narrow != nil }, "One that is too long is refused")
        check(state.splashDesk.narrow == .init(model: qwen, asked: 262_144, fits: 98_304, asker: .main) && rig.calls.last?.hasSuffix("--max-context 262144 --port \(rig.engine.port() ?? 0) --offline") == true,
              "with the longest that fits, in whole K, to choose instead: \(String(describing: state.splashDesk.narrow)) \(rig.calls.last ?? "-")")
        check(state.notice == "There is memory for a context window of 96K at the most for \(qwen) now.", "and it is said: \(state.notice)")
        state.choose(context: 98_304, for: qwen)
        check(await splashSoon { rig.server()?.phase == .ready && state.changesElsewhere.isEmpty } && rig.calls.last?.contains("--max-context 98304") == true, "That one starts")
        await state.refresh()
        check(state.catalog.model(qwen)?.limit == 98_304 && row()?.context == 98_304, "and is what the harnesses are told: \(state.catalog.model(qwen)?.limit ?? 0)")
        // A chat whose harness was told the window of before: the bar says that one, and before its next message the harness starts again.
        let made = Shared(0), vibe = OpenChat.still(folder: folder, model: qwen, tool: "vibe", phase: .starting, engine: rig.engine)
        (state.terminals.chatMode.engine, state.terminals.chatMode.trust) = ({ _, _ in made.update { $0 += 1 }; return FakeChatEngine() }, nil)
        state.terminals.add(vibe)
        state.network.set(vibe.id, NetSwitches())
        vibe.beginInChat()
        guard let talk = vibe.conversation else { return check(false, "It begins in the Chat view") }
        check(await splashSoon { vibe.told != nil && talk.running } && vibe.told == 98_304 && made.get() == 1, "Its harness is told the window as it starts: \(vibe.told ?? 0) \(talk.status) \(made.get())")
        state.choose(context: nil, for: qwen)
        check(await splashSoon { rig.calls.last?.contains("--max-context") == false && rig.server()?.phase == .ready && state.changesElsewhere.isEmpty }, "Splash starts again with another")
        await state.refresh()
        check(state.catalog.model(qwen)?.limit == 81_905 && state.harnessWindow(vibe)?.size == 98_304 && state.listedWindow(vibe) == 98_304 && made.get() == 1, "The bar goes on saying what the harness goes by: \(state.harnessWindow(vibe)?.size ?? 0)")
        try await talk.send("Round the total once")
        check(await splashSoon { vibe.told == 81_905 } && made.get() == 2 && state.harnessWindow(vibe)?.size == 81_905, "Before its next message the harness has started again, and knows the new one: \(made.get()) \(vibe.told ?? 0)")
        try? await talk.send("And say so")
        check(made.get() == 2, "Once is enough")
        state.terminals.close(vibe)
        state.choose(context: 98_304, for: qwen)
        check(await splashSoon { rig.calls.last?.contains("--max-context 98304") == true && rig.server()?.phase == .ready && state.changesElsewhere.isEmpty }, "The window from before again")
        // With a chat at work the person is asked.
        let chat = OpenChat.still(folder: folder, model: qwen, tool: "claude", phase: .running, engine: rig.engine)
        state.terminals.add(chat)
        state.network.set(chat.id, NetSwitches())
        chat.loads = true
        let pid = rig.server()?.pid
        state.choose(context: nil, for: qwen)
        check(await splashSoon { state.unloadRequest != nil } && state.unloadRequest?.title == "Start \(qwen) again?" && state.unloadRequest?.act == "Start Again" && rig.server()?.pid == pid, "With a chat at work it asks before it starts again: \(state.unloadRequest?.message ?? "-")")
        chat.loads = false
        state.confirmUnload()
        check(await splashSoon { rig.server().map { $0.pid != pid && $0.phase == .ready } == true && state.changesElsewhere.isEmpty } && rig.calls.last?.contains("--max-context") == false, "Automatic is Splash's own choice again: \(rig.calls.last ?? "-")")
        state.terminals.close(chat)
        _ = await rig.engine.change(.unload, qwen)
    }

    // MARK: The window

    @MainActor private static func splashWindow(_ root: URL) async throws {
        let rig = try SplashRig(root, "window"), folder = root.appendingPathComponent("window/coffee-store").path, docs = root.appendingPathComponent("window/design-system").path
        for each in [folder, docs] { try fm.createDirectory(atPath: each, withIntermediateDirectories: true) }
        try rig.list(qwen, gguf)
        try rig.behave([qwen: ["load": 0.6], gguf: ["load": 0.6]])
        let theirs = Model(id: gguf, alias: "", loaded: true, loading: false, favorite: false, limit: 131_072, reason: "", blocked: false, estimated: false, size: 38 << 30)
        let big = EngineLog(), holds = Shared(0), twin = Shared<Int?>(nil), held = Catalog(state: .ready, models: [Model(id: "Big-30B", alias: "", loaded: true, loading: false, favorite: false, limit: 131_072, reason: "", blocked: false, estimated: false, size: 30 << 30)], engine: "oMLX")
        var services = inert
        services.present = { $0.present() }
        services.load = { await $0.change(.load, $1) }
        services.unload = { await $0.change(.unload, $1) }
        services.activity = { await $0.activity() }
        let state = PickerState(store: Store(root.appendingPathComponent("window-config")), handoff: { _ in }, chats: { _ in [] }, fetch: { await $0.catalog(for: $1) }, services: services,
                                engines: { kind, _ in kind == .splash ? rig.engine as any Engine : FakeEngine(kind: kind, answer: { _ in
                                    if kind == .endpoint, twin.get() != nil { return Catalog(state: .ready, models: [theirs]) }
                                    guard kind == .omlx else { return Catalog(state: .offline) }
                                    var now = held
                                    (now.models[0].loaded, now.models[0].size) = (holds.get() > 0 && !big.all.contains("unload Big-30B"), max(1, holds.get()) << 30)
                                    return now
                                }, log: big, listening: { kind == .endpoint ? twin.get() : nil }) })
        state.projects = [Project(path: folder), Project(path: docs)]
        state.path = folder
        await state.refresh()
        await state.list(rig.engine, for: "claude")
        func panel(_ chat: OpenChat? = nil) -> ModelChoices { ModelChoices(state, chat: chat, conversation: nil) }
        let part = panel().part(.splash)
        check(part?.rows.map(\.model) == [qwen, gguf] && part?.state == "" && part?.rows.allSatisfy { $0.refusal == nil && $0.memory?.unloads == false } == true, "The panel lists Splash's models under its name, each with Load: \(String(describing: part))")
        check(state.engineTitle(.splash) == "Splash", "It is there to choose")

        // Chosen in the field, it starts at once.
        let panels = ChoicePanels()
        state.choose(model: part!.rows[0], nil, nil, panels)
        await state.settled()
        check(state.engine.kind == EngineKind.splash && state.modelID == qwen, "Its model is the project's")
        check(await splashSoon { panel().rows.first { $0.model == qwen }?.busy != nil }, "and loads, without a message")
        check(ModelWord.of(state, nil).sign == .busy, "The field's button says so: \(ModelWord.of(state, nil))")
        check(await splashSoon { rig.server()?.phase == .ready && state.changesElsewhere.isEmpty } && rig.server()?.model == qwen, "until it is there")
        await state.refresh()
        check(panel().held?.rows.contains { $0.model == qwen && $0.memory?.unloads == true } == true, "Then it is in memory now, with Unload")

        // Two chats on two models.
        func chat(_ folder: String, _ model: String, _ activity: ChatActivity?) -> OpenChat {
            let chat = OpenChat.still(folder: folder, model: model, tool: "claude", phase: .running, title: model, activity: activity, engine: rig.engine)
            state.terminals.add(chat)
            state.network.set(chat.id, NetSwitches())
            return chat
        }
        let shop = chat(folder, qwen, nil), next = chat(docs, gguf, nil)
        // One in the Chat view, on a stand-in for its harness, whose turn is open.
        let program = FakeChatEngine(), talk = ChatSessionController(harness: "claude", folder: folder, model: qwen) { _ in program }
        shop.enterChat(talk, resting: false)
        talk.begin()
        check(await splashSoon { talk.running }, "Its program runs")
        try await talk.send("Round the total once")
        check(await splashSoon { talk.status == .working }, "and works on a turn")
        state.setTakesTurns(.splash, false)
        await state.settled()
        check(rig.server()?.model == qwen, "Splash had its model already")
        check(state.splashModels == [qwen, gguf] && state.terminals.turns.on(rig.engine), "On two models chats take turns, whatever is set")
        check(state.terminals.turns.atWork("splash", but: next.id) == [shop.id], "One is at work")
        let refused = await state.splash(next)?()
        check(refused?.contains("one model at a time") == true && refused?.contains("coffee-store") == true && rig.server()?.model == qwen, "A message to the other doesn't end its reply: \(refused ?? "it went")")
        state.start(gguf, on: rig.engine, for: "claude", asks: true)
        check(await splashSoon { state.unloadRequest != nil }, "To choose another model is asked about first")
        check(state.unloadRequest?.title == "Switch Splash to \(gguf)?" && state.unloadRequest?.message == "Splash has one model at a time, and coffee-store is at work with \(qwen). Switching stops that reply." && state.unloadRequest?.act == "Switch",
              "in one sentence: \(state.unloadRequest?.message ?? "-")")
        state.cancelUnload()
        check(rig.server()?.model == qwen && state.changesElsewhere.isEmpty, "Cancelled, all stays")
        state.start(gguf, on: rig.engine, for: "claude", asks: true)
        _ = await splashSoon { state.unloadRequest != nil }
        state.confirmUnload()
        check(await splashSoon { rig.server()?.model == gguf && rig.server()?.phase == .ready }, "Confirmed, it switches")
        check(await splashSoon { state.changesElsewhere.isEmpty }, "and nothing is left on its way")

        // A chat's message brings its own model back once nobody is at work.
        state.terminals.close(shop)
        let again = chat(folder, qwen, nil)
        let went = Task { await state.splash(again)?() }
        check(await splashSoon { again.loads }, "While its model comes, the chat has its turn")
        check(state.terminals.turns.atWork("splash", but: next.id) == [again.id], "and others wait for it")
        let words = await went.value
        check(words == nil && !again.loads && rig.server()?.model == qwen, "The message goes once it is there: \(words ?? "it goes")")
        let count = rig.calls.count, idle = await state.splash(again)?()
        check(idle == nil && rig.calls.count == count, "and the next one at once")
        check(state.splash(OpenChat.still(folder: folder, model: "Big-30B", phase: .running, engine: state.engines(.omlx, state.store))) == nil, "A chat on another engine is let be")

        // Too little memory, by Splash's own word. The other chat kept its turn for the message that was to go.
        check(state.terminals.turns.atWork("splash", but: next.id) == [again.id], "It keeps its turn for its message")
        state.terminals.close(again)
        try rig.behave([gguf: ["failure": ["kind": "host_memory", "message": "x"]]])
        let short = await state.splash(next)?()
        check(short?.hasSuffix("Quitting apps you do not need frees memory.") == true && state.splashDesk.lacking == nil, "Where no other engine holds a model, other apps do: \(short ?? "-")")
        // oMLX has a model, and both don't fit: that is said before anything starts.
        try rig.behave([:])
        holds.set(4_000)
        let before = rig.calls.count, waits = Task { await state.splash(next)?() }
        check(await splashSoon { state.splashDesk.lacking != nil } && next.loads, "The message waits for the answer")
        let asked = state.splashDesk.lacking
        state.declineSplash(gguf)
        let lacks = await waits.value
        check(lacks?.hasSuffix("Unloading Big-30B in oMLX frees 4000 GB.") == true && rig.calls.count == before, "Whose models hold the memory is said, nothing is started, and nothing unloaded: \(lacks ?? "-")")
        check(asked == .init(model: gguf, held: [.init(kind: .omlx, model: "Big-30B", bytes: 4_000 << 30)], asker: .main), "and a button offers to: \(String(describing: asked))")
        // One that leaves room enough: Splash is told how much.
        holds.set(1)
        let fits = await state.splash(next)?(), room = Int(clamping: SplashRoom.most >> 30) - 1
        check(fits == nil && rig.calls.last?.contains("--max-memory \(room)G") == true, "Beside a small one it starts, with a limit: \(fits ?? "") \(rig.calls.last ?? "-")")
        // The custom endpoint may be the address of this very Splash, as somebody has it who started theirs by hand before.
        let own = rig.server()?.port
        twin.set(own)
        await state.list(state.engine(.endpoint), for: "claude")
        check(own != nil && !state.heldBeside(rig.engine).contains { $0.kind == .endpoint }, "Splash's own model isn't in its own way: \(state.heldBeside(rig.engine))")
        twin.set(1)
        check(state.heldBeside(rig.engine).contains { $0.kind == .endpoint && $0.bytes == 38 << 30 }, "while a server at another address is: \(state.heldBeside(rig.engine))")
        twin.set(nil)
        await state.list(state.engine(.endpoint), for: "claude")
        holds.set(4_000)
        for chat in state.terminals.chats { state.terminals.close(chat) }
        _ = await rig.engine.change(.unload, gguf)
        // The person takes it: oMLX's goes, and then Splash starts.
        try rig.behave([:])
        if let asked { state.makeRoom(asked) }
        check(await splashSoon { rig.server()?.model == gguf && rig.server()?.phase == .ready } && big.all.contains("unload Big-30B"), "Pressed, the other goes and Splash has its model: \(big.all)")
        check(await splashSoon { state.changesElsewhere.isEmpty }, "and nothing is left on its way")
        _ = await rig.engine.change(.unload, gguf)

        // Where Splash isn't, one line says so.
        let none = SplashEngine(folder: root, helper: "", given: SplashSite(program: nil, root: nil, runtime: root.appendingPathComponent("none"), models: root, folder: root, log: root))
        let bare = PickerState(store: Store(root.appendingPathComponent("bare-config")), handoff: { _ in }, chats: { _ in [] }, fetch: { await $0.catalog(for: $1) }, services: services,
                               engines: { kind, _ in kind == .splash ? none as any Engine : FakeEngine(kind: kind, answer: { _ in held }) })
        bare.projects = [Project(path: folder)]
        bare.path = folder
        await bare.refresh()
        await bare.list(none, for: "claude")
        let gone = ModelChoices(bare, conversation: nil).part(.splash)
        check(gone?.state == "not installed" && gone?.rows.isEmpty == true && gone?.word == nil && bare.engineTitle(.splash) == "Splash (Not Installed)", "Not installed it is one line: \(String(describing: gone))")
    }
}
