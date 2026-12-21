import AppKit
import SwiftUI

/// Pictures of a project's own check in every state, with made-up runs: its line in the turn's card, the banner over the
/// composer, its row on the project page and its sheet. SHELLSTAR_RENDER_ONLY=projectcheck draws these alone, as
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
        let rows = Form {
            ProjectCheckRow(check: nil)
            ProjectCheckRow(check: check)
            ProjectCheckRow(check: ProjectCheck(command: "npm test", tries: 3))
            ProjectCheckRow(check: ProjectCheck(command: "npm test", on: false))
        }
        try draw("project-row", rows.formStyle(.grouped).scrollDisabled(true).scrollContentBackground(.hidden).frame(height: 214)
            .background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous)))
        func banner(_ banner: ChatChecker.Banner?) -> AnyView { AnyView(banner.map { ChatCheckBanner(banner: $0) }) }
        let fixing = ChatChecker.Banner(title: "Fixing until npm test passes", text: "Try 2 of 3", action: .stop)
        try draw("fixing-by-itself", page([card([changed[0]], ChatCheckLine(run: failed, acts: false)), AnyView(ChatSentBackLine(tries: (2, 3))),
                                           AnyView(Text("The date is compared as text. I'll compare the times instead.")), banner(fixing)]))
        let ends = [ChatChecker.banner(.passed, check: check, sent: 2, tests: false), ChatChecker.banner(.tries, check: check, sent: 3, tests: false),
                    ChatChecker.banner(.same, check: check, sent: 1, tests: false)]
        try draw("how-it-ends", page(ends.map(banner)))

        // The sheet.
        func sheet(_ saved: ProjectCheck? = nil, kept: Bool = false, _ change: (CheckEditor) -> Void = { _ in }) -> some View {
            let runner = CheckRunner(environment: [:])
            let editor = CheckEditor(path: "/", saved: saved, suggestion: CheckSuggestion(command: "npm test", file: "package.json"), kept: kept,
                                     port: .init(trusted: { false }, fence: { .unproved("") }, runner: runner))
            change(editor)
            return CheckSheet(editor: editor, project: "coffee-store")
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
        try draw("new-banner", page([banner(ChatChecker.banner(.doubtful, check: check, sent: 1, tests: true))]))
        try draw("new-sheet-failed", width: nil, sheet(check, kept: true) { $0.show(failed) })
        try draw("new-sheet-not-found", width: nil, sheet(check) { $0.show(run(.missing("npm"))) })
        try draw("new-sheet-trying", width: nil, sheet(check) { $0.show(run(.running, began: Date(timeIntervalSinceNow: -12.4))) })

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

/// The card of a turn's changes as it stands in the column, with the check's line as its last one. The column's own card
/// needs a conversation (`ChatChangesCard`); this has its look and made-up files.
private struct CheckTurnPicture: View {
    let files: [(path: String, added: Int, removed: Int)]
    let line: ChatCheckLine

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "plusminus").foregroundStyle(ChatInk.secondary)
                    Text(files.count == 1 ? "1 file changed" : "\(files.count) files changed").fontWeight(.semibold)
                    ChatCounts(added: files.reduce(0) { $0 + $1.added }, removed: files.reduce(0) { $0 + $1.removed })
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    Spacer()
                    Button("Review") {}.controlSize(.small)
                }
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(files, id: \.path) { file in
                        HStack {
                            Text(file.path).font(.system(.callout, design: .monospaced)).foregroundStyle(ChatInk.secondary).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 8)
                            ChatCounts(added: file.added, removed: file.removed)
                        }
                    }
                }
                .padding(.leading, 24)
            }
            .padding(12)
            Divider().padding(.leading, 12)
            line
        }
        .font(.callout)
        .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous).strokeBorder(ChatColumn.line))
    }
}
