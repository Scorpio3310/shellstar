import SwiftUI
import AppKit

// The sheet Go On Without Me: what the chat goes on with, what it may do and when it stops; and the line in the chat
// afterwards. What its sentences say is worked out in `AwayFacts`, so that the checks read every one of them.

/// What the app knows of the chat at this moment, for the sheet.
struct AwayFacts: Equatable, Sendable {
    enum Doing: Equatable, Sendable {
        case works
        case rests
        /// Its message waits for another chat, by its name.
        case waits(String)
        /// A card waits: what for, and whether Don't Ask in This Folder would answer it.
        case asks(step: String, allowed: Bool)
    }
    /// The project's name. Nil for a chat without one.
    var project: String?
    var harness: String
    var engine: String
    var doing = Doing.rests
    var waiting = 0
    /// The first line of what stands in the composer. Nil: nothing that a chat could go on with.
    var draft: String?
    /// The chat's mode, by its name, and what that means here.
    var mode = "Ask First"
    var plan = false, never = false, inFolder = false
    /// What the mode says of itself, where the harness decides what it asks about, or runs commands without asking whatever its mode.
    var decides: String?
    /// It changes files without asking in its mode, whatever else it asks about.
    var edits = false
    var projectUnasked = false
    /// The chat is kept to its folder already; the other folders it may write in; and why it can't be kept.
    var kept = false
    var also: [String] = []
    var unfenceable: String?
    /// The programs of the chat that run outside its folder and would stay there.
    var loose: [String] = []
    var blocked = false
    /// What Block Internet leaves in reach of this chat, as its Network page says it: the sites and the network that were allowed, too.
    var reach = "Only this Mac and the model on it."
    /// Why the block is not as it was asked for: it waits for the reply's end, or nobody knows yet whether the person wants it. And that it is
    /// open until then.
    var pending: String?, open = false
    /// The harness has no internet in a chat that is kept to its folder: Codex.
    var offline = false
    /// Where the model runs, when that is not on this Mac.
    var host: String?
    var agents = false
    var lid = true
    var mac = LaterMac()
    /// Nil while the engine has not been asked yet.
    var answers: Bool?
    var startable = false
    var check: ProjectCheck?
    /// The harness's program runs.
    var runs = true

    init(project: String?, harness: String, engine: String) { (self.project, self.harness, self.engine) = (project, harness, engine) }

    /// How the first switch opens. Never on by itself: only where the chat or its project has it already.
    var opens: Bool { stays == nil && (inFolder || projectUnasked) }
    private var folder: String { project ?? "its own folder" }

    // MARK: What it goes on with

    func goesOn(_ limits: AwayLimits) -> String {
        let later = waiting > 0 && draft != nil || doing == .works && draft != nil ? " What you’re writing stays in the composer." : ""
        let queue = waiting == 1 ? "the message that waits" : "\(waiting) messages that wait"
        return switch doing {
        case .works: "It goes on with this turn" + (waiting == 0 ? "" : ", then with " + queue) + "." + later
        case .waits(let chat): "It goes on once \(chat) is done." + later
        case .asks(let step, true) where limits.unasked: "It waits at \(step.isEmpty ? "a card" : "“\(TerminalText.plain(step, limit: 60))”"), and goes on with it." + later
        case .asks: "It waits for your answer. Answer it first."
        case .rests where waiting > 0: "It goes on with " + queue + "." + later
        case .rests: "It begins with what you wrote: “\(TerminalText.plain(draft ?? "", limit: 120))”"
        }
    }

    // MARK: Don't ask

    var title: String { "Don’t ask in " + folder }
    /// Why the first switch can't be turned on. The chat then stays as it is, and the sheet can still be used.
    var stays: String? {
        plan ? "It’s in Plan: it writes the plan and waits with it." : unfenceable.map { $0.hasSuffix(".") ? $0 : $0 + "." }
    }
    /// The line under the first switch, and whether it needs a look.
    func asking(_ limits: AwayLimits) -> (words: String, warns: Bool) {
        if let stays { return plan ? (stays, false) : never ? (stays + " " + neverWords, true) : decidesWords.map { (stays + " " + $0, true) } ?? (stays, false) }
        guard limits.unasked else {
            if never { return (neverWords, true) }
            if let decidesWords { return (decidesWords, true) }
            return (inFolder ? "While you’re away it asks first, and waits at its first question." : "It stays in \(mode), and waits at its first question." + (edits ? " " + Self.crash : ""), false)
        }
        if let first = loose.first { return ((loose.count == 1 ? "\(first) runs" : "\(loose.count) programs run") + " outside this folder, so it would still ask.", true) }
        let where_ = also.isEmpty ? "" : also.count == 1 ? " and in \(also[0])" : " and in \(also.count) folders you allowed"
        return ("Edits and commands run without asking. Files change only here\(where_), but a database on this Mac stays in reach." + (projectUnasked || inFolder ? "" : " Only until it stops."), false)
    }
    private var neverWords: String { "It stays in \(mode): nothing asks, and it can change whatever you can. " + Self.crash }
    private var decidesWords: String? { decides.map { "It stays in \(mode). \($0)\($0.hasSuffix(".") ? "" : ".") It waits at its first question. " + Self.crash } }
    /// The harness's program is not the app's: nothing ends it when the app is gone without a word, and what its mode lets it do it needs nobody for.
    static let crash = "If \(appName) crashes, it may still finish its turn."

    // MARK: Block the internet

    enum Net: Equatable, Sendable {
        case choice(String)
        /// Nothing to set: it is so already.
        case holds(String)
        /// It can't be: the model isn't on this Mac.
        case leaves(String)
    }
    func net(_ limits: AwayLimits) -> Net {
        if let host { return .leaves("Your code goes to \(host), as in this chat.") }
        if let pending { return .leaves(pending) }
        if blocked { return .holds("The internet is blocked, as in this chat. " + reach) }
        if offline, kept || limits.unasked { return .holds("The internet is shut for \(harness) in this folder") }
        return .choice(limits.blocked ? reach : limits.unasked ? "What it can read in \(project ?? "its folder") it can also send away." : "As in this chat now.")
    }
    /// What is really switched on by the two switches as they stand.
    func means(_ limits: AwayLimits) -> AwayLimits {
        AwayLimits(unasked: limits.unasked && stays == nil, blocked: { if case .choice = net(limits) { limits.blocked } else { blocked } }())
    }

    // MARK: Its end

    var sooner: String {
        lid ? "Sooner when it’s done, repeats itself, ends in an error, or runs on battery below \(LaterMac.leastCharge)%." : "Sooner when it’s done, repeats itself or ends in an error."
    }

    // MARK: What holds

    struct Hold: Equatable, Sendable {
        enum Mark: Equatable, Sendable { case holds, none, needs }
        enum Fix: Equatable, Sendable { case start, check }
        var mark = Mark.holds
        var words: String
        /// A command in front of the words, as it is typed.
        var code: String?
        var fix: Fix?
        /// Go On waits for this.
        var stops = false
        var spoken: String { (mark == .needs ? "Needs you: " : mark == .holds ? "Holds: " : "") + [code, words].compactMap { $0 }.joined(separator: " ") }
    }
    var power: Hold {
        let space = LaterMac.leastSpace / 1_000_000_000
        if mac.hot { return Hold(mark: .needs, words: "The Mac is too hot now. It has to cool down first.", stops: true) }
        if let free = mac.free, free < LaterMac.leastSpace { return Hold(mark: .needs, words: "Only \(max(0, free) / 1_000_000_000) GB free. It needs \(space).", stops: true) }
        if mac.onBattery {
            guard let charge = mac.charge else { return Hold(mark: .needs, words: "On battery. Plug it in: below \(LaterMac.leastCharge)% it stops.", stops: true) }
            if charge < LaterMac.leastCharge { return Hold(mark: .needs, words: "On battery at \(charge)%. Plug it in: below \(LaterMac.leastCharge)% it stops.", stops: true) }
            return Hold(mark: .needs, words: "On battery: it stops below \(LaterMac.leastCharge)%")
        }
        return Hold(words: "The Mac stays awake" + (lid ? ", with its lid open" : ""))
    }
    var server: Hold {
        answers == false ? Hold(mark: .needs, words: "\(engine) doesn’t answer.", fix: startable ? .start : nil, stops: true)
            : Hold(words: "If \(engine) goes away, it waits up to \(AwayWatch.engineMinutes) min and goes on")
    }
    var checking: Hold {
        guard let check, check.sound else { return Hold(mark: .none, words: "Nothing checks what it does", fix: .check) }
        guard check.on else { return Hold(mark: .none, words: "is off for this project", code: check.name) }
        let tries = check.tries == 0 ? ProjectCheck.standardTries : check.tries
        return Hold(words: "runs after each turn, and a failure goes back up to \(tries == 1 ? "once" : "\(tries) times")", code: check.name)
    }
    var holds: [Hold] { [power, server, checking] }

    // MARK: When it begins

    /// What is switched on counts from a start of the harness, and that has not been yet.
    func starts(_ limits: AwayLimits) -> Bool {
        let means = means(limits)
        return means.unasked && !kept || means.blocked && (!blocked || open)
    }
    func begins(_ limits: AwayLimits) -> String? {
        guard starts(limits) else { return nil }
        switch doing {
        case .rests, .waits: return runs ? "The chat starts again with these limits first; the conversation stays." : nil
        case .works, .asks:
            if case .asks(_, true) = doing, means(limits).unasked, !agents { return "The chat starts again with these limits first; the conversation stays." }
            return "This turn goes on as it is. Once it \(agents ? "and its agents have ended" : "ends")\(means(limits).unasked ? ", or first asks," : ",") the chat starts again with these limits."
        }
    }
    /// True in every mode of every harness. Which web pages and tools are asked about at all is the mode's to say, and the person's own rules'.
    static let foot = "What it asks waits for you."

    /// Why Go On can't be pressed yet: the first reason. Nil when it can.
    func refusal(_ limits: AwayLimits) -> String? {
        let means = means(limits)
        if case .asks(_, let allowed) = doing, !(allowed && means.unasked) { return "It waits for your answer" }
        if doing == .rests, waiting == 0, draft == nil { return "Write first what it should do" }
        if means.unasked, !loose.isEmpty { return asking(limits).words }
        return holds.first(where: \.stops)?.words
    }
}

/// What the person has set in the sheet, in one place that is there for as long as the sheet is: each drawing shows it, and each press reads
/// it at that moment. SwiftUI may give a button's key the action of an earlier drawing, so no action brings a value along.
@MainActor @Observable final class AwayChoice {
    /// Nil until a switch is pressed: then the sheet stands as the chat is (`AwayFacts.opens`).
    var limits: AwayLimits?
    /// Nil until another is chosen: then as the sheet opens (`AwayUntil.opening`).
    var until: AwayUntil?
    /// What the last drawing has shown as switched on, and until when. Nothing else is ever begun.
    @ObservationIgnored var shown: Shown?
    struct Shown: Equatable {
        var limits: AwayLimits
        var until: AwayUntil
    }

    init(_ limits: AwayLimits? = nil) { self.limits = limits }

    func limits(_ facts: AwayFacts) -> AwayLimits { limits ?? AwayLimits(unasked: facts.opens) }
    func until(_ now: Date, _ calendar: Calendar) -> AwayUntil { until ?? .opening(now, calendar) }
}

/// The sheet. It stays open while a chat at rest starts again, and closes only once everything that is switched on is proved.
struct AwaySheet: View {
    let state: PickerState
    let chat: OpenChat
    var room = CGFloat.infinity
    var clock = LaterClock()
    /// The pictures stand still at a time of their own, with facts of their own.
    var at: Date?
    var given: AwayFacts?
    @State private var choice: AwayChoice
    @State private var answers: Bool?
    @State private var loose: [NetStray] = []
    @State private var runner: AwayRunner?
    @State private var starting = false
    @State private var trouble: String?

    static let width: CGFloat = 520

    init(state: PickerState, chat: OpenChat, room: CGFloat = .infinity, clock: LaterClock = LaterClock(), at: Date? = nil, given: AwayFacts? = nil, limits: AwayLimits? = nil, choice: AwayChoice? = nil,
         starting: Bool = false, trouble: String? = nil) {
        (self.state, self.chat, self.room, self.clock, self.at, self.given) = (state, chat, room, clock, at, given)
        _choice = State(initialValue: choice ?? AwayChoice(limits))
        _starting = State(initialValue: starting)
        _trouble = State(initialValue: trouble)
    }

    var body: some View {
        SheetRoom(height: room) { TimelineView(.periodic(from: .now, by: 1)) { context in content(at ?? context.date) } }
            .frame(width: Self.width)
            .task {
                guard given == nil else { return }
                while !Task.isCancelled {
                    answers = await state.awayAnswers(chat)
                    loose = await state.awayLoose(chat)
                    try? await Task.sleep(for: .seconds(3))
                }
            }
            // The chat was closed under it, or moved.
            .onChange(of: chat.conversation == nil) { _, gone in if gone { close() } }
    }

    /// The chat as it is now.
    private var facts: AwayFacts { given ?? state.awayFacts(chat, answers: answers, loose: loose) }

    private func content(_ now: Date) -> some View {
        let facts = facts, limits = choice.limits(facts), until = choice.until(now, clock.calendar)
        choice.shown = .init(limits: facts.means(limits), until: until)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Go On Without Me").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Text(facts.project ?? "Chats").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Text(facts.goesOn(limits)).lineLimit(2).truncationMode(.tail).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                VStack(alignment: .leading, spacing: 14) {
                    let asking = facts.asking(limits)
                    choiceRow(facts.title, asking.words, warns: asking.warns, on: facts.means(limits).unasked, off: facts.stays != nil, set: { set(\.unasked, $0) }) {
                        if limits.unasked, facts.stays == nil, !facts.loose.isEmpty { Button("Stop It") { Task { await state.awayStopLoose(chat, loose) } }.controlSize(.small) }
                    }
                    switch facts.net(limits) {
                    case .choice(let words): choiceRow("Block the internet", words, warns: false, on: limits.blocked, off: false, set: { set(\.blocked, $0) }) { EmptyView() }
                    case .holds(let words): holdRow(.init(words: words))
                    case .leaves(let words): holdRow(.init(mark: .needs, words: words))
                    }
                }
                .padding(.top, 14)
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Stop at the latest")
                        Text(facts.sooner).font(.subheadline).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 24)
                    hours(now, until)
                }
                .padding(.top, 14)
                Divider().padding(.vertical, 14)
                VStack(alignment: .leading, spacing: 8) { ForEach(Array(facts.holds.enumerated()), id: \.offset) { holdRow($1) } }
                if let begins = facts.begins(limits) {
                    Text(begins).font(.subheadline).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 12)
                }
            }
            .disabled(starting)
            .padding(18)
            Divider()
            foot(facts, limits, until)
        }
    }

    private func set(_ path: WritableKeyPath<AwayLimits, Bool>, _ on: Bool) {
        var next = choice.limits(facts)
        next[keyPath: path] = on
        (choice.limits, trouble) = (next, nil)
    }

    private func choiceRow(_ title: String, _ words: String, warns: Bool, on: Bool, off: Bool, set: @escaping (Bool) -> Void, @ViewBuilder fix: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Toggle(title, isOn: Binding(get: { on }, set: { set($0) })).toggleStyle(.switch).labelsHidden().controlSize(.small).disabled(off)
                .accessibilityLabel(title).accessibilityHint(words)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(off ? ChatInk.secondary : .primary)
                Text(words).font(.subheadline).foregroundStyle(warns ? ChatInk.warning : ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityHidden(true)
            Spacer(minLength: 0)
            fix()
        }
    }
    private func holdRow(_ hold: AwayFacts.Hold) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: hold.mark == .holds ? "checkmark" : hold.mark == .needs ? "exclamationmark.triangle" : "minus").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(hold.mark == .holds ? Color.green : hold.mark == .needs ? ChatInk.warning : ChatInk.secondary).frame(width: 16)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if let code = hold.code {
                        Text(code).font(.system(.callout, design: .monospaced)).lineLimit(1).padding(.horizontal, 4)
                            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    Text(hold.words).foregroundStyle(hold.mark == .needs ? ChatInk.warning : .primary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .ignore).accessibilityLabel(hold.spoken)
            switch hold.fix {
            case .start: Button("Start \((given ?? state.awayFacts(chat, answers: answers)).engine)") { state.startServer(of: chat) }.controlSize(.small)
            case .check: Button("Add Check…") { close(); state.awayCheck(chat) }.controlSize(.small)
            case nil: EmptyView()
            }
            Spacer(minLength: 0)
        }
    }

    private func hours(_ now: Date, _ until: AwayUntil) -> some View {
        Menu {
            Picker("Stop at the latest", selection: Binding(get: { until }, set: { choice.until = $0 })) {
                ForEach(AwayUntil.choices(now, chosen: until, clock.calendar), id: \.self) { Text($0.title(now, clock)).tag($0) }
            }
            .pickerStyle(.inline).labelsHidden()
        } label: { Text(clock.time(until.date(now, clock.calendar))).monospacedDigit() }
            .fixedSize().accessibilityLabel("Stop at the latest").accessibilityValue(clock.time(until.date(now, clock.calendar)))
    }

    private func foot(_ facts: AwayFacts, _ limits: AwayLimits, _ until: AwayUntil) -> some View {
        let slow = runner?.trouble == .slow, words = trouble ?? (slow ? AwayRunner.Trouble.slow.words("") : nil), refusal = facts.refusal(limits)
        return VStack(alignment: .leading, spacing: 10) {
            if let words {
                Label(words, systemImage: "exclamationmark.triangle").foregroundStyle(ChatInk.warning).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Text(AwayFacts.foot).font(.subheadline).foregroundStyle(ChatInk.secondary).lineLimit(1)
                Spacer(minLength: 8)
                if slow { Button("Keep Waiting") { runner?.waitOn() } }
                Button("Cancel") { close() }.keyboardShortcut(.cancelAction)
                Button { if AwayRule.press.holds { go() } else { go(facts.means(limits), until) } } label: {
                    HStack(spacing: 6) {
                        if starting { ProgressView().controlSize(.small) }
                        Text(starting ? "Starting…" : "Go On")
                    }
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                .disabled(starting || refusal != nil)
                .help(refusal ?? "")
                .accessibilityHint(refusal ?? "")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
    }

    static let changed = "Something here has just changed, so nothing began. Look at it once more, then press Go On."

    /// Go On, by a click or by Return: as the sheet stands at this moment, and only if that is what its last drawing has shown.
    private func go() {
        let facts = facts, limits = choice.limits(facts), now = AwayChoice.Shown(limits: facts.means(limits), until: choice.until(at ?? Date(), clock.calendar))
        guard !starting, facts.refusal(limits) == nil else { return }
        guard choice.shown == now else { return trouble = Self.changed }
        go(now.limits, now.until)
    }
    private func go(_ limits: AwayLimits, _ until: AwayUntil) {
        guard !starting else { return }
        (starting, trouble) = (true, nil)
        Task {
            // Of a turn that runs the limits come later: whether this Mac can hold them at all is tried now, while the person is there.
            if let end = await state.awayTrials(chat, limits) {
                (starting, trouble) = (false, AwayRunner.Trouble.end(end).words(chat.name))
                return
            }
            // What counts is the moment the button was pressed.
            guard state.leavingAlone == chat.id, let made = state.away(chat, limits, until: until.date(Date(), clock.calendar)) else { return starting = false }
            // The chat may have changed while that was tried, as into Plan. Nothing has begun yet.
            guard made.record.limits == limits else { return (starting, trouble) = (false, Self.changed) }
            runner = made
            let began = await made.begin()
            starting = false
            if began { state.leavingAlone = nil; AwaySheet.say("On its own until " + clock.time(made.until) + ".") } else if state.leavingAlone == chat.id { trouble = made.trouble?.words(chat.name) }
            runner = nil
        }
    }
    /// Cancel, also while it starts: then nothing is sent, and the chat is in its mode again.
    private func close() {
        runner?.back()
        state.leavingAlone = nil
    }
    static func say(_ words: String) {
        guard !words.isEmpty, NSApp?.isActive == true else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
}

/// The line at the end of the conversation: from when to when the chat was on its own and why it stopped, and what is still
/// switched on from it, with the way back.
struct AwayLineView: View {
    let state: PickerState
    let chat: OpenChat?
    let note: ChatNote
    @Environment(\.chatType) private var type

    static let symbol = "figure.walk.departure"

    var body: some View {
        let still = chat.flatMap { chat in note.away.flatMap { state.awayStill(chat, $0) } }
        HStack(alignment: .firstTextBaseline, spacing: ChatStep.gap) {
            Image(systemName: Self.symbol).frame(width: ChatStep.mark).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                if !note.text.isEmpty { Text(note.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                if let still, let chat, let record = note.away {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(still).lineLimit(1).truncationMode(.middle)
                        Button(AwayWords.putBack) { state.awayPutBack(chat, record) }.buttonStyle(.plain).foregroundStyle(Color(nsColor: .linkColor)).fixedSize()
                            .help("As before: the chat starts again before its next message")
                    }
                }
            }
        }
        .font(type.stepFont).foregroundStyle(ChatInk.secondary)
        .padding(.vertical, 5)
        .accessibilityElement(children: .contain)
        .opacity(note.text.isEmpty && still == nil ? 0 : 1)
    }
}

/// Go On Without Me… and I'm Back in the menus, with why it can't be chosen under it.
struct AwayItem: View {
    let state: PickerState
    let chat: OpenChat
    var symbol: String?

    static let title = "Go On Without Me…", back = "I’m Back"

    var body: some View {
        if chat.away != nil {
            MenuButton(title: Self.back, symbol: symbol, note: nil) { state.awayAct(chat) }
        } else {
            let why = state.awayRefusal(chat)
            MenuButton(title: Self.title, symbol: symbol, note: why, off: why != nil) { state.awayAct(chat) }
        }
    }
}
