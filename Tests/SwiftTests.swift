import SwiftUI
import AppKit

@main
struct Tests {
    static func check(_ result: Bool, _ label: String) {
        guard result else { fatalError("FAILED: \(label)") }
        print("PASS  \(label)")
    }

    @MainActor static func main() throws {
        let temp = fm.temporaryDirectory.appendingPathComponent("ocl-test-" + UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: temp) }
        let store = Store(temp)
        let one = "/Volumes/Test/My 'app' $1", two = "/Sites/Črna mapa"
        let list = Data(#"""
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
        let settings = LocalSettings()
        let main = "Qwen4-35B-A3B-oQ6e-mtp"
        let result = try Catalog.parse(list, tool: "claude", settings: settings, defaultID: main)
        let now = Date()
        let sample = [
            Chat(id: "11111111-1111-4111-8111-111111111111", title: "Fix the login redirect loop",
                 time: now.addingTimeInterval(-900), model: main, branch: "main", tokens: 300100),
            Chat(id: "22222222-2222-4222-8222-222222222222", title: "Add dark mode to the settings page",
                 time: now.addingTimeInterval(-10800), model: "Qwen3.8-27B-oQ4e-mtp", branch: "dark-mode", tokens: 86000),
            Chat(id: "33333333-3333-4333-8333-333333333333", title: "Explain the build script",
                 time: now.addingTimeInterval(-90000), model: main, branch: "main", tokens: 21500),
            Chat(id: "44444444-4444-4444-8444-444444444444", title: "Write tests for the model catalog",
                 time: now.addingTimeInterval(-270000), model: main, branch: "tests", tokens: 143000),
        ]
        if CommandLine.arguments.contains("--render") {
            _ = NSApplication.shared
            let state = PickerState(store: store, handoff: { _ in fatalError("Unexpected launch during render") },
                                    chats: { _ in sample })
            state.catalog = result
            let stamp = Int(Date().timeIntervalSince1970)
            state.projects = ["claude-omlx-launcher", "design-system", "coffee-store", "studio-site"].enumerated().map {
                Project(path: home + "/Sites/" + $0.element, time: stamp - [120,2040,7200,172800][$0.offset], pinned: $0.offset < 1)
            }
            state.path = state.projects[0].path
            state.saved = [state.path:main]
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
                    check(toolbar.count >= 5 && window.title == "Claude × oMLX", "Native title and window toolbar · " + name)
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
                    check(visibleRows() == 2 && state.selected?.name == "coffee-store",
                          "Native sidebar follows project search · " + name)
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
                state.show(.preferences)
                try render(SettingsView(state: state), "Settings-" + suffix, CGSize(width: 468, height: 360), appearance)
            }
            return
        }
        check(Catalog.healthState(code:503, data:Data(#"{"status":"loading"}"#.utf8)).state == .loading, "503 is loading, not ready")
        check(Catalog.healthState(code:200, data:Data(#"{"status":"error"}"#.utf8)).state == .invalid, "Invalid health")
        check(Catalog.healthState(code:401, data:Data()).state == .auth, "Auth is distinct from an empty list")
        check(Catalog.healthState(code:200, data:Data(#"{"status": "healthy", "default_model": "ok"}"#.utf8)).defaultID == "ok", "Health JSON whitespace")
        check(result.models.count == 4 && result.models.first?.id == main, "Only visible chat models; loaded first")
        check(result.model(main)?.context == "1M" && result.model("smaller")?.context == "256K", "Native limits and aliases")
        check(result.model("mini")?.blocked == true, "Claude Code minimum")
        check(result.model("Qwen4-35B-A3B-Dflash2")?.estimated == true, "Unloaded model estimate")
        var tiers = settings
        tiers.roles = [("Haiku","smaller")]
        let bounded = try Catalog.parse(list, tool:"claude", settings:tiers, defaultID:"")
        check(bounded.model(main)?.limit == 262144 && bounded.model(main)?.reason == "Haiku limit", "Tier minimum")
        check(try Catalog.parse(list, tool:"codex", settings:tiers, defaultID:"").model(main)?.limit == 1048576, "Other tools ignore Claude tiers")
        try store.assign(one, model:main)
        try store.assign(two, model:"smaller")
        try store.assign(two, model:"mini")
        check(try store.assignments() == [one:main, two:"mini"], "Two independent project models")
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
        let wrapper = temp.appendingPathComponent("command")
        try Terminal.command(script:"/usr/bin/printf", args:["%s",one]).write(to:wrapper, atomically:true, encoding:.utf8)
        let run = Process(), pipe = Pipe()
        run.executableURL = URL(fileURLWithPath:"/bin/bash")
        run.arguments = [wrapper.path]
        run.standardOutput = pipe
        try run.run(); run.waitUntilExit()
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
        check(found[1].model == main && found[1].tokens == 300100 && found[1].branch == "main" && found[1].size == "293K",
              "Model, branch and size come from the last real reply")
        check(found[2].model.isEmpty && found[2].tokens == 0, "A chat without a reply still resumes")
        try transcript(sample[1].id + ".jsonl", age: 0, [typed, #"{"type":"custom-title","customTitle":"Renamed"}"#])
        check(Sessions.list(for: work.path, in: claude).first?.title == "Renamed", "A changed transcript is read again")
        check(Sessions.list(for: temp.appendingPathComponent("Nowhere").path, in: claude).isEmpty, "A folder without chats is empty")
        var commands: [[String]] = []
        let picker = PickerState(store: store, handoff: { commands.append($0) }, chats: { _ in sample })
        let project = temp.appendingPathComponent("Demo")
        try fm.createDirectory(at: project, withIntermediateDirectories:false)
        picker.catalog = result
        picker.choose(project.path)
        func send(_ letter: String, _ code: UInt16 = 0) {
            let event = NSEvent.keyEvent(with:.keyDown, location:.zero, modifierFlags:[], timestamp:0,
                                        windowNumber:0, context:nil, characters:letter, charactersIgnoringModifiers:letter,
                                        isARepeat:false, keyCode:code)!
            _ = picker.key(event)
        }
        send("\r",36)
        check(picker.pendingLaunch && picker.screen == .models && commands.isEmpty, "First launch waits for model choice")
        send("\r",36)
        check(commands.last == ["--native","new",project.path,main], "Quick window Enter launches new chat")
        send("m")
        send("",125)
        send("\r",36)
        check(commands.count == 1 && picker.chosen?.context == "256K", "M changes only the model")
        send("c")
        check(commands.last == ["--native","continue",project.path,"Qwen3.8-27B-oQ4e-mtp"], "Quick window C continues the last chat")
        picker.chats = sample
        send("r")
        check(picker.screen == .chats && picker.highlightedChat == sample[0].id && commands.count == 2,
              "R lists earlier chats without launching")
        check(picker.oversized(sample[0]) && !picker.oversized(sample[1]), "A chat larger than the model's window is flagged")
        send("1")
        check(picker.screen == .chats && commands.count == 2, "Digits do not resume a chat")
        send("/")
        send("c")
        picker.chatSearch = "dark"
        check(picker.chatSearching && picker.chatOptions.map(\.id) == [sample[1].id]
              && picker.highlightedChat == sample[1].id && commands.count == 2, "Chat search filters by title, model or branch")
        send("", 53)
        check(picker.screen == .chats && picker.chatSearch.isEmpty && !picker.chatSearching, "Escape clears only chat search")
        send("", 126)
        check(picker.highlightedChat == sample[3].id, "Arrow keys wrap around the chat list")
        send("", 125)
        send("", 125)
        send("\r", 36)
        check(commands.last == ["--native","resume",project.path,"Qwen3.8-27B-oQ4e-mtp",sample[1].id]
              && picker.screen == .projects, "Return resumes the highlighted chat by its session id")
        send("r")
        send("", 53)
        check(picker.screen == .projects && commands.count == 3, "Escape closes the chat list")
        picker.searching = true
        send("c")
        check(commands.count == 3, "Typing a search does not run commands")
        picker.searching = false
        picker.setMode(true)
        check(store.terminal, "Quick window preference is shared")
        picker.choose(project.path)
        check(picker.modelID == "Qwen3.8-27B-oQ4e-mtp", "Reload restores selection")
        picker.show(.preferences)
        picker.select(Project(path: project.path))
        check(picker.screen == .projects && commands.count == 3, "Switching from settings selects the project without launching")
        picker.saved[project.path] = "removed-model"
        picker.launch("new")
        check(picker.screen == .models && commands.count == 3, "Removed model reopens picker")
        send("", 53)
        check(!picker.pendingLaunch && picker.screen == .projects && commands.count == 3, "Cancel stops a pending launch")
        picker.search = "Demo"
        picker.pickModel(main)
        check(picker.modelID == main && picker.screen == .projects && commands.count == 3,
              "Menu changes a model in place without launching")
        check(try store.assignments()[project.path] == main && picker.search == "Demo",
              "Menu persists the model and preserves the project search")
        picker.pickModel("mini")
        picker.pickModel("removed-model")
        check(picker.modelID == main, "Menu ignores blocked or removed models")
        send("m")
        send("/")
        send("1")
        check(picker.screen == .models && picker.modelSearching && picker.modelID == main,
              "Model search protects number shortcuts")
        picker.modelSearch = "smaller"
        check(picker.options.count == 1 && picker.highlightedModel == "Qwen3.8-27B-oQ4e-mtp"
              && picker.matches.count == 1 && picker.search == "Demo", "Independent project and model filters")
        send("", 53)
        check(picker.screen == .models && picker.modelSearch.isEmpty && !picker.modelSearching,
              "Escape clears only model search")
        picker.modelSearch = "mini"
        send("\r", 36)
        check(picker.screen == .models && picker.highlightedModel.isEmpty && commands.count == 3,
              "A blocked result cannot launch via Return")
        picker.show(.projects)
        check(picker.search == "Demo" && picker.modelSearch.isEmpty, "Dismissal restores the filtered sidebar")
        picker.saved[project.path] = "removed-model"
        picker.resume(sample[2])
        check(picker.screen == .models && picker.pendingLaunch && commands.count == 3, "Resume waits for a model when the saved one is gone")
        picker.pickModel(main)
        check(commands.last == ["--native","resume",project.path,main,sample[2].id], "The chosen chat resumes after the model is picked")
        picker.resume(Chat(id: sample[0].id, title: "Stale", time: now))
        check(commands.count == 4, "A chat that is no longer listed cannot be resumed")
    }
}
