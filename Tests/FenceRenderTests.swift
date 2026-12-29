import AppKit
import SwiftUI

/// Pictures of Keep to This Folder in every state that was approved, by the names of their pictures. A menu can't be drawn
/// without a screen, so the mode menu is a picture of its real items: their words come from the app.
/// SHELLSTAR_RENDER_ONLY=fence draws these alone, as build/Preview-Fence-<name>-<Light or Dark>.png.
extension Tests {
    static func renderFence(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        func draw(_ name: String, width: CGFloat? = 460, _ view: some View) throws {
            let whole = view.frame(width: width).padding(24)
                .background(ChatColumn.tone(NSColor(white: 0.945, alpha: 1), NSColor(white: 0.075, alpha: 1))).environment(\.appearsActive, true)
            try render(AnyView(whole), "Fence-" + name + "-" + suffix, NSHostingView(rootView: whole).fittingSize)
        }
        func page(_ view: some View) -> some View {
            view.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        let folder = state.projects.first { $0.path.hasSuffix("/coffee-store") }?.path ?? state.projects[0].path
        let sites = (folder as NSString).deletingLastPathComponent
        defer { state.fences = [:] }

        // Its place in the tray, in every state, and the popover behind it.
        let gateway = Fence.availability("hermes")
        let rows: [ProjectSetting] = [
            .fence(name: "Claude Code", availability: .available, setting: .init(.off)), .fence(name: "Claude Code", availability: .available, setting: .init(.keep)),
            .fence(name: "Claude Code", availability: .available, setting: .init(.keepUnasked)), .fence(name: "Hermes Agent", availability: gateway, setting: .init(.off)),
            .fence(name: "Claude Code", availability: .available, setting: .init(.keep), terminal: true),
            .fence(name: "Goose", availability: .firstStart("Start Goose once with this off first. It sets up its own files at its first start."), setting: .init(.keep))]
        try draw("project-row", VStack(alignment: .leading, spacing: 2) { ForEach(rows.indices, id: \.self) { ProjectTrayLabel(row: rows[$0], text: rows[$0].text) } }
            .padding(8).background(ChatColumn.inset, in: RoundedRectangle(cornerRadius: 16, style: .continuous)))

        // The sheet: as approved, for Codex, and for a project that is the home folder.
        func sheet(_ path: String? = nil, tool: String = "claude") -> some View {
            FenceSheet(state: state, path: path ?? folder, tool: tool, unfolded: true)
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ChatLift.edge))
        }
        state.fences[folder] = Fence.Setting(.keepUnasked, also: [sites + "/design-system"])
        try draw("sheet", width: nil, sheet())
        try draw("sheet-codex", width: nil, sheet(tool: "codex"))
        try draw("sheet-home-folder", width: nil, sheet(Fence.home))

        // What a chat was kept out of, and the cards.
        let places = [Fence.Refusal(path: "~/.ssh/config", access: .read), .init(path: "~/Sites/design-system/tokens.json", access: .write), .init(path: "~/.zshrc", access: .write)]
        try draw("kept-out-line", page(VStack(alignment: .leading, spacing: 14) {
            FenceKeptOut(refusals: places)
            FenceKeptOut(refusals: places, open: true)
        }))
        let chat = OpenChat.still(folder: folder, model: state.modelID, tool: "claude", phase: .running, engine: state.engine)
        func card(_ stop: Fence.Stop, harness: String = "claude") -> some View {
            page(FenceNotice(state: state, chat: chat, problem: Fence.problem(stop, harness: harness, folder: folder), stop: stop))
        }
        try draw("not-started", card(.open))
        try draw("first-start", card(.firstStart("Start Goose once with this off first. It sets up its own files at its first start."), harness: "goose"))
        try draw("begun-without", card(.elsewhere, harness: "opencode"))

        // Mode menu A, over the composer's foot.
        let engine = FakeChatEngine(harness: "claude")
        let conversation = ChatSessionController(harness: "claude", folder: folder, model: state.modelID, permission: .inFolder) { _ in engine }
        for (name, on, why) in [("mode-menu-a", true, nil), ("mode-menu-a-off", false, nil), ("mode-menu-codex-blocked", true, PickerState.keptByBlock)] as [(String, Bool, String?)] {
            conversation.keeping.on = { on }
            conversation.keeping.held = { on }
            let mode = conversation.permissionMode
            try draw(name, VStack(alignment: .leading, spacing: 14) {
                FenceMenuPicture(conversation: conversation, on: on, why: why, folder: "coffee-store")
                VStack(alignment: .leading, spacing: 10) {
                    Text("Reply to Claude Code…").font(.system(size: 14)).foregroundStyle(.tertiary)
                    ChatComposerFoot(state: state, chat: chat, conversation: conversation, mode: mode, running: false, sending: nil, attach: {}, send: {})
                }
                .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 9).chatLifted(radius: ChatRadius.composer)
            }.padding(16).background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous)))
        }

        // Check Setup's row, as its window lists the others.
        let checked = [Checks.fence(.held), Checks.fence(.failed("A chat could write outside the folder."))].compactMap { $0 }
        try draw("check-setup", page(VStack(alignment: .leading, spacing: 12) {
            ForEach(checked, id: \.title) { row in
                Label {
                    VStack(alignment: .leading, spacing: 2) { Text(row.title); Text(row.detail).font(.subheadline).foregroundStyle(.secondary) }
                } icon: {
                    Image(systemName: row.verdict == .passed ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(row.verdict == .passed ? .green : .orange)
                }
            }
        }))
        try renderUnkept(state, suffix, folder: folder, draw: { try draw($0, $1) }, render: render)
    }

    /// What still runs from before the fence: the notice over the composer with one, two and many, the bar's line and the mode
    /// without their lock, and the whole window in both views at 778 points.
    private static func renderUnkept(_ state: PickerState, _ suffix: String, folder: String, draw: (String, AnyView) throws -> Void,
                                     render: (AnyView, String, CGSize) throws -> Void) throws {
        let terminals = state.terminals, now = Date()
        terminals.effects = ChatEffects(active: { true }, bounce: {}, badge: { _ in }, bell: { _ in })
        func since(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
        let server = NetStray(id: "1", name: "node server.js", port: 5180, since: since(14))
        let some = [server, NetStray(id: "2", name: "sh watch.sh", since: since(9), reached: ["93.184.216.34:443"])]
        let many = some + [NetStray(id: "3", name: "opencode serve", port: 4096, sharedBy: "OpenCode", since: since(125)), NetStray(id: "4", name: "python3 -m http.server", port: 8000, since: since(31)),
                           NetStray(id: "5", name: "tail -f build.log", since: since(3)), NetStray(id: "6", name: "npm run watch", since: since(44)), NetStray(id: "7", name: "ssh -N -L 5432:db:5432 staging", unclear: true, since: since(200))]
        func kept(_ chat: OpenChat) {
            let run = FenceRun(project: folder, harness: chat.tool)
            _ = run.ask()
            chat.fence = ChatFence(run, leader: { 1 }, keeps: { _, _ in true })
            chat.fence?.proves()
        }
        let engine = FakeChatEngine(harness: "claude")
        let chat = OpenChat.still(folder: folder, model: state.modelID, tool: "claude", mode: .resume, phase: .running, title: "Find out why the total ignores WELCOME20", engine: state.engine)
        chat.note(session: "7d1c2b3a-4f5e-4a6b-8c7d-9e0f1a2b3c4d")
        let terminal = OpenChat.still(folder: folder, model: state.modelID, tool: "claude", phase: .running, title: "Tidy the checkout", engine: state.engine)
        let conversation = ChatSessionController(harness: "claude", folder: folder, model: state.modelID, permission: .inFolder, session: chat.session) { _ in engine }
        for one in [chat, terminal] { terminals.add(one); kept(one) }
        chat.enterChat(conversation, resting: false)
        conversation.keeping = state.keeping(chat)
        func spin(_ done: () -> Bool) {
            let end = Date().addingTimeInterval(5)
            while !done(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        }
        conversation.load(nil)
        Task { try? await conversation.send("Find out why the total ignores WELCOME20 and fix it.") }
        spin { conversation.status == .working }
        Task {
            await engine.say(.text(id: "text-1", "The discount is applied to the subtotal in euros, but the cart keeps prices in cents. I fixed it in `src/checkout/total.js`."))
            await engine.say(.turnEnded(.endTurn, usage: nil))
        }
        spin { conversation.status == .idle && conversation.items.count >= 2 }
        defer { for one in [chat, terminal] { state.network.unkept[one.id] = nil; one.fence = nil; terminals.close(one) }; state.network.strayStops = [:] }

        let card = RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous)
        func notice(_ strays: [NetStray]) -> some View {
            UnkeptNotice(state: state, chat: chat, strays: strays).environment(\.chatDocked, true)
                .background(ChatColumn.card, in: card).clipShape(card).overlay(card.strokeBorder(ChatColumn.line))
                .padding(16).background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        try draw("unkept-one", AnyView(notice([server])))
        state.network.strayStops = ["2": .stayed]
        try draw("unkept-two", AnyView(notice(some)))
        state.network.strayStops = [:]
        try draw("unkept-many", AnyView(notice(many)))

        let window = AnyView(PickerView(state: state).environment(\.terminalStandIn, AnyView(TerminalPlaceholder())).environment(\.appearsActive, true))
        let small = CGSize(width: 778, height: 560)
        for (name, shown, strays) in [("window-kept", chat, []), ("window-unkept", chat, some), ("window-unkept-many", chat, many), ("window-unkept-terminal", terminal, some)] {
            state.network.unkept[shown.id] = strays
            state.show(shown)
            try render(window, "Fence-" + name + "-" + suffix, small)
        }
    }
}

/// The mode menu's items as a menu shows them.
private struct FenceMenuPicture: View {
    let conversation: ChatSessionController
    let on: Bool, why: String?, folder: String

    var body: some View {
        let current = conversation.permissionMode.permission
        VStack(alignment: .leading, spacing: 9) {
            ForEach(conversation.permissionModes) { mode in
                let needs = mode.permission == .inFolder && !on
                item(mode.title, needs ? "Turns on Keep to This Folder as well" : mode.note, chosen: mode.permission == current, off: needs)
            }
            Divider()
            item("Keep to This Folder", FenceToggle.note(why.map { FenceWords.brief($0, "codex") }, on: on, folder: folder), chosen: on, off: why != nil)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(width: 368, alignment: .leading)
        .chatLifted(radius: 12)
    }
    private func item(_ title: String, _ note: String?, chosen: Bool, off: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).opacity(chosen ? 1 : 0)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13))
                if let note { Text(note).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
        }
        .opacity(off ? 0.45 : 1)
    }
}
