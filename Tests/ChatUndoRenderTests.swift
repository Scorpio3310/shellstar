import AppKit
import SwiftUI

/// The pictures of Undo a Turn, each state on its own: SHELLSTAR_RENDER_ONLY=undo Tests/render.sh puts them in
/// build/undo. The first ten have the names, the sizes and the made-up data of the pictures they are held against.
extension Tests {
    @MainActor static func renderUndo() throws {
        _ = NSApplication.shared
        for (end, name) in [("", NSAppearance.Name.aqua), ("-dark", .darkAqua)] {
            let appearance = NSAppearance(named: name)
            for state in undoStates() {
                let view = AnyView(state.view.frame(width: state.width).padding(24).environment(\.appearsActive, true))
                try undoPicture(view, state.name + end, appearance)
            }
        }
    }

    // MARK: Made-up data

    /// A change as a harness says it, with so many lines added and taken away.
    private static func edit(_ path: String, _ added: Int, _ removed: Int) -> DiffModel {
        let old = (0 ..< removed).map { "-  const old\($0) = readCart();\n" }.joined(), new = (0 ..< added).map { "+  const line\($0) = applyCode(cart);\n" }.joined()
        return DiffModel.parse("--- a/\(path)\n+++ b/\(path)\n@@ -10,\(removed + 2) +10,\(added + 2) @@\n export function total(cart: Cart) {\n\(old)\(new)   return cart;\n", path: "/Users/someone/Sites/coffee-store/" + path)[0]
    }
    private static let folder = "/Users/someone/Sites/coffee-store"
    private static var three: [DiffModel] { [edit("src/lib/codes.ts", 6, 2), edit("src/lib/cart.ts", 2, 1), edit("src/components/CartSummary.tsx", 9, 0)] }
    private static func same(_ files: [DiffModel]) -> [UndoFile] { files.map { undoFile(ChatRevert.relative($0.path, folder: folder), $0.added, $0.removed) } }
    private static func undone(_ turn: UndoTurn, stayed: [String] = []) -> UndoTurn {
        var turn = turn
        turn.undone = Undone(picture: "", files: turn.files.map(\.path).filter { !stayed.contains($0.text) }, stayed: stayed.map { UndoPath($0) }, mark: "", finished: true, at: Date())
        return turn
    }

    private static func card(_ changes: ChatTurnChanges, open: Bool = false, review: Bool = true) -> some View {
        ChatTurnCard(changes: changes, folder: folder, open: open, toggle: {}, undo: {}, redo: {}, review: review ? {} : nil, extra: {}, check: {})
    }
    private static func page(_ spacing: CGFloat = 12, @ViewBuilder _ content: () -> some View) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: spacing) { content() }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous)))
    }
    /// The footer has nothing of Undo's. It is here to see the card in its place.
    private static var footer: some View {
        HStack(spacing: 2) {
            ChatCopyButton(text: "x", label: "Copy Reply")
            Text("14:32 · 41 s · 47 tok/s").font(.system(size: 11)).monospacedDigit().foregroundStyle(ChatInk.secondary).padding(.leading, 6)
            Spacer(minLength: 0)
        }
        .frame(height: 20)
    }
    private static func sheet(_ ask: ChatUndoAsk, slow: Bool = false) -> AnyView {
        AnyView(ChatUndoSheet(ask: ask, project: "coffee-store", harness: "Claude Code", working: slow, slow: slow, undo: { _ in }, close: {})
            .background(ChatColumn.page)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ChatLift.edge))
            .shadow(color: .black.opacity(0.18), radius: 16, y: 6))
    }
    private static func form(_ height: CGFloat, _ row: some View) -> AnyView {
        AnyView(Form { row }.formStyle(.grouped).scrollDisabled(true).scrollContentBackground(.hidden).frame(height: height)
            .background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous)))
    }
    private static func told(_ text: String, _ message: String) -> AnyView {
        let parted = ChatUndo.parted(message, harness: "Claude Code")
        return page { VStack(alignment: .trailing, spacing: 6) {
            ChatUserBubble(message: ChatUserMessage(text: parted.text), folder: folder)
            ChatUndoTold(notes: parted.notes)
        } }
    }

    // MARK: The states

    private static func undoStates() -> [(name: String, width: CGFloat?, view: AnyView)] {
        let time = Calendar.current.date(bySettingHour: 14, minute: 32, second: 0, of: Date())!
        let turn = undoTurn(same(three), began: time), one = [edit("src/lib/cart.ts", 2, 1)]
        let lock = undoFile("package-lock.json", 18, 4, .changed, .unsaid), made = undoFile("src/lib/codes.gen.ts", 31, 0, .new, .unsaid)
        let commands = undoTurn([lock, made], aside: [UndoAside(shown: ".env", why: .secret)])
        let since = undoFile("README.md", 3, 1, .changed, .since)
        let ask = ChatUndoAsk(id: "t", said: [], plan: UndoPlan(turn: turn, files: same(three) + [lock, made, since]))
        func changes(_ files: [DiffModel], _ turn: UndoTurn?, busy: Bool = false, working: Bool = false, trouble: String? = nil) -> ChatTurnChanges {
            ChatTurnChanges(files, turn, folder: folder, busy: busy, working: working, slow: working, trouble: trouble)
        }

        // Approved.
        var states: [(name: String, width: CGFloat?, view: AnyView)] = [
            ("after-a-turn", 460, page { card(changes(three, turn)); footer }),
            ("undone", 460, page { card(changes(three, undone(turn))); footer }),
            ("sheet", nil, sheet(ask)),
            ("partly-undone", 460, page { card(changes(three, undone(turn, stayed: ["src/lib/codes.ts", "src/lib/cart.ts"]))) }),
            ("working", 460, page { card(changes(one, undoTurn(same(one)), working: true)) }),
            ("changed-by-commands", 460, page { card(changes([], commands)) }),
            ("told-with-next-message", 460, told("", ChatUndo.told("Try it without the new field.", undone: ["src/lib/codes.ts", "src/lib/cart.ts", "src/components/CartSummary.tsx"]))),
            ("folder-too-large", 460, page { ChatUndoOff(reason: .files(50_000), close: {}) }),
            ("settings", 460, form(120, UndoCopiesLine(text: UndoCopiesLine.words, keeps: .constant(true), size: 412_000_000, delete: {}))),
        ]

        // Not in the approved pictures.
        var other = ask
        other.plan.files = same(three) + [lock]
        other.plan.turn.others = ["Fix the header"]
        other.plan.turn.headBefore = UndoHead(branch: "main", commit: "1")
        other.plan.turn.headAfter = UndoHead(branch: "main", commit: "2")
        other.plan.aside = [UndoAside(shown: ".env", why: .secret), UndoAside(shown: "vendor/lib", why: .repository)]
        var failed = ask
        failed.failed = [UndoOutcome.Failure(shown: "package-lock.json", reason: "the disk is full")]
        failed.done = 4
        var long = ask
        long.plan.files = same(three) + (1 ... 40).map { undoFile("src/generated/client/models/PurchaseOrderConfirmation\($0).ts", 12 * $0, $0, .new, .unsaid) }
        var switched = turn
        switched.headBefore = UndoHead(branch: "main", commit: "1")
        switched.headAfter = UndoHead(branch: "other", commit: "2")
        let mixed = undoTurn(same(three) + [lock, made]), lots = undoTurn((1 ... 60).map { (number: Int) in undoFile("dist/chunk-\(number).js", number, 0) })
        let never = undoTurn([], aside: [UndoAside(shown: ".env", why: .secret), UndoAside(shown: "vendor/lib", why: .repository)])
        let both = ChatUndo.told(ChatRevert.told("Go on.", files: ["src/lib/codes.ts"]), undone: ["a"], redone: ["b", "c"])
        // A turn that can't be undone, and one whose last picture is still being taken.
        var late = undoTurn((1 ... 200).map { undoFile("src/generated/f\($0).ts", 1, 1) })
        (late.missing, late.count, late.added, late.removed) = (.late, 2_001, 2_001, 2_001)
        var unknown = undoTurn([])
        unknown.missing = .space
        var cut = ask
        cut.plan.files = same(three) + [lock, made]
        cut.plan.turn.cut = true
        var killed = cut
        killed.plan.files = [undoFile("README.md", 1, 0, .changed, .unsaid)] + (1 ... 301).map { undoFile("many/\($0).txt", 1, 0, .new, .unsaid) }
        var stayed = undoTurn((1 ... 200).map { undoFile("many/\($0).txt", 1, 0, .new) })
        stayed.count = 2_002
        stayed.undone = Undone(picture: "", files: [], stayed: [UndoPath("many/1999.txt")], mark: "", finished: true, at: time)
        func preparing(_ files: [DiffModel]) -> ChatTurnChanges { ChatTurnChanges(files, nil, folder: folder, preparing: true) }
        // The line over the composer of what the whole chat changed.
        let names = ChatChangesStrip.names(three + lots.files.map { DiffModel(path: folder + "/" + $0.shown) }, folder: folder)
        func word(_ text: String, reviews: Bool = false) -> AnyView { AnyView(ChatChangesLine(count: 0, word: text, reviews: reviews, added: 0, removed: 0, names: "") {}) }
        func strip(_ count: Int = 9, _ names: String = names, outside: String? = nil, least: Bool = false) -> AnyView {
            AnyView(ChatChangesLine(count: count, least: least, added: 214, removed: 31, names: names, outside: outside) {}
                .environment(\.chatDocked, true).background(ChatColumn.card, in: RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous)))
        }
        states += [
            ("strip", 680, page { strip(); strip(1, "validate.ts"); strip(1_204, least: true); strip(outside: "2 outside the project"); strip(outside: "2 outside the project", least: true) }),
            ("strip-narrow", 398, page { strip(); strip(1, "validate.ts"); strip(1_204, least: true); strip(outside: "2 outside the project"); strip(outside: "2 outside the project", least: true) }),
            ("strip-words", 398, page { word("Looking for changed files…"); word("watch.py is still running"); word("1 file may have been changed by this chat", reviews: true); word("Files outside the project may have changed") }),
        ]
        // One that changed only files outside the project: by a command, so without their lines.
        func beyond(_ name: String, old: String? = nil, gone: Bool = false) -> DiffModel {
            var file = DiffModel(path: "/Users/someone/Sites/site/" + name, oldPath: old.map { "/Users/someone/Sites/site/" + $0 }, deleted: gone)
            file.words = DiffModel.elsewhere
            return file
        }
        states.append(("outside-only", 560, page { card(changes([beyond("app.txt"), beyond("old.txt", gone: true), beyond("b.txt", old: "a.txt")], nil)); card(changes([beyond("old.txt", gone: true)], nil)) }))
        // One of which something is known to be missing.
        var fewer = changes([beyond("off.txt"), beyond("a.txt", gone: true)], nil)
        fewer.least = [ChatChangesStrip.blind(.off)]
        states.append(("outside-at-least", 560, page { card(fewer) }))
        states.append(("outside-only-narrow", 340, page { card(changes([beyond("app.txt"), beyond("old.txt", gone: true)], nil)); card(changes([beyond("old.txt", gone: true)], nil)) }))
        // A turn that changed files in two repositories inside, and one outside.
        var inner = undoTurn([undoFile("README.md", 9, 1), undoFile("deploy.sh", 3, 2)])
        inner.inner = [UndoInner(path: UndoPath("shop-web"), shown: "shop-web", via: UndoPath("shop-web"), files: [undoFile("shop-web/data/menu.json", 214, 0, .new), undoFile("shop-web/index.html", 38, 12), undoFile("shop-web/styles/menu.css", 22, 4)], count: 3, added: 274, removed: 16),
                       UndoInner(path: UndoPath("shop-api"), shown: "shop-api", via: UndoPath("shop-api"), files: [undoFile("shop-api/routes/menu.ts", 17, 3)], count: 1, added: 17, removed: 3)]
        inner.aside = ["shop-api", "shop-web"].map { UndoAside(shown: $0, why: .repository) }
        states.append(("repositories-inside", 640, page { card(changes([DiffModel.writing("print(1)\n", path: "/tmp/menu-tools/build.py")], inner)) }))
        states += [
            ("cant-many", 460, page { card(changes([], late), review: false) }),
            ("cant-unknown", 460, page { card(changes([], unknown), review: false) }),
            ("cant-edited", 460, page { card(changes(three, unknown)) }),
            ("cant-narrow", 300, page { card(changes(one, unknown)) }),
            ("preparing", 460, page { card(preparing(three)) }),
            ("preparing-one", 460, page { card(preparing(one)) }),
            ("preparing-narrow", 300, page { card(preparing(three)) }),
            ("sheet-after-a-cut", nil, sheet(cut)),
            ("sheet-after-a-kill", nil, sheet(killed)),
            ("undone-except-one", 460, page { card(changes([], stayed), review: false) }),
            ("more-turn-at-work", 460, page { card(changes(one, undoTurn(same(one)), busy: true)) }),
            ("more-switched-branch", 460, page { card(changes(three, switched)) }),
            ("more-refused", 460, page { card(changes(three, turn, trouble: UndoReason.elsewhere.words)) }),
            ("more-one-undone", 460, page { card(changes(one, undone(undoTurn(same(one))))) }),
            ("more-one-narrow", 300, page { card(changes([edit("src/generated/client/models/PurchaseOrder.ts", 2, 1)], undoTurn(same([edit("src/generated/client/models/PurchaseOrder.ts", 2, 1)])))) }),
            ("more-mixed", 460, page { card(changes(three, mixed)) }),
            ("more-many-files", 460, page { card(changes([], lots)) }),
            ("more-never-copied", 460, page { card(changes([], never), review: false) }),
            ("more-open", 460, page { card(changes(one, undoTurn(same(one))), open: true) }),
            ("more-narrow", 300, page { card(changes(three, turn)) }),
            ("more-narrow-undone", 300, page { card(changes(three, undone(turn, stayed: ["src/lib/cart.ts"]))) }),
            ("more-sheet-another-chat", nil, sheet(other)),
            ("more-sheet-failed", nil, sheet(failed)),
            ("more-sheet-working", nil, sheet(ask, slow: true)),
            ("more-sheet-many-files", nil, sheet(long)),
            ("more-told-redone", 460, told("", both)),
            ("more-settings-off", 460, form(120, UndoCopiesLine(text: UndoCopiesLine.words, keeps: .constant(false), size: 0, delete: {}))),
        ]
        return states
    }

    // MARK: Drawing

    /// Draws a view as large as it wants to be, at 2x, into build/undo.
    @MainActor static func undoPicture(_ view: AnyView, _ name: String, _ appearance: NSAppearance?, in place: String = "undo") throws {
        let ground = ChatColumn.tone(NSColor(white: 0.945, alpha: 1), NSColor(white: 0.075, alpha: 1))
        let window = UndoWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = appearance
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: AnyView(view.background(ground)))
        host.sizingOptions = [.intrinsicContentSize]
        window.contentView = host
        // The card lays its first line out by its own width, which it knows once it has been laid out.
        window.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        let fit = host.fittingSize, size = NSSize(width: ceil(fit.width), height: ceil(fit.height))
        // A height that is not whole would leave a clear line at an edge.
        host.rootView = AnyView(view.frame(width: size.width, height: size.height, alignment: .top).background(ground))
        window.setContentSize(size)
        host.layoutSubtreeIfNeeded()
        for _ in 0 ..< 3 { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.12)); window.displayIfNeeded() }
        host.layoutSubtreeIfNeeded()
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { throw UndoFault("no bitmap") }
        rep.size = size
        appearance?.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
        let folder = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("build/" + place)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        window.contentView = nil
        window.close()
        check(size.width > 200 && size.height > 40 && size.height < 700, "Drew \(name), \(Int(size.width)) by \(Int(size.height))")
    }
}

/// A window that says it is in use, so that switches and the main button have their colour. It is never on the screen.
private final class UndoWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}
