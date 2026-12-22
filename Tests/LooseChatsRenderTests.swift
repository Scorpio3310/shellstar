import AppKit
import SwiftUI

/// Pictures of the chats without a project in every state, with made-up data: the small window, its row in Settings with
/// the recording of a shortcut, the sheet Go On in a Project, the button and the line around it, the head of the folder's
/// page, Just Chat, and the banner. SHELLSTAR_RENDER_ONLY=loosechats draws these alone, as
/// build/Preview-Loose-<name>-<Light or Dark>.png.
extension Tests {
    /// The window: Chats first in the sidebar, above a pinned project, with its page, a new chat there, and the welcome screen.
    private static func renderLooseWindow(_ state: PickerState, _ suffix: String, base: URL, render: (AnyView, String, CGSize) throws -> Void) throws {
        let folder = LooseChats.folder, kept = (state.projects, state.path, state.saved, state.chats)
        defer {
            for chat in state.terminals.chats where chat.folder == folder { state.terminals.close(chat) }
            (state.projects, state.path, state.saved, state.chats) = kept
        }
        let stamp = Int(Date().timeIntervalSince1970)
        state.projects = kept.0 + [Project(path: folder, time: stamp - 1500)]
        state.saved[folder] = large
        state.path = folder
        state.terminals.add(OpenChat.still(folder: folder, model: large, tool: "pi", phase: .running, title: "Plan a tasting night", activity: .idle))
        state.terminals.show(nil)
        try render(AnyView(PickerView(state: state)), "Sidebar-Loose-page-" + suffix, LauncherLayout.standard)
        state.projects = []
        state.path = ""
        for chat in state.terminals.chats where chat.folder == folder { state.terminals.close(chat) }
        try render(AnyView(PickerView(state: state)), "Welcome-Loose-" + suffix, LauncherLayout.standard)
    }

    static func renderLooseChats(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        let base = fm.temporaryDirectory.appendingPathComponent("shellstar-loose-pictures-" + UUID().uuidString), chats = base.appendingPathComponent("Chats")
        defer { try? fm.removeItem(at: base) }
        for name in ["coffee-store", "design-system", "studio-site"] { try fm.createDirectory(at: base.appendingPathComponent(name), withIntermediateDirectories: true) }
        let before = getenv(LooseChats.variable).map { String(cString: $0) }
        setenv(LooseChats.variable, chats.path, 1)
        defer { if let before { setenv(LooseChats.variable, before, 1) } else { unsetenv(LooseChats.variable) } }
        let folder = LooseChats.folder
        state.uses[folder] = "pi"
        defer { state.uses[folder] = nil }

        func draw(_ name: String, width: CGFloat? = 460, _ view: some View) throws {
            let whole = view.frame(width: width).padding(24)
                .background(ChatColumn.tone(NSColor(white: 0.945, alpha: 1), NSColor(white: 0.075, alpha: 1))).environment(\.appearsActive, true)
            try render(AnyView(whole), "Loose-" + name + "-" + suffix, NSHostingView(rootView: whole).fittingSize)
        }
        func page(_ view: some View) -> some View {
            view.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        func form(_ rows: some View, _ height: CGFloat) -> some View {
            Form { rows }.formStyle(.grouped).scrollDisabled(true).scrollContentBackground(.hidden).frame(height: height)
                .background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }

        // The small window, on somebody's desktop.
        func quick(_ words: String = "", files: [ChatAttachment] = []) -> QuickChat {
            let chat = QuickChat(state: state)
            chat.open()
            chat.composer.draft = words
            chat.composer.attachments = files
            return chat
        }
        func desktop(_ windows: [QuickChat]) -> some View {
            HStack(alignment: .top, spacing: 24) {
                ForEach(windows.indices, id: \.self) { QuickChatView(chat: windows[$0]).shadow(color: .black.opacity(suffix == "Dark" ? 0.5 : 0.2), radius: 22, y: 10) }
            }
            .padding(.vertical, 30).frame(maxWidth: .infinity)
            .background(LinearGradient(colors: [Color(red: 0.42, green: 0.56, blue: 0.74), Color(red: 0.62, green: 0.70, blue: 0.80)], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        try draw("small-window", width: 936, desktop([quick(), quick("What goes well with a light roast from Ethiopia?")]))
        let notes = base.appendingPathComponent("beans.txt"), picture = base.appendingPathComponent("label.png")
        try "Yirgacheffe, washed, roasted on 12 December".write(to: notes, atomically: true, encoding: .utf8)
        let image = NSImage(size: NSSize(width: 160, height: 120), flipped: false) { NSColor.systemBrown.setFill(); $0.fill(); NSColor.white.setFill(); NSBezierPath(ovalIn: $0.insetBy(dx: 40, dy: 20)).fill(); return true }
        if let data = image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:]) { try data.write(to: picture) }
        let long = "Which of these beans suits a tasting with eight people, three of whom drink no coffee at all?\nWrite a plan for the evening, with times, and a list of what to buy."
        try draw("small-window-more", width: 936, desktop([quick(long), quick("What does the label say?", files: [ChatAttachment(path: picture.path, kind: .image), ChatAttachment(path: notes.path, kind: .file)])]))

        // Settings.
        guard let us = KeyboardLayout.named("com.apple.keylayout.US") else { return check(false, "The US layout") }
        func keeper(_ kept: QuickShortcut?, taken: QuickShortcut? = nil, denied: Bool = false) throws -> ShortcutKeeper {
            let store = Store(base.appendingPathComponent(UUID().uuidString))
            try store.setShortcut(kept)
            var port = ShortcutPort(take: { _, _ in denied ? OSStatus(-1) : noErr }, release: {}, system: { taken.map { [$0] } ?? [] }, menu: { MainMenu.make(target: NSObject(), action: #selector(NSText.copy(_:))).bar },
                                    listen: { _, _ in {} })
            port.layout = { us }
            let keeper = ShortcutKeeper(store: store, port: port)
            keeper.retry()
            return keeper
        }
        let usual = QuickShortcut(code: 49, modifiers: [.control, .option]), space = QuickShortcut(code: 49, modifiers: .control)
        try draw("settings", form(ShortcutRow(keeper: try keeper(usual)), 92))
        let taken = try keeper(nil, taken: space)
        taken.set(space)
        try draw("settings-taken", form(ShortcutRow(keeper: taken), 92))
        let none = try keeper(nil), recording = try keeper(usual), bare = try keeper(nil), own = try keeper(usual), denied = try keeper(nil, denied: true)
        own.set(QuickShortcut(code: 45, modifiers: .command))
        denied.set(QuickShortcut(code: 1, modifiers: .option))
        // The rows are drawn with what they say, not as they appear: that would end a recording.
        recording.record()
        bare.record()
        bare.set(QuickShortcut(code: 0, modifiers: []))
        try draw("settings-more", form(Group { ForEach([none, recording, bare, own, denied].indices, id: \.self) { ShortcutRow(keeper: [none, recording, bare, own, denied][$0]) } }, 330))

        guard let slovenian = KeyboardLayout.named("com.apple.keylayout.Slovenian") else { return check(false, "The Slovenian layout") }
        var here = ShortcutPort(take: { _, _ in noErr }, release: {}, system: { [] }, menu: { nil }, listen: { _, _ in {} })
        here.layout = { slovenian }
        let letter = ShortcutKeeper(store: Store(base.appendingPathComponent("letter")), port: here)
        letter.set(QuickShortcut(code: 9, modifiers: .option))
        try draw("settings-letter", form(ShortcutRow(keeper: letter), 92))
        try draw("copied", page(ChatNoteView(note: ChatNote(level: .info, text: LooseFiles.words([("beans.txt", "beans 2.txt")])))))

        // A new chat before its first message, as the window has it: the question over the composer, and nothing under it, as
        // a folder that is no project has no tasks to begin with (`ChatOpening`).
        let asking = OpenChat.still(folder: LooseChats.folder, model: "m", tool: "pi", mode: .new, phase: .running)
        let empty = ChatSessionController(harness: "pi", folder: asking.folder, model: "m") { _ in FakeChatEngine(harness: "pi") }
        empty.load(nil)
        check(ChatDock.opens(empty, empty: true) && ChatOpening.question("Pi", folder: asking.folder) == "What do you want to ask?", "A new chat without a project begins with a question")
        try draw("opening", page(ChatDock(state: state, chat: asking, conversation: empty, opens: true)))

        // The sheet.
        func sheeted(_ editor: GoOnEditor) -> some View {
            while !editor.project.isEmpty, !editor.looked { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
            return GoOnSheet(state: state, editor: editor).background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ChatLift.edge))
                .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
        }
        func editor(_ files: [GoOnFile], projects: [String] = ["coffee-store", "design-system", "studio-site"], title: String = "Plan a tasting night") throws -> GoOnEditor {
            for file in files where !file.name.hasPrefix("gone") {
                let url = chats.appendingPathComponent(file.name)
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try "made-up".write(to: url, atomically: true, encoding: .utf8)
            }
            return GoOnEditor(chat: UUID(), title: title, from: chats.path, files: files, projects: projects.map { Project(path: base.appendingPathComponent($0).path, time: 1) })
        }
        try "theirs".write(to: base.appendingPathComponent("coffee-store/notes.md"), atomically: true, encoding: .utf8)
        try draw("sheet-go-on", width: nil, sheeted(try editor([GoOnFile(name: "tasting-plan.md", added: 84), GoOnFile(name: "notes.md", added: 12)])))
        try draw("sheet-no-files", width: nil, sheeted(try editor([])))
        try draw("sheet-no-project", width: nil, sheeted(try editor([GoOnFile(name: "tasting-plan.md", added: 84)], projects: [])))
        let many = try editor([GoOnFile(name: "plan/evening.md", added: 84), GoOnFile(name: "plan/shopping.md", added: 23, removed: 4), GoOnFile(name: "notes.md", added: 12), GoOnFile(name: "gone.md", added: 3),
                               GoOnFile(name: ".mcp.json", added: 9), GoOnFile(name: "a/very/long/way/down/to/a/file/with/a/long/name/that-does-not-fit-in-the-row.md", added: 1), GoOnFile(name: "price.csv", added: 40), GoOnFile(name: "more.md", added: 1)],
                              title: "Which of these beans suits a tasting with eight people, three of whom drink no coffee")
        many.unticked = ["plan/shopping.md"]
        many.problem = "Nothing was copied. The disk is full."
        try draw("sheet-many", width: nil, sheeted(many))

        // Around it.
        let card = VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "plusminus").foregroundStyle(ChatInk.secondary)
                Text("1 file changed").fontWeight(.semibold)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                Spacer(minLength: 4)
                Group { Button("Undo") {}; Button("Review") {}; Button(GoOnButton.title) {} }.controlSize(.small)
            }
            HStack {
                Text("tasting-plan.md").font(.system(.callout, design: .monospaced)).foregroundStyle(ChatInk.secondary)
                Spacer(minLength: 8)
                ChatCounts(added: 84, removed: 0)
            }
            .padding(.leading, 24)
        }
        .font(.callout).padding(12)
        .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous).strokeBorder(ChatColumn.line))
        try draw("card-go-on", page(card))
        try draw("quiet-line", page(GoneOnWords(name: "coffee-store")))
        try draw("no-folder", page(LooseChatsBanner(refusal: LooseChats.Refusal(reason: "The disk is full."), close: {})))

        // The foot of the welcome screen, before there is a model and after.
        func foot() -> some View {
            HStack(spacing: 8) {
                Text(LooseChats.need(state.requirements) ?? "Or drop a folder on this window.").font(.callout).foregroundStyle(ChatInk.secondary)
                Spacer()
                JustChatButton(state: state)
                Button("Open Folder…") {}.buttonStyle(.borderedProminent)
            }
        }
        let catalog = state.catalog
        state.catalog = Catalog(state: .empty)
        try draw("just-chat-off", page(foot()))
        state.catalog = catalog
        try draw("just-chat-on", page(foot()))
        try renderLooseWindow(state, suffix, base: base, render: render)
    }
}
