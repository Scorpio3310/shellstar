import SwiftUI
import AppKit
import Synchronization

@main
@MainActor
struct Tests {
    static func check(_ result: Bool, _ label: String) {
        guard result else { fatalError("FAILED: \(label)") }
        print("PASS  \(label)")
    }

    nonisolated static let large = "Qwen4-35B-A3B-oQ6e-mtp", medium = "Qwen3.8-27B-oQ4e-mtp"
    nonisolated static let list = Data(#"""
    {"models":[
      {"id":"Qwen4-35B-A3B-oQ6e-mtp","model_type":"llm","loaded":true,"max_context_window":1048576},
      {"id":"Qwen3.8-27B-oQ4e-mtp","model_alias":"smaller","model_type":"vlm","loaded":true,"max_context_window":262144},
      {"id":"Qwen4-35B-A3B-Dflash2","model_type":"llm","max_context_window":1048576},
      {"id":"mini","model_type":"llm","max_context_window":16384},
      {"id":"embedding","model_type":"embedding"},
      {"id":"helper","is_helper":true},
      {"id":"hidden","is_hidden":true}
    ]}
    """#.utf8)
    nonisolated static let now = Date()
    /// What the stand-in for oMLX answers next. Empty means it does not answer in time.
    nonisolated static let replies = Mutex<[Catalog]>([])
    nonisolated static let sample = [
        Chat(id: "11111111-1111-4111-8111-111111111111", title: "Fix the login redirect loop",
             time: now.addingTimeInterval(-900), model: large, branch: "main", tokens: 300100),
        Chat(id: "22222222-2222-4222-8222-222222222222", title: "Add dark mode to the settings page",
             time: now.addingTimeInterval(-10800), model: medium, branch: "dark-mode", tokens: 86000),
        Chat(id: "33333333-3333-4333-8333-333333333333", title: "Explain the build script",
             time: now.addingTimeInterval(-90000), model: large, branch: "main", tokens: 21500),
        Chat(id: "44444444-4444-4444-8444-444444444444", title: "Write tests for the model catalog",
             time: now.addingTimeInterval(-270000), model: large, branch: "tests", tokens: 143000),
    ]

    static func main() throws {
        let temp = fm.temporaryDirectory.appendingPathComponent("ocl-test-" + UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false)
        if CommandLine.arguments.contains("--render") {
            defer { try? fm.removeItem(at: temp) }
            try render(Store(temp))
            return
        }
        // The checks wait for saves and launches, which finish on the main actor. Keep its run loop turning.
        Task {
            do { try await run(temp) } catch { fatalError("FAILED: \(error)") }
            try? fm.removeItem(at: temp)
            exit(0)
        }
        RunLoop.main.run()
    }

    /// Draws the views off screen. Kept out of a task so that the short run-loop turns below also deliver main-queue work.
    static func render(_ store: Store) throws {
        let result = try Catalog.parse(list, tool: "claude", settings: LocalSettings(), defaultID: large)
        _ = NSApplication.shared
        let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected launch during render") },
                                chats: { _ in sample }, fetch: { _ in fatalError("Unexpected request during render") })
        state.catalog = result
        let stamp = Int(Date().timeIntervalSince1970)
        state.projects = ["claude-omlx-launcher", "design-system", "coffee-store", "studio-site"].enumerated().map {
            Project(path: home + "/Sites/" + $0.element, time: stamp - [120,2040,7200,172800][$0.offset], pinned: $0.offset < 1)
        }
        state.path = state.projects[0].path
        state.saved = [state.path:large]
        state.chats = sample
        func children(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap { children($0) }
        }
        func render<Content: View>(_ root: Content, _ name: String, _ size: CGSize, _ appearance: NSAppearance?) throws {
            let window: NSWindow
            if name.hasPrefix("Projects") {
                window = LauncherWindow.make(root: root, size: size, appearance: appearance)
            } else {
                window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                                  backing: .buffered, defer: false)
                window.appearance = appearance
                window.isReleasedWhenClosed = false
                window.contentView = NSHostingView(rootView: root)
            }
            defer { window.contentViewController = nil; window.close() }
            let view = window.contentView!
            view.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.18))
            window.displayIfNeeded()
            view.layoutSubtreeIfNeeded()
            let output = view.superview ?? view
            let bounds = output.bounds
            let controls = children(output)
            if name.hasPrefix("Projects") {
                let toolbar = window.toolbar?.items ?? []
                if let list = controls.compactMap({ $0 as? NSOutlineView }).first {
                    check(list.selectedRow == 1 && list.numberOfRows == 6, "Pinned and recent sections · " + name)
                }
                // The title is the selected project, not the app's name.
                check(toolbar.count >= 5 && window.title == "claude-omlx-launcher", "Window titled with its project, and a native toolbar · " + name)
                check(controls.contains { $0 is NSSplitView } && controls.contains { $0 is NSOutlineView },
                      "Split view and sidebar list · " + name)
                check(controls.contains { $0 is NSSearchField && $0.bounds.width > 100 },
                      "Sidebar search field · " + name)
            }
            if name.hasPrefix("Models") {
                check(controls.contains { $0 is NSSearchField && $0.bounds.width > 200 }, "Model search field · " + name)
            }
            if name.hasPrefix("Chats") {
                check(controls.contains { $0 is NSSearchField && $0.bounds.width > 200 }
                      && controls.compactMap({ $0 as? NSTableView }).first?.numberOfRows == sample.count,
                      "Chat search field and one row per chat · " + name)
            }
            guard let rep = output.bitmapImageRepForCachingDisplay(in: bounds) else { fatalError() }
            appearance?.performAsCurrentDrawingAppearance { output.cacheDisplay(in: bounds, to: rep) }
            // Off-screen windows do not have a desktop behind their translucent sidebar.
            if let graphics = NSGraphicsContext(bitmapImageRep: rep) {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = graphics
                if NSScreen.screens.isEmpty, let list = controls.compactMap({ $0 as? NSOutlineView }).first {
                    // Cache the source list directly because the glass compositing layer
                    // is transparent when there is no display.
                    let rows = list.bitmapImageRepForCachingDisplay(in: list.bounds)!
                    appearance?.performAsCurrentDrawingAppearance {
                        list.cacheDisplay(in: list.bounds, to: rows)
                        rows.draw(in: list.convert(list.bounds, to: output))
                    }
                }
                appearance?.performAsCurrentDrawingAppearance {
                    NSColor.windowBackgroundColor.setFill()
                    bounds.fill(using: .destinationOver)
                }
                NSGraphicsContext.restoreGraphicsState()
            }
            let data = rep.representation(using: .png, properties: [:])!
            precondition(data.count > 9000, "Blank preview")
            try data.write(to: URL(fileURLWithPath: "build/Preview-" + name + ".png"))
            if name.hasPrefix("Projects") {
                func visibleRows() -> Int? { children(output).compactMap { $0 as? NSOutlineView }.first?.numberOfRows }
                let searchField = children(output).first { $0 is NSSearchField }
                state.search = "coffee-store"
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
                check(visibleRows() == 2 && state.selected?.name == "coffee-store" && window.title == "coffee-store",
                      "Native sidebar and window title follow project search · " + name)
                check(children(output).first { $0 is NSSearchField } === searchField, "Sidebar search stays mounted · " + name)
                state.search = ""
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
                check(visibleRows() == 6, "Clearing search restores both sections · " + name)
                state.path = state.projects[0].path
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            }
        }
        for scheme in [ColorScheme.light, ColorScheme.dark] {
            let suffix = scheme == .light ? "Light" : "Dark"
            let appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
            NSApp.appearance = appearance
            state.show(.projects)
            for size in [LauncherLayout.standard, LauncherLayout.minimum] {
                let compact = size == LauncherLayout.minimum
                try render(PickerView(state: state), "Projects-" + suffix + (compact ? "-Small" : ""), size, appearance)
            }
            state.show(.models)
            try render(ModelBrowser(state: state), "Models-" + suffix, CGSize(width: 520, height: 384), appearance)
            state.show(.chats)
            try render(ChatBrowser(state: state), "Chats-" + suffix, CGSize(width: 560, height: 420), appearance)
            state.show(.projects)
            // Settings is a window of its own now, drawn here at the size that window takes.
            try render(SettingsView(state: state), "Settings-" + suffix, LauncherLayout.settings, appearance)
        }
    }

    static func run(_ temp: URL) async throws {
        let store = Store(temp)
        let one = "/Volumes/Test/My 'app' $1", two = "/Sites/Črna mapa"
        let settings = LocalSettings()
        let result = try Catalog.parse(list, tool: "claude", settings: settings, defaultID: large)
        check(Catalog.healthState(code:503, data:Data(#"{"status":"loading"}"#.utf8)).state == .loading, "503 is loading, not ready")
        check(Catalog.healthState(code:200, data:Data(#"{"status":"error"}"#.utf8)).state == .invalid, "Invalid health")
        check(Catalog.healthState(code:401, data:Data()).state == .auth, "Auth is distinct from an empty list")
        check(Catalog.healthState(code:200, data:Data(#"{"status": "healthy", "default_model": "ok"}"#.utf8)).defaultID == "ok", "Health JSON whitespace")
        check(result.models.count == 4 && result.models.first?.id == large, "Only visible chat models; loaded first")
        check(result.model(large)?.context == "1M" && result.model("smaller")?.context == "256K", "Native limits and aliases")
        check(result.model("mini")?.blocked == true, "Claude Code minimum")
        check(result.model("Qwen4-35B-A3B-Dflash2")?.estimated == true, "Unloaded model estimate")
        var tiers = settings
        tiers.roles = [("Haiku","smaller")]
        let bounded = try Catalog.parse(list, tool:"claude", settings:tiers, defaultID:"")
        check(bounded.model(large)?.limit == 262144 && bounded.model(large)?.reason == "Haiku limit", "Tier minimum")
        check(try Catalog.parse(list, tool:"codex", settings:tiers, defaultID:"").model(large)?.limit == 1048576, "Other tools ignore Claude tiers")
        // One tier model under the minimum blocks every model. The catalog has to say which one and where to change it.
        var small = settings
        small.roles = [("Sonnet",large), ("Haiku","mini")]
        let stuck = try Catalog.parse(list, tool:"claude", settings:small, defaultID:"")
        check(stuck.models.allSatisfy(\.blocked) && ["Haiku", "mini", "16K", "48K", "oMLX settings"].allSatisfy(stuck.issue.contains),
              "A tier model under 48K is named, with its size and where to change it")
        check(try result.issue.isEmpty && bounded.issue.isEmpty
              && Catalog.parse(list, tool:"codex", settings:small, defaultID:"").issue.isEmpty,
              "No tier issue when the tiers are large enough or the tool is not Claude Code")

        // A port that takes connections and never answers stands in for a server that is busy with a long prompt.
        let silent = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                precondition(bind(silent, $0, length) == 0 && listen(silent, 4) == 0 && getsockname(silent, $0, &length) == 0)
            }
        }
        var local = settings
        local.port = Int(UInt16(bigEndian: address.sin_port))
        check(Catalog.failure(URLError(.timedOut)) == .timeout && Catalog.failure(URLError(.cannotConnectToHost)) == .offline,
              "A timeout and a refused connection are different failures")
        let busy = await Catalog.fetch("claude", settings: local)
        check(busy.state == .timeout && busy.message == "oMLX is not responding", "A server that accepts and does not answer is not offline")
        close(silent)
        check(await Catalog.fetch("claude", settings: local).state == .offline, "A refused connection is offline")
        let quiet = PickerState(store: Store(temp.appendingPathComponent("quiet")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _ in replies.withLock { $0.isEmpty ? Catalog(state: .timeout) : $0.removeFirst() } })
        await quiet.refresh()
        check(quiet.catalog.state == .timeout && quiet.status == "oMLX is not responding", "A first check that times out says so")
        replies.withLock { $0 = [result] }
        await quiet.refresh()
        await quiet.refresh()
        await quiet.refresh()
        check(quiet.catalog.state == .ready && !quiet.unresponsive && quiet.status == "Online", "A late answer keeps the last known state")
        await quiet.refresh()
        check(quiet.catalog.models.count == 4 && quiet.unresponsive && quiet.status == "Not responding",
              "Repeated misses are shown without dropping the models")
        replies.withLock { $0 = [Catalog(state: .offline)] }
        await quiet.refresh()
        check(quiet.catalog.state == .offline && !quiet.unresponsive && quiet.status == "Offline", "A refused connection replaces the last known state")
        quiet.starting = true
        quiet.apply(result)
        check(!quiet.starting && quiet.status == "Online", "A healthy answer ends Starting")

        try store.assign(one, model:large)
        try store.assign(two, model:"smaller")
        try store.assign(two, model:"mini")
        check(store.assignments() == [one:large, two:"mini"], "Two independent project models")
        try store.setTerminal(true)
        check(store.terminal, "Terminal preference")
        try store.setTerminal(false)
        check(!store.terminal, "Window preference")
        try store.record(one, time:123, limit:10)
        try store.edit(one, operation:"toggle")
        try store.record(two, time:200, limit:1)
        check(try store.projects().map(\.path) == [one,two], "Pin survives recents limit")
        try store.edit(one, operation:"remove")
        check(try store.projects().map(\.path) == [two], "Remove affects history only")
        try store.edit(one, operation:"restore", restore:(123,0))
        check(try store.projects().first?.pinned == true, "Restore pin")
        try store.record(two, time:150, limit:2)
        check(try store.projects().last?.time == 200, "Out-of-order completion preserves latest launch")
        do { try store.assign("/bad\npath", model: "test"); fatalError() } catch LauncherError.invalid {}

        // A model file that cannot be parsed, and one that cannot be read at all.
        let broken = Store(temp.appendingPathComponent("broken"))
        try fm.createDirectory(at: broken.dir, withIntermediateDirectories: false)
        let garbage = Data(#"{"/a": "model", oops"#.utf8)
        try garbage.write(to: broken.file(Store.models))
        try "5\t\(one)\n".write(to: broken.file("recent-folders"), atomically: true, encoding: .utf8)
        check(broken.assignments().isEmpty && broken.savedModels() == nil, "A damaged model file counts as empty")
        let recovering = PickerState(store: broken, handoff: { _ in }, chats: { _ in [] }, fetch: { _ in result })
        recovering.reload()
        check(recovering.projects.map(\.path) == [one] && recovering.path == one && recovering.saved.isEmpty
              && recovering.notice.contains("saved models"), "The project list still loads, and says the models could not be read")
        func setAside() throws -> [String] {
            try fm.contentsOfDirectory(atPath: broken.dir.path).filter { $0.hasPrefix("project-models.damaged-") }.sorted()
        }
        try broken.assign(one, model: large)
        check(try setAside().count == 1 && Data(contentsOf: broken.file(setAside()[0])) == garbage
              && broken.assignments() == [one:large], "A damaged file is set aside before a new one is written")
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: broken.file(Store.models).path)
        check(broken.assignments().isEmpty && broken.savedModels() == nil, "An unreadable model file counts as empty")
        try broken.assign(two, model: "smaller")
        for name in try setAside() { try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: broken.file(name).path) }
        check(try setAside().count == 2 && setAside().contains { (try? JSONDecoder().decode([String:String].self,
              from: Data(contentsOf: broken.file($0)))) == [one:large] } && broken.assignments() == [two:"smaller"],
              "An unreadable file is moved aside whole, not overwritten")

        let wrapper = temp.appendingPathComponent("command")
        try Terminal.command(script:"/usr/bin/printf", args:["%s",one]).write(to:wrapper, atomically:true, encoding:.utf8)
        let shell = Process(), pipe = Pipe()
        shell.executableURL = URL(fileURLWithPath:"/bin/bash")
        shell.arguments = [wrapper.path]
        shell.standardOutput = pipe
        try shell.run(); shell.waitUntilExit()
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding:.utf8)
        check(output == one && !fm.fileExists(atPath:wrapper.path), "Quoted, single-use Terminal request")
        check(Appearance.system.style == nil && Appearance.light.style?.name == .aqua
              && Appearance.dark.style?.name == .darkAqua, "System, light and dark appearances")
        // Transcripts in the layout Claude Code writes: one compact JSON record per line.
        let claude = temp.appendingPathComponent("claude/projects")
        let work = temp.appendingPathComponent("Črna mapa v1.2")
        try fm.createDirectory(at: work, withIntermediateDirectories: false)
        let actual = String(cString: realpath(work.path, nil))
        check(Sessions.folderName("/Users/a/My App_v1.2/\u{10C}rna") == "-Users-a-My-App-v1-2--rna",
              "Project folder name replaces everything but ASCII letters and digits")
        let folderURL = claude.appendingPathComponent(Sessions.folderName(actual))
        try fm.createDirectory(at: folderURL, withIntermediateDirectories: true)
        func transcript(_ name: String, age: TimeInterval, _ lines: [String]) throws {
            let url = folderURL.appendingPathComponent(name)
            try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
            try fm.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: url.path)
        }
        let typed = #"{"type":"user","entrypoint":"cli","promptSource":"typed","isSidechain":false,"gitBranch":"main","message":{"role":"user","content":"Fix the   login\nredirect"}}"#
        try transcript(sample[0].id + ".jsonl", age: 60, [
            #"{"type":"mode","mode":"default"}"#,
            #"{"type":"user","isMeta":true,"entrypoint":"cli","isSidechain":false,"message":{"role":"user","content":"<local-command-caveat>skip</local-command-caveat>"}}"#,
            typed,
            #"{"type":"api-request-blob","message":{"type":"assistant","model":"decoy"},"note":{"type":"ai-title","aiTitle":"decoy"}}"#,
            #"{"type":"ai-title","aiTitle":"First title"}"#,
            #"{"type":"assistant","isSidechain":false,"gitBranch":"main","message":{"model":"Qwen4-35B-A3B-oQ6e-mtp","usage":{"input_tokens":10,"cache_creation_input_tokens":20,"cache_read_input_tokens":300000,"output_tokens":70}}}"#,
            #"{"type":"ai-title","aiTitle":"Fix login redirect"}"#,
            #"{"type":"assistant","isSidechain":false,"message":{"model":"<synthetic>","usage":{"input_tokens":1}}}"#,
            #"{"type":"api-request-blob","message":{"type":"assistant","model":"decoy"},"note":{"type":"ai-title","aiTitle":"decoy"}}"#,
        ])
        try transcript(sample[1].id + ".jsonl", age: 600, [
            #"{"type":"user","entrypoint":"cli","toolUseResult":{},"message":{"role":"user","content":[{"type":"tool_result","content":"x"}]}}"#,
            #"{"type":"user","entrypoint":"cli","message":{"role":"user","content":[{"type":"text","text":"Add dark mode"}]}}"#,
        ])
        try transcript(sample[2].id + ".jsonl", age: 30, [
            typed, #"{"type":"ai-title","aiTitle":"Generated"}"#, #"{"type":"custom-title","customTitle":"Named by me"}"#,
            #"{"type":"ai-title","aiTitle":"Generated again"}"#,
        ])
        try transcript(sample[3].id + ".jsonl", age: 10, [
            #"{"type":"user","entrypoint":"claude-desktop","promptSource":"sdk","message":{"role":"user","content":"From the desktop app"}}"#,
            #"{"type":"ai-title","aiTitle":"Desktop session"}"#,
        ])
        try transcript("55555555-5555-4555-8555-555555555555.jsonl", age: 5, [#"{"type":"mode","mode":"default"}"#])
        try transcript("agent-abc123.jsonl", age: 5, [typed])
        try transcript(sample[0].id + ".orphaned-1.jsonl", age: 5, [typed])
        try transcript(sample[0].id + ".desktop-released.json", age: 5, ["{}"])
        try fm.createDirectory(at: folderURL.appendingPathComponent(sample[0].id + "/subagents"), withIntermediateDirectories: true)
        let found = Sessions.list(for: work.path, in: claude)
        check(found.map(\.id) == [sample[2].id, sample[0].id, sample[1].id],
              "Only terminal chats with a turn are listed, newest first")
        check(found.map(\.title) == ["Named by me", "Fix login redirect", "Add dark mode"],
              "Your title, then the generated title, then the first prompt")
        check(found[1].model == large && found[1].tokens == 300100 && found[1].branch == "main" && found[1].size == "293K",
              "Model, branch and size come from the last real reply")
        check(found[2].model.isEmpty && found[2].tokens == 0, "A chat without a reply still resumes")
        try transcript(sample[1].id + ".jsonl", age: 0, [typed, #"{"type":"custom-title","customTitle":"Renamed"}"#])
        check(Sessions.list(for: work.path, in: claude).first?.title == "Renamed", "A changed transcript is read again")
        check(Sessions.list(for: temp.appendingPathComponent("Nowhere").path, in: claude).isEmpty, "A folder without chats is empty")

        var commands: [[String]] = []
        // The catalog is handed in, so no check here can reach the real oMLX or its settings.
        let picker = PickerState(store: store, handoff: { commands.append($0) }, chats: { _ in sample }, fetch: { _ in result })
        let project = temp.appendingPathComponent("Demo")
        try fm.createDirectory(at: project, withIntermediateDirectories:false)
        picker.catalog = result
        picker.choose(project.path)
        @discardableResult
        func send(_ letter: String, _ code: UInt16 = 0, focus: KeyFocus = .window, voiceOver: Bool = false,
                  repeated: Bool = false) async -> Bool {
            let event = NSEvent.keyEvent(with:.keyDown, location:.zero, modifierFlags:[], timestamp:0,
                                        windowNumber:0, context:nil, characters:letter, charactersIgnoringModifiers:letter,
                                        isARepeat:repeated, keyCode:code)!
            let handled = picker.key(event, focus: focus, voiceOver: voiceOver)
            await picker.settled()
            return handled
        }
        await send("\r",36)
        check(picker.pendingLaunch && picker.screen == .models && commands.isEmpty, "First launch waits for model choice")
        await send("\r",36)
        check(commands.last == ["--native","new",project.path,large], "Quick window Enter launches new chat")
        await send("m")
        await send("",125)
        await send("\r",36)
        check(commands.count == 1 && picker.chosen?.context == "256K", "M changes only the model")
        await send("c")
        check(commands.last == ["--native","continue",project.path,medium], "Quick window C continues the last chat")
        picker.chats = sample
        await send("r")
        check(picker.screen == .chats && picker.highlightedChat == sample[0].id && commands.count == 2,
              "R lists earlier chats without launching")
        check(picker.oversized(sample[0]) && !picker.oversized(sample[1]), "A chat larger than the model's window is flagged")
        await send("1")
        check(picker.screen == .chats && commands.count == 2, "Digits do not resume a chat")
        await send("/")
        await send("c")
        picker.chatSearch = "dark"
        check(picker.chatSearching && picker.chatOptions.map(\.id) == [sample[1].id]
              && picker.highlightedChat == sample[1].id && commands.count == 2, "Chat search filters by title, model or branch")
        await send("", 53)
        check(picker.screen == .chats && picker.chatSearch.isEmpty && !picker.chatSearching, "Escape clears only chat search")
        await send("", 126)
        check(picker.highlightedChat == sample[3].id, "Arrow keys wrap around the chat list")
        await send("", 125)
        await send("", 125)
        await send("\r", 36)
        check(commands.last == ["--native","resume",project.path,medium,sample[1].id]
              && picker.screen == .projects, "Return resumes the highlighted chat by its session id")
        await send("r")
        await send("", 53)
        check(picker.screen == .projects && commands.count == 3, "Escape closes the chat list")
        picker.searching = true
        await send("c")
        check(commands.count == 3, "Typing a search does not run commands")
        picker.searching = false
        picker.setMode(true)
        await picker.settled()
        check(store.terminal && picker.terminal, "Quick window preference is shared")
        picker.choose(project.path)
        check(picker.modelID == medium, "Reload restores selection")
        // Settings used to be a sheet over the window. The sheets that remain behave the same way.
        picker.show(.chats)
        picker.select(Project(path: project.path))
        check(picker.screen == .projects && commands.count == 3, "Choosing a project behind a sheet closes the sheet without launching")
        picker.saved[project.path] = "removed-model"
        picker.launch("new")
        check(picker.screen == .models && commands.count == 3, "Removed model reopens picker")
        await send("", 53)
        check(!picker.pendingLaunch && picker.screen == .projects && commands.count == 3, "Cancel stops a pending launch")
        picker.search = "Demo"
        picker.pickModel(large)
        await picker.settled()
        check(picker.modelID == large && picker.screen == .projects && commands.count == 3,
              "Menu changes a model in place without launching")
        check(store.assignments()[project.path] == large && picker.search == "Demo",
              "Menu persists the model and preserves the project search")
        picker.pickModel("mini")
        picker.pickModel("removed-model")
        await picker.settled()
        check(picker.modelID == large, "Menu ignores blocked or removed models")
        await send("m")
        await send("/")
        await send("1")
        check(picker.screen == .models && picker.modelSearching && picker.modelID == large,
              "Model search protects number shortcuts")
        picker.modelSearch = "smaller"
        check(picker.options.count == 1 && picker.highlightedModel == medium
              && picker.matches.count == 1 && picker.search == "Demo", "Independent project and model filters")
        await send("", 53)
        check(picker.screen == .models && picker.modelSearch.isEmpty && !picker.modelSearching,
              "Escape clears only model search")
        picker.modelSearch = "mini"
        await send("\r", 36)
        check(picker.screen == .models && picker.highlightedModel.isEmpty && commands.count == 3,
              "A blocked result cannot launch via Return")
        picker.show(.projects)
        check(picker.search == "Demo" && picker.modelSearch.isEmpty, "Dismissal restores the filtered sidebar")
        picker.saved[project.path] = "removed-model"
        picker.resume(sample[2])
        check(picker.screen == .models && picker.pendingLaunch && commands.count == 3, "Resume waits for a model when the saved one is gone")
        picker.pickModel(large)
        await picker.settled()
        check(commands.last == ["--native","resume",project.path,large,sample[2].id], "The chosen chat resumes after the model is picked")
        picker.resume(Chat(id: sample[0].id, title: "Stale", time: now))
        await picker.settled()
        check(commands.count == 4, "A chat that is no longer listed cannot be resumed")

        // Keys that belong to something else: an input method, a focused control, VoiceOver.
        picker.search = ""
        let field = NSTextView()
        check(KeyFocus(field) == .text && KeyFocus(NSPopUpButton()) == .control && KeyFocus(NSOutlineView()) == .window
              && KeyFocus(nil) == .window, "Text fields, controls and lists are told apart")
        field.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        check(KeyFocus(field) == .composing, "Marked text means an input method is composing")
        picker.search = "De"
        let composing = [await send("\r", 36, focus: .composing), await send("", 125, focus: .composing),
                         await send("", 53, focus: .composing), await send("c", focus: .composing)]
        check(composing == [false, false, false, false] && commands.count == 4 && picker.search == "De" && picker.path == project.path,
              "Return, arrows, Escape and letters go to an input method that is composing")
        picker.search = ""
        let focused = [await send("\r", 36, focus: .control), await send("", 125, focus: .control), await send("c", focus: .control)]
        check(focused == [false, false, false] && commands.count == 4 && picker.path == project.path,
              "A focused control keeps Return, the arrows and letters")
        let spoken = [await send("c", voiceOver: true), await send("m", voiceOver: true), await send("2", voiceOver: true)]
        check(spoken == [false, false, false] && commands.count == 4 && picker.screen == .projects && picker.path == project.path,
              "With VoiceOver on, letters and digits are not commands")
        await send("\r", 36, repeated: true)
        await send("c", repeated: true)
        check(commands.count == 4, "A held key does not start a second chat")
        await send("\r", 36, voiceOver: true)
        check(commands.last == ["--native","new",project.path,large] && commands.count == 5, "Return still starts a chat with VoiceOver on")
        picker.launch("new")
        picker.launch("new")
        await picker.settled()
        check(commands.count == 6, "A second request while Terminal is being opened is ignored")

        // Dropped and opened items.
        let drops = temp.appendingPathComponent("Drops"), inner = drops.appendingPathComponent("Folder")
        try fm.createDirectory(at: inner, withIntermediateDirectories: true)
        let note = inner.appendingPathComponent("note.txt")
        try "x".write(to: note, atomically: true, encoding: .utf8)
        let link = drops.appendingPathComponent("Link"), noteLink = drops.appendingPathComponent("Note link")
        try fm.createSymbolicLink(at: link, withDestinationURL: inner)
        try fm.createSymbolicLink(at: noteLink, withDestinationURL: note)
        let alias = drops.appendingPathComponent("Folder alias"), noteAlias = drops.appendingPathComponent("Note alias")
        try URL.writeBookmarkData(inner.bookmarkData(options: .suitableForBookmarkFile), to: alias)
        try URL.writeBookmarkData(note.bookmarkData(options: .suitableForBookmarkFile), to: noteAlias)
        let package = drops.appendingPathComponent("Tool.app")
        try fm.createDirectory(at: package.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        func real(_ path: String?) -> String? { path.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path } }
        check(projectFolder(inner) == inner.path && projectFolder(note) == inner.path, "A folder is itself and a file stands for the folder around it")
        check(projectFolder(link) == link.path && projectFolder(noteLink) == drops.path, "A symlink keeps its own path")
        check(real(projectFolder(alias)) == real(inner.path) && real(projectFolder(noteAlias)) == real(inner.path),
              "A Finder alias is followed to its target")
        check(projectFolder(package) == drops.path, "A package such as an app counts as a file")
        let dangling = drops.appendingPathComponent("Dangling")
        try fm.createSymbolicLink(atPath: dangling.path, withDestinationPath: drops.appendingPathComponent("gone").path)
        check(projectFolder(URL(string: "https://example.com/project")!) == nil && projectFolder(dangling) == nil
              && projectFolder(drops.appendingPathComponent("gone")) == nil, "Web links and missing items are not projects")
        check(!picker.open([URL(string: "https://example.com/project")!]) && picker.path == project.path && picker.notice.isEmpty,
              "A dropped web link is refused and changes nothing")
        check(!picker.open([dangling]) && picker.notice == LauncherError.missing.rawValue, "A dropped item that is gone says so")
        check(picker.open([note, inner, package, link], launch: true) && picker.path == inner.path
              && picker.projects.prefix(3).map(\.path) == [inner.path, drops.path, link.path] && commands.count == 6,
              "Several dropped items are all listed, the first is selected, and none is started")
        check(picker.open([package], launch: true) && picker.path == drops.path && picker.screen == .models && picker.pendingLaunch,
              "One item dropped on the icon goes on to launch")
        picker.show(.projects)

        // A digit selects. Return starts.
        let other = temp.appendingPathComponent("Other")
        try fm.createDirectory(at: other, withIntermediateDirectories: false)
        picker.open([project, other])
        check(picker.matches.prefix(2).map(\.path) == [project.path, other.path] && picker.path == project.path, "Two folders are listed in the order given")
        await send("2")
        check(picker.path == other.path && commands.count == 6 && picker.screen == .projects, "A digit selects that project and starts nothing")
        await send("\r", 36)
        await send("2")
        check(picker.screen == .models && picker.highlightedModel == medium && picker.modelID.isEmpty && commands.count == 6,
              "A digit highlights that model and picks nothing")
        await send("4")
        check(picker.highlightedModel == medium, "A digit skips a blocked model")
        await send("\r", 36)
        check(commands.last == ["--native","new",other.path,medium] && commands.count == 7, "Return picks the model and launches")

        // The Terminal menu changes the shared files through its own helper process.
        let outside = Store(temp)
        try outside.record(other.path, time: 999, limit: 10)
        try outside.edit(other.path, operation: "toggle")
        try outside.assign(project.path, model: medium)
        try outside.setTerminal(false)
        check(picker.selected?.pinned == false && picker.saved[project.path] == large && picker.terminal, "Nothing changes until the files are read again")
        await picker.sync()
        check(picker.projects.first { $0.path == other.path }?.pinned == true && picker.saved[project.path] == medium && !picker.terminal,
              "Pins, recents, models and the interface changed elsewhere are picked up")
        picker.saved["/marker"] = "kept"
        await picker.sync()
        check(picker.saved["/marker"] == "kept", "Unchanged files are not read again")
        let third = temp.appendingPathComponent("Third")
        try fm.createDirectory(at: third, withIntermediateDirectories: false)
        try outside.record(third.path, time: 1000, limit: 10)
        await picker.sync()
        picker.select(Project(path: third.path))
        picker.show(.models)
        try outside.edit(third.path, operation: "remove")
        await picker.sync()
        check(picker.screen == .projects && picker.selected != nil && picker.path != third.path,
              "A sheet closes when its project is removed elsewhere, instead of acting on the next one")

        // A lock held by another process: the wait is bounded and happens off the main thread.
        let impatient = Store(temp, patience: .milliseconds(300))
        let holder = open(store.file("state.lock").path, O_CREAT | O_RDWR, 0o600)
        precondition(holder >= 0 && flock(holder, LOCK_EX) == 0)
        let clock = ContinuousClock()
        var refused = false
        let waited = clock.measure {
            do { try impatient.setTerminal(true) } catch LauncherError.locked { refused = true } catch {}
        }
        check(refused && waited >= .milliseconds(300) && waited < .seconds(2) && !store.terminal, "A lock held elsewhere is given up on after a bounded wait")
        let blocked = PickerState(store: impatient, handoff: { commands.append($0) }, chats: { _ in sample }, fetch: { _ in result })
        blocked.catalog = result
        blocked.choose(project.path)
        let returned = clock.measure { blocked.pickModel(large); blocked.setMode(true); blocked.edit(Project(path: project.path), remove: false) }
        check(returned < .milliseconds(100), "Saving never waits for the lock on the main thread")
        await blocked.settled()
        check(blocked.notice == LauncherError.locked.rawValue && blocked.settingsNotice == LauncherError.locked.rawValue
              && blocked.modelID == medium && !blocked.terminal && blocked.selected?.pinned == false,
              "A save that cannot get the lock is reported and changes nothing")
        precondition(flock(holder, LOCK_UN) == 0)
        close(holder)
        blocked.pickModel(large)
        await blocked.settled()
        check(blocked.modelID == large && store.assignments()[project.path] == large, "The same save works once the lock is free")
        if let item = blocked.projects.first(where: { $0.path == other.path }) { blocked.edit(item, remove: true) }
        await blocked.settled()
        let again = open(store.file("state.lock").path, O_RDWR)
        precondition(again >= 0 && flock(again, LOCK_EX) == 0 && blocked.undoManager.canUndo)
        blocked.undoManager.undo()
        await blocked.settled()
        check(blocked.undoManager.canUndo && blocked.notice == LauncherError.locked.rawValue
              && !blocked.projects.contains { $0.path == other.path }, "An undo that cannot get the lock is still on offer")
        close(again)
        blocked.undoManager.undo()
        await blocked.settled()
        check(blocked.projects.first { $0.path == other.path }?.pinned == true && !blocked.undoManager.canUndo,
              "The same undo works once the lock is free")

        // One window per settings folder.
        var first = WindowClaim.take(store)
        check(first != nil && WindowClaim.take(store) == nil && WindowClaim.owner(store) == getpid(),
              "A second window for the same settings is refused and told who has the first")
        check(WindowClaim.take(Store(temp.appendingPathComponent("demo"))) != nil, "Other settings, such as the demo's, get a window of their own")
        first = nil
        check(WindowClaim.take(store) != nil, "The claim ends with the window that held it")

        // The menu bar.
        final class Target: NSObject { @objc func run(_ sender: NSMenuItem) {} }
        let target = Target()
        let menus = MainMenu.make(target: target, action: #selector(Target.run(_:)))
        func leaves(_ menu: NSMenu) -> [NSMenuItem] {
            menu.items.flatMap { $0.submenu.map(leaves) ?? ($0.isSeparatorItem ? [] : [$0]) }
        }
        let items = leaves(menus.bar), ours = items.filter { $0.action == #selector(Target.run(_:)) }
        func shortcut(_ title: String) -> String? {
            items.first { $0.title == title }.map { item in
                let flags = item.keyEquivalentModifierMask
                return (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
                    + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "") + item.keyEquivalent.uppercased()
            }
        }
        check(menus.bar.items.map(\.title) == ["Claude oMLX", "File", "Edit", "View", "Project", "Window", "Help"],
              "Menus in the standard order")
        check(ours.map(\.tag).sorted() == Command.allCases.map(\.rawValue).sorted() && ours.allSatisfy { $0.target === target },
              "Every command is in the menu bar exactly once")
        let keyed = items.filter { !$0.keyEquivalent.isEmpty }.map { "\($0.keyEquivalentModifierMask.rawValue) \($0.keyEquivalent)" }
        check(Set(keyed).count == keyed.count, "No two menu items share a shortcut")
        check(shortcut("Settings…") == "⌘," && shortcut("New Chat") == "⌘N" && shortcut("Open Folder…") == "⌘O"
              && shortcut("Close Window") == "⌘W" && shortcut("Find") == "⌘F" && shortcut("Quit Claude oMLX") == "⌘Q"
              && shortcut("Minimize") == "⌘M" && shortcut("Hide Sidebar") == "⌃⌘S" && shortcut("Undo") == "⌘Z",
              "Standard commands have their standard shortcuts")
        check(["About Claude oMLX", "Continue Last Chat", "Resume…", "Open Terminal Menu", "Change Model…", "Pin", "Show in Finder",
               "Remove from History", "Reload", "Hide Others", "Zoom", "Bring All to Front", "Enter Full Screen"]
            .allSatisfy { title in items.contains { $0.title == title } }, "Window commands have menu items")

        picker.select(Project(path: project.path))
        check(Command.allCases.allSatisfy(picker.enabled), "With a project, a model and oMLX, every command is enabled")
        picker.show(.models)
        check(Command.allCases.filter(picker.enabled) == [.find, .reload, .settings], "A sheet leaves only Find, Reload and Settings enabled")
        picker.perform(.newChat)
        picker.perform(.find)
        await picker.settled()
        check(picker.modelSearching && commands.count == 7, "Find goes to the sheet's search, and a disabled command does nothing")
        picker.show(.projects)
        picker.apply(Catalog(state: .offline))
        check(!([.newChat, .continueChat, .resume] as [Command]).contains(where: picker.enabled) && picker.enabled(.changeModel)
              && picker.enabled(.openFolder), "Without oMLX no chat can start")
        picker.apply(result)
        picker.tool = "codex"
        check(picker.enabled(.newChat) && !picker.enabled(.continueChat) && !picker.enabled(.resume)
              && picker.title(.newChat) == "Launch codex", "Continue and Resume belong to Claude Code")
        picker.tool = "claude"
        picker.search = "no such project"
        check(picker.selected == nil && !([.newChat, .changeModel, .pin, .showInFinder, .remove] as [Command]).contains(where: picker.enabled)
              && picker.enabled(.openFolder), "Without a project only Open Folder and the window commands remain")
        picker.search = ""
        picker.select(Project(path: project.path))
        check(picker.title(.pin) == "Pin" && picker.title(.sidebar) == "Hide Sidebar" && picker.title(.newChat) == "New Chat",
              "Menu titles describe what the command will do")
        picker.perform(.pin)
        await picker.settled()
        check(try picker.selected?.pinned == true && picker.title(.pin) == "Unpin"
              && store.projects().contains { $0.path == project.path && $0.pinned }, "Pin from the menu pins and becomes Unpin")
        picker.perform(.pin)
        picker.perform(.sidebar)
        await picker.settled()
        check(picker.selected?.pinned == false && picker.columns == .detailOnly && picker.title(.sidebar) == "Show Sidebar",
              "Hide Sidebar hides it and becomes Show Sidebar")
        picker.perform(.find)
        check(picker.columns == .all && picker.searching, "Find shows the sidebar again and focuses its search")
        picker.searching = false
        var settingsOpened = 0
        picker.openSettings = { settingsOpened += 1 }
        picker.perform(.settings)
        await send(",")
        check(settingsOpened == 2, "Settings opens from the menu and from the comma key")
        picker.perform(.newChat)
        picker.perform(.continueChat)
        await picker.settled()
        check(commands.last == ["--native","new",project.path,large] && commands.count == 8, "New Chat from the menu launches once")
        picker.perform(.resume)
        check(picker.screen == .chats, "Resume from the menu lists the chats")
        picker.show(.projects)

        // Removing a project can be undone from Edit > Undo, the Undo link and U.
        picker.select(Project(path: other.path))
        picker.perform(.remove)
        await picker.settled()
        check(!picker.projects.contains { $0.path == other.path } && picker.undoManager.canUndo
              && picker.undoManager.undoMenuItemTitle == "Undo Remove from History", "Remove from History can be undone from the Edit menu")
        picker.undoManager.undo()
        await picker.settled()
        check(picker.projects.first { $0.path == other.path }?.pinned == true && picker.path == other.path
              && !picker.undoManager.canUndo, "Edit > Undo restores the project and its pin")
        picker.perform(.remove)
        await picker.settled()
        await send("u")
        check(picker.projects.contains { $0.path == other.path } && !picker.undoManager.canUndo && picker.notice.isEmpty,
              "U restores it too, and leaves nothing to undo twice")
    }
}
