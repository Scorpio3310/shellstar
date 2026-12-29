import SwiftUI

/// What the sheet and a task's card ask of the app. The list does the rest itself.
struct LaterActions {
    /// Whether a result still offers something: not Commit… once all of it is committed.
    var offers: @MainActor (LaterTask, LaterResult.Action) -> Bool = { _, _ in true }
    /// Opens the sheet that a task needs: Keep to This Folder, or Check After Each Turn. Nothing is chosen there for the
    /// person. `RunLater.look` once it has closed.
    var fix: @MainActor (LaterTask, LaterReadiness.Fix) -> Void = { _, _ in }
    /// Review, Commit… and Open. Run Again is the list's own.
    var act: @MainActor (LaterTask, LaterResult.Action) -> Void = { _, _ in }
    /// Shows a task that is at work.
    var show: @MainActor (LaterTask) -> Void = { _ in }
    /// Shows the list, from a task's card.
    var list: @MainActor () -> Void = {}
    var close: @MainActor () -> Void = {}
}

/// The words the sheet has for the list as a whole.
enum LaterWords {
    /// On the right of the title.
    static func head(_ list: LaterList, live: RunLater.Live?, now: Date, clock: LaterClock = LaterClock()) -> String {
        if let night = list.night {
            let over = list.tasks.count { night.contains($0.id) && $0.result != nil }
            return "Task \(min(over + 1, night.count)) of \(night.count)"
        }
        if let armed = list.armed { return "Starts " + lowered(clock.day(armed, now: now)) }
        if list.waiting.isEmpty, !list.finished.isEmpty { return LaterList.count(list.finished) }
        return list.tasks.count == 1 ? "1 task" : "\(list.tasks.count) tasks"
    }
    private static func lowered(_ text: String) -> String { text.prefix(1).lowercased() + text.dropFirst() }

    /// "Start 4 at 23:00", and "Start 4" for now.
    static func start(_ count: Int, at date: Date?, clock: LaterClock = LaterClock()) -> String {
        "Start" + (count == 0 ? "" : " \(count)") + (date.map { " at " + clock.time($0) } ?? "")
    }
    static func limit(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) minutes" : minutes == 60 ? "1 hour" : "\(minutes / 60) hours"
    }
    /// What a task at work does now.
    static func doing(_ live: RunLater.Live) -> String {
        let time = live.worked < 60 ? "" : " · " + LaterClock.length(live.worked)
        switch live.doing {
        case nil: return "Getting ready"
        case .waiting(let name): return "Waiting for " + (name ?? "the engine")
        case .working: return "Working" + time
        case .checking: return "Running its check" + time
        case .asking: return "Asks you something"
        case .resting, .gone: return "Finishing"
        }
    }
    static func about(_ task: LaterTask, project: Bool = true) -> String {
        let model = task.model.split(separator: "/").last.map(String.init) ?? task.model
        return [project ? task.project : "", Harness.named(task.harness).name, model].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    static func before(lid: Bool) -> String {
        "Keeps the Mac awake until the list is done. " + (lid ? "Leave the lid open and the charger in. " : "")
            + "Each task works in a worktree of its own, from the last commit."
    }
    static let after = "Each task is in a worktree of its own. Nothing was merged."
    static let empty = "No tasks yet. Write a message in a new chat, hold the Send button and choose Run Later."
    static let unsaved = "The list could not be saved, so it can't start. Look at the space on your disk."
}

/// The sheet Run Later: the tasks with what each still needs, when they run and how long, and in the morning the same list
/// with what came of each.
struct RunLaterSheet: View {
    let later: RunLater
    /// How tall it may be: as the window it hangs in. With more tasks than fit the list scrolls, and the buttons stay.
    var room = CGFloat.infinity
    var actions = LaterActions()
    /// What the app has a sheet for. A task that needs something else says it without a button.
    var fixes: Set<LaterReadiness.Fix> = [.fence, .check]
    var clock = LaterClock()
    /// Whether this Mac has a lid that must stay open.
    var lid = BenchMac.lid
    /// The pictures stand still at a time of their own.
    var at: Date?
    /// The moment that the last drawing stands for. A key may have the button's action from an earlier one, so that reads the hour at the
    /// press and brings nothing along.
    @State private var drawn = Drawn()
    private final class Drawn { var now = Date() }

    static let width: CGFloat = 620

    var body: some View {
        // The hours on offer and the words "Today" and "Tomorrow" follow the clock while the sheet is open.
        SheetRoom(height: room) { TimelineView(.everyMinute) { context in content(at ?? context.date) } }
            .frame(width: Self.width)
            .task { later.look() }
            // It may have ended while the sheet was open: then that has been seen as well.
            .onDisappear { later.seen() }
    }

    private var list: LaterList { later.list }
    private var idle: Bool { !later.running && list.armed == nil }

    private func content(_ now: Date) -> some View {
        drawn.now = now
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Run Later").font(.title2.bold())
                Spacer()
                Text(LaterWords.head(list, live: later.live, now: now, clock: clock)).lineLimit(1).foregroundStyle(.secondary)
            }
            .padding([.top, .horizontal], 18)
            VStack(alignment: .leading, spacing: 14) {
                if let word = list.word { LaterNote(words: word.words(clock), tint: .orange, symbol: "exclamationmark.triangle.fill").font(.callout) }
                if later.unsaved { LaterNote(words: LaterWords.unsaved, tint: .red, symbol: "xmark.octagon.fill").font(.callout) }
                if list.tasks.isEmpty {
                    Text(LaterWords.empty).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    // Two tasks are in view however small the window is.
                    ScrollView { tasks }.frame(minHeight: min(96, CGFloat(list.tasks.count) * 48)).scrollBounceBehavior(.basedOnSize)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                if idle, !list.waiting.isEmpty { settings(now) }
                if !list.tasks.isEmpty {
                    Text(list.waiting.isEmpty && !later.running ? LaterWords.after : LaterWords.before(lid: lid))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 16)
            Divider()
            HStack(spacing: 8) { foot(now) }.padding(16)
        }
    }

    private var tasks: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(list.tasks.enumerated()), id: \.element.id) { index, task in
                if index > 0 { Divider().padding(.leading, 34) }
                LaterRow(task: task, place: index + 1, ready: later.ready[task.id], live: later.live?.id == task.id ? later.live : nil,
                         fixes: fixes, clock: clock, offers: { actions.offers(task, $0) }, act: { act(task, $0) }, fix: { actions.fix(task, $0) }, show: { actions.show(task) })
                    .modifier(LaterMoves(task: task, later: later))
            }
        }
        .laterBox()
    }

    private func settings(_ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            row("Start") {
                Picker("Start", selection: setting(\.hour)) {
                    Text("Now").tag(Int?.none)
                    Divider()
                    ForEach(LaterSettings.choices(now: now, calendar: clock.calendar), id: \.hour) { choice in
                        Text(clock.day(choice.date, now: now)).tag(Int?.some(choice.hour))
                    }
                }
            }
            Divider().padding(.leading, 10)
            row("Give Each at Most") {
                Picker("Give Each at Most", selection: setting(\.minutes)) {
                    ForEach(LaterSettings.limits, id: \.self) { Text(LaterWords.limit($0)).tag($0) }
                }
            }
            Divider().padding(.leading, 10)
            row("Internet", list.settings.blocked ? "Tasks can still reach servers that run on this Mac." : "Tasks can reach whatever the project's chats can.") {
                Picker("Internet", selection: setting(\.blocked)) {
                    Text("Blocked").tag(true)
                    Text("As in the Project").tag(false)
                }
            }
        }
        .laterBox()
    }
    private func row(_ title: String, _ note: String? = nil, @ViewBuilder _ choice: () -> some View) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let note { Text(note).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            choice().labelsHidden().fixedSize()
        }
        .padding(.horizontal, 10).padding(.vertical, 8).frame(minHeight: 36)
    }
    private func setting<Value>(_ path: WritableKeyPath<LaterSettings, Value>) -> Binding<Value> {
        Binding { list.settings[keyPath: path] } set: { value in
            var settings = list.settings
            settings[keyPath: path] = value
            later.set(settings)
        }
    }

    @ViewBuilder private func foot(_ now: Date) -> some View {
        if later.running {
            Button("Stop the List") { later.stop() }.help("Ends the task at work. The others wait on.")
        } else if list.armed != nil {
            Button("Don't Start") { later.stop() }.help("The tasks stay in the list")
        } else if !list.finished.isEmpty {
            Button("Clear List") { later.clear() }.help("Takes the results off the list. The worktrees and the chats stay.")
        }
        Spacer()
        if idle, !list.waiting.isEmpty {
            // The date on the button is the one it starts at, whatever the clock says once it is pressed.
            Button("Close") { actions.close() }.keyboardShortcut(.cancelAction)
            Button(LaterWords.start(later.starting, at: date(now), clock: clock)) { later.start(at: date(drawn.now)) }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(later.starting == 0)
        } else {
            Button("Done") { actions.close() }.buttonStyle(.borderedProminent).closesSheet { actions.close() }
        }
    }
    private func date(_ now: Date) -> Date? { list.settings.hour.flatMap { LaterSettings.next($0, after: now, calendar: clock.calendar) } }
    private func act(_ task: LaterTask, _ action: LaterResult.Action) {
        if action == .runAgain { later.runAgain(task.id) } else { actions.act(task, action) }
    }
}

/// One task of the list: its place and what it needs, what it does now, or what came of it.
struct LaterRow: View {
    let task: LaterTask
    var place: Int?
    var ready: LaterReadiness?
    var live: RunLater.Live?
    var fixes: Set<LaterReadiness.Fix> = [.fence, .check]
    var clock = LaterClock()
    var offers: @MainActor (LaterResult.Action) -> Bool = { _ in true }
    var act: @MainActor (LaterResult.Action) -> Void = { _ in }
    var fix: @MainActor (LaterReadiness.Fix) -> Void = { _ in }
    var show: @MainActor () -> Void = {}

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            sign.frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(task.name).lineLimit(1).help(task.message)
                Text(second).font(.subheadline).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if let note = task.result?.note { said(note) }
                ForEach(notes.indices, id: \.self) { notes[$0].font(.subheadline) }
            }
            Spacer(minLength: 8)
            trailing.controlSize(.small).fixedSize()
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var sign: some View {
        if let result = task.result {
            Image(systemName: Self.symbol(result.tone)).foregroundStyle(Self.tint(result.tone)).accessibilityHidden(true)
        } else if task.running {
            if live?.doing == .asking { Image(systemName: Self.symbol(.warning)).foregroundStyle(.orange).accessibilityHidden(true) } else {
                ProgressView().controlSize(.mini)
            }
        } else {
            Text(place.map(String.init) ?? "").monospacedDigit().foregroundStyle(.secondary).fixedSize()
        }
    }
    private var second: String {
        if let result = task.result { return result.words(clock) }
        if task.running { return LaterWords.doing(live ?? RunLater.Live(id: task.id)) }
        return LaterWords.about(task)
    }
    private var notes: [LaterNote] {
        if let result = task.result {
            return (result.told ?? []).map { LaterNote(words: $0.words(clock), tint: .secondary, symbol: "arrow.clockwise") }
                + [result.because.map { LaterNote(words: $0, tint: .orange, symbol: "lock.open") },
                    result.sleeping(clock).map { LaterNote(words: $0, tint: .secondary, symbol: "moon.zzz") }].compactMap { $0 }
        }
        guard task.waiting, let ready else { return [] }
        let needs = ready.words.map { words in
            ready.level == .never ? LaterNote(words: words, tint: .red, symbol: "xmark.octagon.fill")
                : LaterNote(words: words, tint: .orange, symbol: "exclamationmark.triangle.fill")
        }
        return [needs].compactMap { $0 } + ready.notes.map { LaterNote(words: $0, tint: .secondary, symbol: "info.circle") }
    }
    @ViewBuilder private var trailing: some View {
        if let result = task.result {
            HStack(spacing: 8) { ForEach(result.actions.filter(offers), id: \.self) { action in Button(action.title) { act(action) } } }
        } else if task.running {
            Button("Open", action: show).disabled(live?.doing == nil)
        } else if let ready {
            if let fix = ready.fix, fixes.contains(fix) {
                Button(fix.title) { self.fix(fix) }
            } else if ready.starts {
                Label("Ready", systemImage: "checkmark").foregroundStyle(.secondary).font(.callout)
            } else {
                Text(ready.level == .never ? "Won't start" : "Not ready").foregroundStyle(.secondary).font(.callout)
            }
        }
    }

    /// The question nobody answered, or the last lines of the failed check: all there is of it in the tooltip.
    private func said(_ note: String) -> some View {
        let failing = if case .failing = task.result?.kind { true } else { false }
        return Text(failing ? LaterResult.telling(note) : "“\(note)”")
            .font(failing ? .caption.monospaced() : .subheadline).foregroundStyle(.secondary)
            .lineLimit(failing ? 2 : 3).truncationMode(.tail).textSelection(.enabled).help(note)
    }

    static func symbol(_ tone: LaterResult.Tone) -> String {
        switch tone {
        case .good: "checkmark.circle.fill"
        case .plain: "checkmark.circle"
        case .warning: "exclamationmark.triangle.fill"
        case .bad: "xmark.circle.fill"
        case .quiet: "minus.circle"
        }
    }
    static func tint(_ tone: LaterResult.Tone) -> AnyShapeStyle {
        switch tone {
        case .good: AnyShapeStyle(.green)
        case .warning: AnyShapeStyle(.orange)
        case .bad: AnyShapeStyle(.red)
        case .plain, .quiet: AnyShapeStyle(.secondary)
        }
    }
}

/// A sheet as tall as what is in it, and no taller than `height`, its window's: then what can scroll in it gives way. What
/// can't is never cut off, so that the buttons at its end stay in reach.
struct SheetRoom: Layout {
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.reduce(CGSize.zero) { size, view in
            let whole = view.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
            let least = whole.height > height ? view.sizeThatFits(ProposedViewSize(width: proposal.width, height: 0)).height : 0
            return CGSize(width: max(size.width, whole.width), height: max(size.height, min(whole.height, height), least))
        }
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews { view.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
    }
}

/// A line with a sign before it, under a task's name or over the list.
struct LaterNote: View {
    let words: String
    let tint: Color
    let symbol: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
            Text(words).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Dragging a task that waits to another place, and the same from its menu and for VoiceOver.
private struct LaterMoves: ViewModifier {
    let task: LaterTask
    let later: RunLater
    @State private var over = false

    func body(content: Content) -> some View {
        if task.waiting {
            content
                .contentShape(Rectangle())
                .overlay(alignment: .top) { if over { Rectangle().fill(.tint).frame(height: 2) } }
                .draggable(task.id.uuidString)
                .dropDestination(for: String.self) { items, _ in
                    guard let id = items.first.flatMap(UUID.init(uuidString:)) else { return false }
                    later.move(id, to: task.id)
                    return true
                } isTargeted: { over = $0 }
                .contextMenu {
                    Button("Move Up") { later.move(task.id, by: -1) }.disabled(later.list.place(task.id) == 1)
                    Button("Move Down") { later.move(task.id, by: 1) }.disabled(later.list.place(task.id) == later.list.waiting.count)
                    Divider()
                    Button("Remove") { later.remove(task.id) }
                }
                .accessibilityAction(named: "Move Up") { later.move(task.id, by: -1) }
                .accessibilityAction(named: "Move Down") { later.move(task.id, by: 1) }
        } else {
            content.contextMenu {
                if task.result != nil { Button("Remove from List") { later.remove(task.id) } }
            }
        }
    }
}

/// A task that waits, as a click on it in the sidebar shows it: everything can still be changed.
struct LaterTaskCard: View {
    let later: RunLater
    let id: UUID
    var actions = LaterActions()
    /// Whose words they are goes with them: the card may be showing another task by the time they are kept.
    @State private var draft: (id: UUID, text: String)?
    @FocusState private var writing: Bool

    var body: some View {
        if let task = later.list[id], let place = later.list.place(id) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "clock").imageScale(.small).frame(width: 14)
                    Text("Later, " + (later.running && place == 1 ? "next" : LaterClock.ordinal(place)) + " in the list")
                }
                .font(.callout).foregroundStyle(ChatInk.secondary)
                TextField("Message", text: Binding { draft?.id == id ? draft?.text ?? "" : task.message } set: { draft = (id, $0) }, axis: .vertical)
                    .labelsHidden().textFieldStyle(.plain).lineLimit(3 ... 12).focused($writing)
                    .padding(.horizontal, 7).padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.quaternary))
                    .onSubmit(keep)
                    .onChange(of: writing) { if !writing { keep() } }
                    .onDisappear(perform: keep)
                    .accessibilityLabel("The task's message")
                Text(LaterWords.about(task, project: false)).font(.callout).foregroundStyle(ChatInk.secondary)
                if let ready = later.ready[id], let words = ready.words {
                    LaterNote(words: words, tint: ready.level == .never ? .red : .orange,
                              symbol: ready.level == .never ? "xmark.octagon.fill" : "exclamationmark.triangle.fill").font(.callout)
                }
                HStack(spacing: 8) {
                    Button("Remove") {
                        draft = nil
                        later.remove(id)
                    }
                    Spacer()
                    Button("Open List…") {
                        keep()
                        actions.list()
                    }
                    Button("Run Now") {
                        keep()
                        later.runNow(id)
                    }
                    .disabled(later.ready[id]?.starts != true)
                    .help("Runs this task now, by the list's rules: in a worktree of its own, kept to it, and checked")
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .task(id: id) { later.look() }
        }
    }
    private func keep() {
        if let draft { later.edit(draft.id, message: draft.text) }
        draft = nil
    }
}

/// The card of a task in the project's place, as a click on its row in the sidebar shows it.
struct LaterTaskPage: View {
    let state: PickerState
    let id: LaterTask.ID

    var body: some View {
        ScrollView {
            LaterTaskCard(later: state.later, id: id, actions: state.laterActions())
                .padding(16).background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .frame(maxWidth: 560).padding(24).frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// A task that waits, under its project's chats: a clock, its name, and its place in the list.
struct SidebarLaterRow: View {
    let task: LaterTask
    /// "Later, 2nd".
    let line: String
    var chosen = false
    /// Its harness is named: it isn't the one its project uses.
    var named = false
    /// Where the middle of the clock is, as a chat's mark is measured (`SidebarChatRow`).
    @State private var centre: CGFloat = 0
    @Environment(\.sidebarRowSize) private var size
    @Environment(\.sidebarLit) private var lit

    var body: some View {
        let small = SidebarText.small(size), quiet = SidebarTone.quiet(lit), harness = Harness.named(task.harness)
        Label {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(task.name).fontWeight(chosen ? .medium : .regular).lineLimit(1).truncationMode(.tail).foregroundStyle(lit ? .white : .primary)
                        Spacer(minLength: 4)
                        if named { Text(harness.short).font(small).foregroundStyle(quiet).lineLimit(1).fixedSize() }
                    }
                    Text(line).font(small).foregroundStyle(quiet).lineLimit(1)
                }
            } icon: {
                Image(systemName: "circle.fill").foregroundStyle(.clear)
                    .overlay { Image(systemName: "clock").foregroundStyle(lit ? .white : SidebarTone.grey).fixedSize() }
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("SidebarLaterRow")).midX } action: { middle in
                        if abs(middle - centre) > 0.75 { centre = middle.rounded() }
                    }
            }
            .coordinateSpace(.named("SidebarLaterRow"))
            .padding(.leading, -centre)
        } icon: {
            Image(systemName: "folder").hidden()
        }
        .help(task.message)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(task.name), \(harness.name)")
        .accessibilityValue(line)
    }
}

private extension View {
    /// The look of a group of rows in the app's sheets.
    func laterBox() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .background(.quinary.opacity(0.7), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}
