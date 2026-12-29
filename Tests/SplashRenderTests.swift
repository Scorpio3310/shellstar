import AppKit
import SwiftUI

/// Splash's pictures: its part of the model's panel, the sheet of models to get, and Settings › Engine, with Splash as it runs, starts, fetches a
/// model, has none, and isn't there. SHELLSTAR_RENDER_ONLY=splash draws them into build/splash, light and dark.
extension Tests {
    @MainActor static func renderSplash(_ root: URL) throws {
        _ = NSApplication.shared
        let qwen = "mlx-community/Qwen3.8-27B-4bit", next = "mlx-community/Qwen4-35B-A3B-4bit", flint = "mlx-community/flint-mixed-3-4bit", flash = "mlx-community/Qwen3.8-Flash-Next-4bit"
        let listed = [SplashModel(id: qwen, bytes: 20_320_000_000), SplashModel(id: next, bytes: 33_100_000_000), SplashModel(id: flint, bytes: 19_400_000_000)]
        let said = SplashSaid(id: next, context: 524_288, vision: true, thinks: true, off: true, efforts: ["low", "high", "xhigh"]), known = [qwen: SplashSaid(id: qwen, context: 262_144, vision: true, thinks: true, off: true)]
        func rest(_ seconds: Double = 0.05) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        func through(_ work: @escaping @MainActor () async -> Void) {
            let done = Shared(false)
            Task { await work(); done.set(true) }
            while !done.get() { rest(0.005) }
        }
        // Splash's parts, for the list of what it suggests.
        let parts = root.appendingPathComponent("splash-parts"), install = parts.appendingPathComponent("install")
        try fm.createDirectory(at: install, withIntermediateDirectories: true)
        try fm.copyItem(at: URL(fileURLWithPath: "Tests/Fixtures/engines/splash-models-stand-in.py"), to: install.appendingPathComponent("models.py"))
        try [[next, "Qwen4-35B-A3B", "24", "33", "Newest, 1M-token context"], [qwen, "Qwen3.8-27B", "36", "20", "Strongest at this size, slower"], ["meta-models/Muse-Glimmer-1.5-30B-GGUF:INT4-Q4_K", "Muse-Glimmer-1.5-30B", "36", "23", "Images, 1M-token context"],
             ["mlx-community/NemoChonk-Nano-95B-A7B-Preview-oQ4e-mtp", "Mistral-5-Nano", "96", "60", "Text and images"], [flash, "Qwen3.8-Flash-Next", "96", "113", "Most capable"], [flint, "Flint", "36", "19", "Text only"]]
            .map { $0.joined(separator: "\t") }.joined(separator: "\n").write(to: install.appendingPathComponent("suggested-models.tsv"), atomically: true, encoding: .utf8)

        func made(_ list: Catalog, program: Bool = true, own: Bool = true) -> PickerState {
            let place = root.appendingPathComponent("splash-page-" + UUID().uuidString), folder = place.appendingPathComponent("coffee-store")
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let site = SplashSite(program: program ? ["/nowhere/splash"] : nil, root: program ? parts : nil, runtime: place.appendingPathComponent("runtime"), models: place, folder: place, log: place)
            let splash = SplashEngine(folder: place, helper: "/nowhere", given: site)
            var services = inert
            services.present = { $0.present() }
            services.harnesses = { _, _ in Harness.known.map { var each = $0; each.installed = true; return each } }
            services.version = { _, _ in "2.1.353" }
            services.newest = { _ in nil }
            let omlx = Catalog(state: .ready, models: [Model(id: "Qwen3.8-27B-oQ4e-mtp", alias: "", loaded: false, loading: false, favorite: false, limit: 262_144, reason: "", blocked: false, estimated: false, size: 15 << 30)], engine: "oMLX")
            let store = Store(place.appendingPathComponent("settings"))
            if own { try? store.setEngine(.splash) }
            let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { engine, _ in engine.kind == .splash ? list : engine.kind == .omlx ? omlx : Catalog(state: .offline, engine: engine.name) }, services: services,
                                    engines: { kind, _ in kind == .splash ? splash as any Engine : FakeEngine(kind: kind, capabilities: [.details, .loadUnload, .memory, .start], answer: { _ in omlx }) })
            state.projects = [Project(path: folder.path)]
            state.path = folder.path
            state.saved = [folder.path: next]
            state.readEngines()
            state.splashDesk.free = { 214_000_000_000 }
            through { await state.refresh(); await state.survey(); await state.settled(); for kind in EngineKind.allCases where kind != state.engine.kind { await state.list(state.engine(kind), for: "claude") } }
            state.settleDraft()
            return state
        }
        func list(_ server: SplashServer?, _ said: SplashSaid? = nil, _ status: SplashStatus? = nil, _ all: [SplashModel]? = nil) -> Catalog {
            SplashEngine.read(all ?? listed, server: server, said: said, status: status, known: known, tool: "claude")
        }
        let runs = SplashServer(pid: 1, port: 8001, model: next, phase: .ready, own: true)
        let starts = SplashServer(pid: 1, port: 8001, model: next, phase: .loading, since: Date().addingTimeInterval(-14), own: true)
        let theirs = SplashServer(pid: 1, port: 8000, model: next, phase: .ready)
        let holds = SplashStatus(bytes: 41_200_000_000)
        let running = made(list(runs, said, holds)), starting = made(list(starts)), foreign = made(list(theirs, said, holds)), none = made(list(nil, nil, nil, [])), bare = made(Catalog(state: .offline, engine: "Splash"), program: false, own: false), gone = made(Catalog(state: .offline, engine: "Splash"), program: false)
        let fetching = made(list(runs, said, holds))
        fetching.splashDesk.show([flash: .init(parts: [flash: [48_600_000_000, 111_000_000_000]], expected: 113_000_000_000), "mlx-community/NemoChonk-Nano-95B-A7B-Preview-oQ4e-mtp": .init(phase: .stopped, parts: ["a": [12_000_000_000, 58_000_000_000]], expected: 60_000_000_000)],
                                 missing: ["incoai/Qwen3.8-27B-DFlash2": .init(model: qwen, size: 1_800_000_000)])

        func caption(_ words: String) -> some View { Text(words).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary) }
        func panel(_ words: String, _ state: PickerState) -> some View {
            let panels = ChoicePanels()
            panels.open = .model
            return VStack(alignment: .leading, spacing: 6) {
                caption(words)
                ModelPanel(state: state, chat: nil, conversation: state.draft?.conversation, panels: panels).background(ChatLift.ground, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(ChatLift.edge))
            }
        }
        func field(_ words: String, _ state: PickerState) -> some View {
            VStack(alignment: .leading, spacing: 5) {
                caption(words)
                if let draft = state.draft, let conversation = draft.conversation { ChatComposer(state: state, chat: draft, conversation: conversation, page: ProjectField(choosing: .constant(false)) {}, high: true).frame(width: 620) }
            }
        }
        let wide = LauncherLayout.settings.width - LauncherLayout.settingsSidebar
        func settings(_ words: String, _ state: PickerState) -> some View {
            VStack(alignment: .leading, spacing: 5) { caption(words); SettingsPaneView(state: state, pane: .engine).frame(width: wide, height: 330).border(Color.primary.opacity(0.15)) }
        }
        for dark in [false, true] {
            let end = dark ? "dark" : "light"
            try splashPicture(HStack(alignment: .top, spacing: 20) { panel("It runs", running); panel("It starts", starting); panel("Started by the person", foreign) }, "panel-runs-\(end)", dark)
            try splashPicture(HStack(alignment: .top, spacing: 20) { panel("Downloads", fetching); panel("No model yet", none); panel("Not installed", bare) }, "panel-more-\(end)", dark)
            try splashPicture(VStack(alignment: .leading, spacing: 14) { field("It starts", starting); field("It runs", running) }, "field-\(end)", dark)
            try splashPicture(HStack(alignment: .top, spacing: 20) {
                SplashModelsSheet(state: running, close: {}, memory: 96, here: [next, qwen], free: 214_000_000_000).background(Color(nsColor: .windowBackgroundColor)).border(Color.primary.opacity(0.15))
                SplashModelsSheet(state: fetching, close: {}, memory: 96, here: [next, qwen], free: 104_000_000_000).background(Color(nsColor: .windowBackgroundColor)).border(Color.primary.opacity(0.15))
            }, "get-\(end)", dark)
            try splashPicture(VStack(alignment: .leading, spacing: 16) { settings("It runs", running); settings("It starts", starting); settings("Not installed", gone) }, "settings-\(end)", dark)
        }
    }
    @MainActor private static func splashPicture(_ view: some View, _ name: String, _ dark: Bool) throws {
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view.padding(20).background(ChatColumn.tone(NSColor(white: 0.945, alpha: 1), NSColor(white: 0.075, alpha: 1))).environment(\.appearsActive, true).environment(\.colorScheme, dark ? .dark : .light))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = appearance
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        window.setContentSize(host.fittingSize)
        for _ in 0 ..< 4 { host.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15)); window.displayIfNeeded() }
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return check(false, "A picture has room") }
        appearance?.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
        let folder = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("build/splash")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        check(true, "Drew \(name): \(Int(host.bounds.width)) x \(Int(host.bounds.height))")
    }
}
