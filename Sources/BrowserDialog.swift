import SwiftUI
import AppKit

// A page's own dialogs: alert, confirm and prompt.
//
// While the person has the browser they are the person's. The dialog shows over its page, names the site, and waits for
// their answer: nothing is answered for them. It is no sheet of the window, so the terminal, the other tabs, the
// toolbar and the tab's close button go on while it waits. While the agent works in the browser nobody would see it, so
// it is answered at once, and the agent's reply says what the page asked and what was answered. A confirm or a prompt
// is OK only when the agent said so having read it before; until then it is Cancel.

/// One dialog a page opened.
struct BrowserDialog: Identifiable, Sendable, Equatable {
    /// `signIn` is the site's own question before it answers: its user name and password (`BrowserHub.signIn`).
    enum Kind: String, Sendable { case alert, confirm, prompt, signIn }
    enum Answer: Sendable, Equatable {
        case ok
        /// OK in a prompt, with its text.
        case text(String)
        /// A user name and a password. They go to the site, and are written down nowhere.
        case signIn(String, String)
        case cancel
    }
    let id = UUID()
    let kind: Kind
    /// Whose page asks: the site, a file's name, or "This page".
    let site: String
    let message: String
    /// The text a prompt starts with.
    var standard = ""
    /// The page had opened a dialog before: the person may stop the rest.
    var again = false
    /// Its tab, for the pane.
    var tab = ""
    let time = ContinuousClock.now

    /// The longest message and prompt text shown. A page can hand over megabytes.
    static let longest = 2000
    /// Keys do not answer a dialog in its first moment: a person typing in the page as it opens has not read it.
    static let unread = Duration.milliseconds(500)
    func readable(now: ContinuousClock.Instant = .now) -> Bool { now - time >= Self.unread }

    /// `confirm "Delete the item?"`, for the console and the agent.
    var line: String { kind == .signIn ? "a question for a user name and password" : kind.rawValue + " " + BrowserHub.quoted(message, 300) }
    /// Whether OK needs what is in its fields, so that Return counts there only.
    var hasFields: Bool { kind == .prompt || kind == .signIn }

    /// OK as the page is to get it: a prompt's own text goes back when none is given.
    var ok: Answer { kind == .prompt ? .text(standard) : .ok }
}

extension BrowserHub {
    /// A page's dialog that was answered for the agent, for its next reply.
    struct Heard: Sendable, Equatable {
        let dialog: BrowserDialog
        let answer: BrowserDialog.Answer
        /// The agent asked for OK, and it was Cancel, since it had not read the question.
        var unread = false
        /// The command it came from, as `signature` gives it.
        var command: String?
    }
    /// A question of a page's that the agent has read in a reply.
    struct Read: Equatable {
        let line: String
        /// The command that opened it.
        let command: String?
        /// The words without their numbers: "Delete 3 items?" and "Delete 4 items?" of the same button are one question.
        static func steady(_ line: String) -> String { line.replacing(/[0-9]+/, with: "#") }
    }
    /// What the agent's `dialog` argument asks for.
    enum Wish: Equatable {
        case ok, cancel, text(String)
        nonisolated init?(_ given: String?) {
            guard let word = given?.trimmingCharacters(in: .whitespacesAndNewlines), !word.isEmpty else { return nil }
            switch word.lowercased() {
            case "accept", "ok", "yes", "true", "confirm": self = .ok
            case "dismiss", "cancel", "no", "false": self = .cancel
            default: self = .text(word)
            }
        }
    }
    /// The most dialogs the agent hears of in one reply. The console has the first ones of each page.
    static let mostHeard = 3

    /// The dialog the pane shows over the chat's front tab.
    func dialog(_ chat: UUID) -> BrowserDialog? {
        guard let front = groups[chat]?.front else { return nil }
        return dialogs[chat]?.first { $0.tab == front }
    }

    /// A page opened a dialog. The person's waits for them; the agent's is answered at once.
    func answer(_ record: Record, _ dialog: BrowserDialog) async -> BrowserDialog.Answer {
        guard isOpen(record) else { return .cancel }
        guard !agents(record) else { return heard(record, dialog) }
        var dialog = dialog
        dialog.tab = record.name
        return await waits(record, dialog)
    }
    /// Shows the dialog over its tab's page until the person has answered it, or its page is left.
    func waits(_ record: Record, _ dialog: BrowserDialog) async -> BrowserDialog.Answer {
        dialogs[record.chat, default: []].append(dialog)
        return await withCheckedContinuation { record.dialogWaiters[dialog.id] = $0 }
    }
    /// Whether a dialog in the tab is the agent's to answer: it has the browser and is at work there, and the page is
    /// not on its way to an address the person chose. A page left alone for a while has the person's dialogs.
    func agents(_ record: Record) -> Bool {
        owner(of: record.chat) == .agent && record.personal == 0 && (record.acting > 0 || atWork(record.chat))
    }
    /// The agent's answer: an alert is closed. A confirm or a prompt gets the answer the agent's command was sent with, if
    /// the agent has read that question: these words in this tab, or, from the same command, these words but for their
    /// numbers. Anything else is Cancel.
    private func heard(_ record: Record, _ dialog: BrowserDialog) -> BrowserDialog.Answer {
        let answer: BrowserDialog.Answer, line = dialog.line
        var unread = false
        switch (dialog.kind, record.wish) {
        case (.alert, _): answer = .ok
        case (_, nil), (_, .cancel?), (.confirm, .text?), (.signIn, _): answer = .cancel
        case (_, let wish?):
            let read = record.read.contains {
                $0.line == line || $0.command != nil && $0.command == record.command && Read.steady($0.line) == Read.steady(line)
            }
            unread = !read
            if !read { answer = .cancel } else if dialog.kind == .prompt, case .text(let text) = wish { answer = .text(text) } else { answer = dialog.ok }
        }
        record.heardCount += 1
        if record.heard.count < Self.mostHeard {
            record.heard.append(Heard(dialog: dialog, answer: answer, unread: unread, command: record.command))
        }
        return answer
    }
    /// One of the agent's commands starts in the tab: the answer it was sent with holds until the next that changes
    /// something, since a page may ask a moment after the click. Reading in between leaves it.
    func expectDialogs(_ record: Record, _ request: BrowserRequest) {
        guard Self.changes(request) else { return }
        record.wish = Wish(request.arguments.dialog)
        var bare = request
        bare.arguments.dialog = nil
        record.command = Self.signature(bare)
    }

    /// The person's answer to the dialog over the chat's page. `quiet`: the page's further dialogs are not shown.
    func answerDialog(_ chat: UUID, _ dialog: BrowserDialog, _ answer: BrowserDialog.Answer, quiet: Bool = false) {
        guard let record = groups[chat]?.record(dialog.tab), dialogs[chat]?.contains(where: { $0.id == dialog.id }) == true else { return }
        if quiet { record.tab.silence() }
        settle(record, dialog.id, answer)
        // A dialog with a field had the keyboard: it goes back to the page, so that ⌘R, ⌘F and ⌘+ stay the page's.
        if dialog.hasFields { pageFocus[chat, default: 0] += 1 }
    }
    /// A key for the dialog from the page or the window: Return is OK, Escape Cancel. A prompt's OK takes the text in its
    /// field, so its Return counts there only. False when the key is neither.
    @discardableResult
    func pressDialog(_ chat: UUID, _ dialog: BrowserDialog, _ code: UInt16) -> Bool {
        guard let fine = BrowserPress.allows(code) else { return false }
        if dialog.readable(), !fine || !dialog.hasFields { answerDialog(chat, dialog, fine ? .ok : .cancel) }
        return true
    }
    /// The person changes a prompt's text: the page is in their hands, as when they type in it.
    func typesInDialog(_ chat: UUID) { takeOver(chat) }
    /// The tab's open dialogs are answered Cancel, an alert closed: its page is left, reloaded or closed, or the agent
    /// goes on in it, which then hears of them. True when there was one.
    @discardableResult
    func dismissDialogs(_ record: Record, telling: Bool = false) -> Bool {
        let open = (dialogs[record.chat] ?? []).filter { $0.tab == record.name }
        for dialog in open {
            let answer: BrowserDialog.Answer = telling && dialog.kind != .signIn ? heard(record, dialog) : dialog.kind == .alert ? .ok : .cancel
            settle(record, dialog.id, answer)
        }
        return !open.isEmpty
    }
    private func settle(_ record: Record, _ id: UUID, _ answer: BrowserDialog.Answer) {
        dialogs[record.chat]?.removeAll { $0.id == id }
        if dialogs[record.chat]?.isEmpty == true { dialogs[record.chat] = nil }
        record.dialogWaiters.removeValue(forKey: id)?.resume(returning: answer)
    }

    /// Before a command of the agent's that needs the page: while it shows a dialog, the page answers nothing. One that
    /// waits while the agent has the browser is the agent's now. One of the person's is theirs, and the command says so.
    func meetDialog(_ record: Record, _ say: Speech) throws {
        guard let open = dialogs[record.chat]?.first(where: { $0.tab == record.name }) else { return }
        if owner(of: record.chat) == .agent, record.personal == 0 {
            dismissDialogs(record, telling: true)
            return
        }
        throw Stop(.failed, "The page shows the person a dialog and answers nothing until they have answered it. Wait a moment, then try again.\n"
                   + BrowserPolicy.untrusted("Dialog: " + open.line, source: Self.display(record.page.url)))
    }

    /// What the agent hears of the dialogs answered for it since its last reply: the page's words between the markers,
    /// then what was answered, and how to answer OK.
    func dialogNews(_ chat: UUID) -> [String] {
        var lines: [String] = []
        for record in records(chat) where !record.heard.isEmpty {
            let heard = record.heard, more = record.heardCount - heard.count
            (record.heard, record.heardCount) = ([], 0)
            let several = records(chat).count > 1 ? " in \(record.name)" : ""
            lines.append(heard.count == 1 ? "The page\(several) opened a dialog:" : "The page\(several) opened \(heard.count + more) dialogs\(more > 0 ? ", first these" : ""):")
            lines.append(BrowserPolicy.untrusted(heard.map(\.dialog.line).joined(separator: "\n"), source: Self.display(record.page.url)))
            let answers = heard.map { item -> String in
                switch item.answer {
                case .ok: item.dialog.kind == .alert ? "closed" : "OK"
                case .text(let text): "OK with " + Self.quoted(text, 60)
                case .signIn: "signed in"
                case .cancel: "Cancel"
                }
            }
            lines.append("Answered: " + answers.joined(separator: ", ") + ".")
            if let refused = heard.last(where: { $0.answer == .cancel }) {
                lines.append((refused.unread ? "It was not OK because you had not read it yet. " : "")
                             + "If it asks about the right thing and OK is what is wanted, do the step that opened it again with dialog \"accept\""
                             + (refused.dialog.kind == .prompt ? ", or with the text to put in it." : "."))
            }
            for item in heard where item.dialog.kind != .alert {
                record.read.removeAll { $0.line == item.dialog.line }
                record.read.append(Read(line: item.dialog.line, command: item.command))
                if record.read.count > 20 { record.read.removeFirst() }
            }
            if record.tab.loopsDialogs {
                lines.append("The page opens one dialog after another and does nothing else meanwhile. Open another page, or ask the person.")
            }
        }
        return lines
    }
}

// MARK: - Over the page

/// The person's dialog from a page, over that page: the page dims, and the dialog names the site. The toolbar, the tabs
/// and the terminal stay usable, so a page that opens one after another keeps nobody from closing it.
///
/// Return is OK and Escape is Cancel while the keyboard is in the page (`BrowserHub.holds`), the window
/// (`PickerState.key`) or the prompt's field. In the terminal they stay that program's.
struct BrowserDialogOverlay: View {
    let hub: BrowserHub
    let chat: OpenChat
    @Environment(\.colorScheme) private var scheme

    /// Nil while another question is over the page: that one is answered first.
    static func shown(_ hub: BrowserHub, _ chat: UUID) -> BrowserDialog? {
        guard hub.policy.enabled, hub.approvals[chat] == nil, !hub.paused.contains(chat) else { return nil }
        return hub.dialog(chat)
    }

    var body: some View {
        let dialog = Self.shown(hub, chat.id)
        GeometryReader { proxy in
            ZStack {
                if let dialog {
                    Rectangle().fill(.black.opacity(scheme == .dark ? 0.42 : 0.22)).accessibilityHidden(true)
                    let card = BrowserDialogCard(dialog: dialog, typing: { hub.typesInDialog(chat.id) },
                                                 keys: { hub.pageFocus[chat.id, default: 0] += 1 }) { answer, quiet in
                        hub.answerDialog(chat.id, dialog, answer, quiet: quiet)
                    }
                    .frame(width: BrowserSiteQuestion.width(inCard: proxy.size.width) - 40)
                    .id(dialog.id)
                    // A long message scrolls rather than push the buttons out of the page.
                    ViewThatFits(in: .vertical) {
                        card.padding(.vertical, 12)
                        ScrollView(.vertical) { card.padding(.vertical, 12).frame(maxWidth: .infinity) }
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .allowsHitTesting(dialog != nil)
        .animation(.easeOut(duration: 0.12), value: dialog?.id)
    }
}

/// The dialog itself, as the system draws an alert: whose it is, its words, a prompt's field, and its buttons.
struct BrowserDialogCard: View {
    let dialog: BrowserDialog
    /// The person changed the prompt's text.
    var typing: () -> Void = {}
    /// The prompt had the keyboard, which goes back to the page.
    var keys: () -> Void = {}
    /// The answer, and whether the page's further dialogs are not to be shown.
    let answer: (BrowserDialog.Answer, Bool) -> Void
    @State private var text = ""
    @State private var user = ""
    @State private var password = ""
    @State private var quiet = false
    @FocusState private var focused: Field?
    @Environment(\.colorScheme) private var scheme

    private enum Field { case text, user, password }

    static func title(_ site: String) -> String { "\(site) says" }
    static func signInTitle(_ site: String) -> String { "Sign In to \(site)" }
    private var title: String { dialog.kind == .signIn ? Self.signInTitle(dialog.site) : Self.title(dialog.site) }
    static let quietly = "Don’t show more dialogs from this page"
    static let quietHelp = "Until the page is loaded again, its alerts are closed and its questions answered Cancel without showing"

    var body: some View {
        let dark = scheme == .dark
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 13, weight: .semibold))
                    .lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if !dialog.message.isEmpty {
                    Text(verbatim: dialog.message).font(.system(size: 12)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if dialog.kind == .prompt {
                TextField("", text: $text).textFieldStyle(.roundedBorder).labelsHidden().focused($focused, equals: .text)
                    .onSubmit { if dialog.readable() { finish(ok) } }
                    .onExitCommand { finish(.cancel) }
                    .accessibilityLabel(dialog.message.isEmpty ? "Answer" : dialog.message)
            }
            if dialog.kind == .signIn {
                VStack(spacing: 8) {
                    TextField("User Name", text: $user).focused($focused, equals: .user).onSubmit { focused = .password }
                    SecureField("Password", text: $password).focused($focused, equals: .password).onSubmit { finish(ok) }
                }
                .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                .onExitCommand { finish(.cancel) }
            }
            if dialog.again {
                Toggle(Self.quietly, isOn: $quiet).toggleStyle(.checkbox).font(.system(size: 12)).help(Self.quietHelp)
            }
            HStack(spacing: 8) {
                if dialog.kind != .alert {
                    Button { finish(.cancel) } label: { Text("Cancel").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                }
                Button { finish(ok) } label: { Text(dialog.kind == .signIn ? "Sign In" : "OK").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
            }
            .controlSize(.large).buttonBorderShape(.capsule)
        }
        .padding(16)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(dark ? Color(white: 0.19) : .white)
                .strokeBorder(dark ? .white.opacity(0.14) : .black.opacity(0.10), lineWidth: 0.75)
                .shadow(color: .black.opacity(dark ? 0.55 : 0.18), radius: 18, y: 7)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel(title)
        .accessibilityAction(.escape) { finish(.cancel) }
        .onAppear {
            text = dialog.standard
            // The field takes the keyboard only from the page: a person writing in the terminal keeps it there.
            if dialog.hasFields, BrowserPane.keepsKeys(NSApp?.keyWindow?.firstResponder) { focused = dialog.kind == .prompt ? .text : .user }
            AccessibilityNotification.Announcement("\(title): \(dialog.message)").post()
        }
        .onChange(of: text) { _, now in if now != dialog.standard { typing() } }
        .onChange(of: user) { typing() }
        .onChange(of: password) { _, now in if !now.isEmpty { typing() } }
    }
    private var ok: BrowserDialog.Answer {
        switch dialog.kind {
        case .prompt: .text(text)
        case .signIn: .signIn(user, password)
        case .alert, .confirm: .ok
        }
    }
    private func finish(_ given: BrowserDialog.Answer) {
        if focused != nil { keys() }
        answer(given, quiet)
    }
}
