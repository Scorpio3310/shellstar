import AppKit
import SwiftUI

/// Pictures of Go On Without Me: the sheet in its states, the line after each end, the bar, the row and the item in the menu.
/// SHELLSTAR_RENDER_ONLY=away draws these alone, as build/Preview-Away-<name>-<Light or Dark>.png.
extension Tests {
    static func renderAway(_ state: PickerState, _ suffix: String, render: (AnyView, String, CGSize) throws -> Void) throws {
        func draw(_ name: String, width: CGFloat? = nil, _ view: some View) throws {
            let whole = view.frame(width: width).padding(24)
                .background(ChatColumn.tone(NSColor(white: 0.945, alpha: 1), NSColor(white: 0.075, alpha: 1))).environment(\.appearsActive, true)
            try render(AnyView(whole), "Away-" + name + "-" + suffix, NSHostingView(rootView: whole).fittingSize)
        }
        func page(_ view: some View) -> some View {
            view.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        let folder = state.projects.first { $0.path.hasSuffix("/coffee-store") }?.path ?? state.projects[0].path, evening = laterDate(21, 22, 41)
        let chat = OpenChat.still(folder: folder, model: state.modelID, tool: "claude", phase: .running, title: "Add the CSV export", engine: state.engine)
        let conversation = ChatSessionController(harness: "claude", folder: folder, model: state.modelID) { _ in throw ChatEngineError.notRunning }
        chat.enterChat(conversation, resting: true)
        func sheet(_ facts: AwayFacts, _ limits: AwayLimits? = nil, starting: Bool = false, trouble: String? = nil) -> some View {
            AwaySheet(state: state, chat: chat, clock: laterClock, at: evening, given: facts, limits: limits, starting: starting, trouble: trouble)
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ChatLift.edge))
        }
        let both = AwayLimits(unasked: true, blocked: true)
        try draw("sheet-turn", sheet(awayFacts { $0.doing = .works; $0.waiting = 2; $0.draft = nil }, both))
        try draw("sheet-opens", sheet(awayFacts()))
        try draw("sheet-missing", sheet(awayFacts { $0.mac = LaterMac(onBattery: true, charge: 43, free: 100_000_000_000); $0.answers = false; $0.startable = true; $0.check = nil }))
        try draw("sheet-never", sheet(awayFacts { $0.never = true; $0.mode = "Never Ask"; $0.host = "api.example.com" }))
        try draw("sheet-plan", sheet(awayFacts { $0.plan = true; $0.blocked = true; $0.doing = .works; $0.agents = true }))
        try draw("sheet-loose", sheet(awayFacts { $0.loose = ["vite"]; $0.kept = true; $0.offline = true; $0.harness = "Codex" }, both))
        try draw("sheet-card", sheet(awayFacts { $0.doing = .asks(step: "npm test -- auth", allowed: true); $0.draft = nil }, both))
        try draw("sheet-answer-first", sheet(awayFacts { $0.doing = .asks(step: "Fetch a page", allowed: false) }))
        try draw("sheet-starting", sheet(awayFacts(), both, starting: true))
        try draw("sheet-trouble", sheet(awayFacts(), both, trouble: AwayRunner.Trouble.end(.unkept("coffee-store")).words("coffee-store")))
        try draw("sheet-long", sheet(awayFacts {
            $0.project = "a-project-with-a-rather-long-name-that-goes-on-and-on"
            $0.harness = "Mistral Vibe"
            $0.engine = "Custom Endpoint"
            $0.draft = "Move every price in the shop, the cart, the mails and the invoices to integer cents, and check the sums against last month's orders before you change anything"
            $0.also = ["a", "b", "c"]
            $0.check = ProjectCheck(command: "npm run test:integration -- --run --reporter=dot")
        }, both))

        // The line, after every end.
        func line(_ record: AwayRecord) -> some View { AwayLineView(state: state, chat: chat, note: ChatNote(level: .info, text: AwayWords.line(record, laterClock) ?? "", away: record)) }
        try draw("lines", width: 620, page(VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(AwayEnd.samples.enumerated()), id: \.offset) { _, end in
                line(awayRecord(end) { record in
                    if case .slept(let date) = end { record.ended = date; record.slept = [LaterResult.Sleep(from: laterDate(21, 23, 10), to: date)] }
                    if end == .closed { record.question = "Drop the table orders_old?" }
                })
            }
        }))
        try draw("lines-told", width: 620, page(VStack(alignment: .leading, spacing: 2) {
            line(awayRecord(.done(.passed("npm test"))) { $0.told = [AloneTold(slip: .circles, at: laterDate(22, 1, 12))] })
            line(awayRecord(.unrun) { $0.told = [AloneTold(slip: .cut, at: laterDate(22, 0, 40), yours: true), AloneTold(slip: .unrun, at: laterDate(22, 1, 30))] })
            ForEach(AloneSlip.allCases, id: \.self) { slip in
                ChatUserBubble(message: ChatUserMessage(text: AloneSlip.told(AloneSlip.lines.filter { $0.value == slip }.keys.min()!)), folder: folder)
            }
        }))
        chat.fenceChoice = Fence.Setting(on: true)
        state.network.set(chat.id, NetSwitches(blocked: true))
        try draw("line-put-back", width: 620, page(line(awayRecord(.asks(because: nil)) { $0.fenced = true; $0.blocked = true })))

        // The bar and the row, while it is on and as it had to ask.
        let stage = AwayStage()
        stage.runner.pretend(awayRecord(nil) { $0.fenced = true; $0.blocked = true }, counts: true)
        chat.away = stage.runner
        let facts = HeaderFact.all(leaves: false, blocked: true, awake: false, alone: true, networkOpen: false)
        try draw("bar", page(VStack(alignment: .leading, spacing: 12) { ForEach(0 ... facts.count, id: \.self) { HeaderFacts(state: state, chat: chat, facts: facts, said: $0) } }))
        let row = page(SidebarChatRow(chat: chat, named: false) {})
        try draw("row", width: 280, row)
        chat.away = nil
        state.network.set(chat.id, NetSwitches())
    }
}
