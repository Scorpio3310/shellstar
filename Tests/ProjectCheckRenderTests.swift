import AppKit
import SwiftUI

/// Pictures of a project's own check in every state, with made-up runs: its line in the turn's card, the banner over the
/// composer, its line in the project's settings and its sheet. SHELLSTAR_RENDER_ONLY=projectcheck draws these alone, as
/// build/Preview-Check-<name>-<Light or Dark>.png.
extension Tests {
    static func renderProjectCheck(_ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        func draw(_ name: String, width: CGFloat? = 460, _ view: some View) throws {
            let whole = view.frame(width: width).padding(24)
                .background(ChatColumn.tone(NSColor(white: 0.945, alpha: 1), NSColor(white: 0.075, alpha: 1))).environment(\.appearsActive, true)
            try render(AnyView(whole), "Check-" + name + "-" + suffix, NSHostingView(rootView: whole).fittingSize)
        }
        func page(_ views: [AnyView]) -> some View {
            VStack(alignment: .leading, spacing: 12) { ForEach(views.indices, id: \.self) { views[$0] } }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        let check = ProjectCheck(command: "npm test")
        let vitest = """
             ✓ src/lib/cart.test.ts > adds shipping under €30
             × src/lib/codes.test.ts > refuses an expired code
               → expected 12.6 to be 15.75

             Tests  1 failed | 12 passed (13)
            """
        func run(_ state: CheckRun.State, _ output: String = "", tests: [String] = [], command: ProjectCheck? = nil, began: Date? = nil) -> CheckRun {
            CheckRun(command ?? check, state: state, began: began, took: 12, output: output, tests: tests)
        }
        let passed = run(.passed, " Tests  13 passed (13)"), failed = run(.failed(1), vitest)
        let weakened = run(.passed, " Tests  14 passed (14)", tests: ["src/lib/codes.test.ts"])
        let files = [("src/lib/codes.ts", 6, 2), ("src/lib/cart.ts", 2, 1), ("src/components/CartSummary.tsx", 9, 0)]
        let changed = [("src/lib/codes.ts", 6, 2), ("src/lib/codes.test.ts", 11, 0)]
        func card(_ files: [(String, Int, Int)], _ line: ChatCheckLine) -> AnyView { AnyView(CheckTurnPicture(files: files, line: line)) }
        func alone(_ run: CheckRun, open: Bool = false, acts: Bool = true) -> AnyView { AnyView(ChatCheckCard(run: run, open: open, acts: acts)) }

        // Those that were approved, by the names of their pictures.
        try draw("passed", page([card(files, ChatCheckLine(run: passed))]))
        try draw("passed-tests-changed", page([card(changed, ChatCheckLine(run: weakened))]))
        try draw("failed", page([card(files, ChatCheckLine(run: failed, open: true))]))
        let states = [run(.running, began: Date(timeIntervalSinceNow: -12.4)), run(.late), run(.missing("npm")), run(.stopped(.message))]
        try draw("line-states", page(states.map { alone($0) }))
        let rows = [ProjectSetting.check(nil), .check(check), .check(ProjectCheck(command: "npm test", on: false))]
            + [ProjectCheckWord.State.running, .passed, .failed].map { ProjectSetting.check(check, word: ProjectCheckWord(command: "npm test", state: $0, chat: UUID())) }
        try draw("project-row", VStack(alignment: .leading, spacing: 2) { ForEach(rows.indices, id: \.self) { ProjectTrayLabel(row: rows[$0], text: rows[$0].text) } }
            .padding(8).frame(width: 400, alignment: .leading).background(ChatColumn.inset, in: RoundedRectangle(cornerRadius: 16, style: .continuous)))
        func banner(_ banner: ChatChecker.Banner?) -> AnyView { AnyView(banner.map { ChatCheckBanner(banner: $0) }) }
        let fixing = ChatChecker.Banner(title: "Fixing until npm test passes", text: "Try 2 of 3", action: .stop)
        try draw("fixing-by-itself", page([card([changed[0]], ChatCheckLine(run: failed, acts: false)), AnyView(ChatSentBackLine(tries: (2, 3))),
                                           AnyView(Text("The date is compared as text. I'll compare the times instead.")), banner(fixing)]))
        let ends = [ChatChecker.banner(.passed, check: check, sent: 2, tests: false), ChatChecker.banner(.tries, check: check, sent: 3, tests: false),
                    ChatChecker.banner(.same, check: check, sent: 1, tests: false)]
        try draw("how-it-ends", page(ends.map(banner)))

        // The sheet.
        func sheet(_ saved: ProjectCheck? = nil, kept: Bool = false, room: CGFloat = .infinity, _ change: (CheckEditor) -> Void = { _ in }) -> some View {
            let runner = CheckRunner(environment: [:])
            let editor = CheckEditor(path: "/", saved: saved, suggestion: CheckSuggestion(command: "npm test", file: "package.json"), kept: kept,
                                     port: .init(trusted: { false }, fence: { .unproved("") }, runner: runner))
            change(editor)
            return CheckSheet(editor: editor, project: "coffee-store", room: room)
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ChatLift.edge))
        }
        let sends = ProjectCheck(command: "npm test", tries: 3)
        try draw("sheet-new", width: nil, sheet())
        try draw("sheet-tried", width: nil, sheet(sends) { $0.show(passed) })

        // Those that no picture was approved for yet.
        try draw("new-line-states", page([alone(run(.running)), alone(run(.stopped(.person))), alone(run(.unstarted(.unfenced("x")))), alone(run(.unstarted(.untrusted))),
                                          alone(run(.unstarted(.broken("x")))), alone(run(.passed, "Tests: 3 failed, 10 passed")), alone(run(.failed(2))),
                                          alone(run(.failed(1), vitest, tests: ["src/lib/codes.test.ts"]))]))
        try draw("new-banner", page([ChatChecker.banner(.doubtful, check: check, sent: 1, tests: true), ChatChecker.banner(.unchanged, check: check, sent: 1, tests: false)].map(banner)))
        try draw("new-sheet-failed", width: nil, sheet(check, kept: true) { $0.show(failed) })
        try draw("new-sheet-failed-long", width: nil, sheet(check, room: LauncherLayout.minimum.height - 52) { $0.show(CheckRun(check, state: .failed(1), took: 12, output: longCheckOutput)) })
        try draw("new-sheet-not-found", width: nil, sheet(check) { $0.show(run(.missing("npm"))) })
        try draw("new-sheet-trying", width: nil, sheet(check) { $0.show(run(.running, began: Date(timeIntervalSinceNow: -12.4))) })

        // What isn't the code's fault, Send Failure Back in one place, the question of trust, and a merge's own answer.
        try draw("new-not-the-code", page([alone(run(.unstarted(.lacking("node_modules")))), alone(run(.unstarted(.lacking(".venv")))), alone(run(.unstarted(.nested)))]))
        let hosts = ["registry.npmjs.org", "github.com"], refused = "npm error code E403\nnpm error 403 403 Site blocked for this chat in Shellstar - GET http://registry.npmjs.org/zod"
        let kept = CheckRun(check, state: .unstarted(.blocked(hosts)), took: 3, output: refused)
        try draw("new-blocked", page([alone(kept), alone(run(.unstarted(.blocked([])))), AnyView(ChatCheckCard(run: kept, open: true)),
                                      banner(ChatChecker.banner(.blocked, check: check, sent: 1, tests: false, blocked: hosts)), banner(ChatChecker.banner(.blocked, check: check, sent: 1, tests: false, blocked: []))]))
        try draw("new-blocked-tried", width: nil, sheet(check) { $0.show(kept) })
        let many = (1 ... 27).map { " ✓ src/lib/cart.test.ts > case \($0)" }.joined(separator: "\n") + "\n Tests  1 failed | 27 passed (28)"
        try draw("new-once", page([card(files, ChatCheckLine(run: run(.failed(1), many), open: true, sends: false)), banner(ChatChecker.banner(.tries, check: check, sent: 3, tests: false))]))
        let asks = CheckEditor(path: "/", saved: check, port: .init(trusted: { false }, fence: { .open }, runner: CheckRunner(environment: [:]),
                                                                    question: { ChatFolderTrust(harness: "claude", folder: "/Users/someone/Sites/coffee-store", found: [".mcp.json"]) }))
        asks.tryNow()
        try draw("new-sheet-trust", width: nil, CheckSheet(editor: asks, project: "coffee-store").background(Color(nsColor: .windowBackgroundColor)).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)))
        let merged = CheckEditor(path: "/", saved: check, port: .init(trusted: { true }, fence: { .open }, runner: CheckRunner(environment: [:])))
        merged.show(failed)
        try draw("new-merged", width: 520, GitBox {
            VStack(alignment: .leading, spacing: 0) {
                GitStateRow(tone: .good, text: "Merged into main, which was at 81c0d2e before.") { Button("Run Check") {}; Button("Remove Worktree…") {} }
                Divider().padding(.leading, 10)
                CheckAnswer(editor: merged).padding(.horizontal, 10).padding(.vertical, 8)
            }
        })

        // Narrow columns: the command gives way, and what came of it never does.
        let long = ProjectCheck(command: "pnpm --filter @coffee/store exec vitest run --coverage")
        for width in [420, 340] as [CGFloat] {
            let narrow = [alone(run(.running, command: long, began: Date(timeIntervalSinceNow: -72.4))), alone(run(.passed, " Tests  1284 passed (1284)", command: long)),
                          alone(run(.passed, " Tests  14 passed (14)", tests: ["a.test.ts"], command: long)), alone(run(.late, command: long)), alone(run(.missing("pnpm"), command: long)),
                          alone(run(.stopped(.message), command: long)), alone(run(.unstarted(.unfenced("x")), command: long)), alone(run(.failed(1), vitest, command: long), open: true),
                          banner(fixing), banner(ends[1]), banner(ends[2])]
            try draw("narrow-\(Int(width))", width: width, VStack(alignment: .leading, spacing: 12) { ForEach(narrow.indices, id: \.self) { narrow[$0] } })
        }
    }
}

/// The card of a turn's changes with the check's line as its last one, with made-up files that can be undone.
@MainActor private struct CheckTurnPicture: View {
    let files: [(path: String, added: Int, removed: Int)]
    let line: ChatCheckLine

    private static let folder = "/Users/someone/Sites/coffee-store"
    private var changes: ChatTurnChanges {
        let edits = files.map { file in
            let lines = (0 ..< file.removed).map { "-  const old\($0) = readCart();\n" } + (0 ..< file.added).map { "+  const line\($0) = applyCode(cart);\n" }
            return DiffModel.parse("--- a/\(file.path)\n+++ b/\(file.path)\n@@ -10,\(file.removed + 2) +10,\(file.added + 2) @@\n export function total() {\n\(lines.joined())   return cart;\n", path: Self.folder + "/" + file.path)[0]
        }
        return ChatTurnChanges(edits, Tests.undoTurn(files.map { Tests.undoFile($0.path, $0.added, $0.removed) }), folder: Self.folder)
    }

    var body: some View {
        ChatTurnCard(changes: changes, folder: Self.folder, toggle: {}, undo: {}, redo: {}, review: {}, extra: {}, check: { ChatCheckFoot(line: line) })
    }
}
