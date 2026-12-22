import AppKit
import SwiftUI

/// What the sheet Keep as Benchmark Task is about to keep, and how trying it goes (see BenchOwn.swift).
@MainActor @Observable
final class KeepTaskEditor: Identifiable {
    /// Where the task begins: with the files from before this message, or from before the chat's first.
    enum Start: CaseIterable, Sendable {
        case message, chat
        var title: String {
            switch self {
            case .message: "Before this message"
            case .chat: "Before the first message of this chat"
            }
        }
    }
    /// What the person chose, for `Port.keep`.
    struct Choice: Equatable, Sendable {
        var title: String
        var words: String
        var start: Start
        var take: [String]
    }
    /// What the sheet needs of the app.
    struct Port {
        /// The message, or all of them one under the other.
        var words: @MainActor (Start) -> String
        /// Every file changed from there on, by its path in the project.
        var changed: @MainActor (Start) async -> [String]
        /// The folders that git leaves out and the check may need, and how much one is (`ProjectNeeds`).
        var needs: @MainActor () async -> [String]
        var size: @MainActor (String) async -> Int64
        /// Tries it and keeps it (`BenchOwn.keep`).
        var keep: @MainActor (Choice, CheckStop, @escaping @Sendable (OwnTrial.Step) async -> Void) async -> BenchOwn.Outcome
        /// How many tasks there are now.
        var count: @MainActor () -> Int
    }
    enum Phase: Equatable {
        case asking
        case trying(OwnTrial.Step)
        case kept(Int)
        case refused(OwnRefusal)
    }

    let project: String
    let check: ProjectCheck
    /// The chat has an earlier message, and a picture from before its first.
    let earlier: Bool
    var title: String
    var words: String
    private(set) var start = Start.message
    /// The tests changed from there on, which no harness gets to see. Nil until it is known.
    private(set) var hidden: [String]?
    private(set) var needs: [String] = []
    private(set) var sizes: [String: Int64] = [:]
    /// The folders that stay behind.
    var without = Set<String>()
    private(set) var phase = Phase.asking

    @ObservationIgnored private let port: Port
    @ObservationIgnored private var stop: CheckStop?

    init(project: String, title: String, check: ProjectCheck, earlier: Bool, port: Port) {
        self.project = project
        self.title = title
        self.check = check
        self.earlier = earlier
        self.port = port
        words = port.words(.message)
    }

    /// Another beginning. The words follow it as long as the person has not written any of their own.
    func begin(_ next: Start) {
        guard next != start, next == .message || earlier else { return }
        if words == port.words(start) { words = port.words(next) }
        start = next
        hidden = nil
    }
    /// Looks up what the task will hide and what it can take along. Away from the sheet, which is there at once.
    func look() async {
        let start = start
        let changed = await port.changed(start)
        guard start == self.start else { return }
        hidden = CheckTests.among(changed, folder: project, command: check.command)
    }
    func find() async {
        needs = await port.needs()
        for name in needs { sizes[name] = await port.size(name) }
    }

    var choice: Choice? {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, let title = BenchOwn.name(title) else { return nil }
        return Choice(title: title, words: words, start: start, take: needs.filter { !without.contains($0) })
    }
    var trying: Bool { stop != nil }
    func tryAndKeep() {
        guard !trying, let choice else { return }
        let stop = CheckStop(), port = port
        self.stop = stop
        phase = .trying(.without)
        Task {
            let outcome = await port.keep(choice, stop) { [weak self] step in await self?.said(step, stop) }
            guard self.stop === stop else { return }
            self.stop = nil
            phase = switch outcome {
            case .kept: .kept(port.count())
            case .refused(let why): .refused(why)
            // The sheet is as it was before, to be changed or closed.
            case .stopped: .asking
            }
        }
    }
    private func said(_ step: OwnTrial.Step, _ stop: CheckStop) { if self.stop === stop { phase = .trying(step) } }
    /// From a refusal to the form. What was filled in is still there.
    func back() { if case .refused = phase { phase = .asking } }
    func stopTrying() { stop?.set(.person) }
    /// The sheet closes: nothing of it runs on, and nothing is kept.
    func close() {
        stop?.set(.closed)
        stop = nil
    }

    /// For the pictures.
    func show(_ phase: Phase, hidden: [String]? = nil, needs: [(String, Int64)] = []) {
        self.phase = phase
        self.hidden = hidden
        self.needs = needs.map(\.0)
        sizes = Dictionary(uniqueKeysWithValues: needs)
    }
}

/// The sheet: what the task is, what it begins with, how it is checked and what stays hidden; then, in its place, how
/// trying it goes.
struct KeepTaskSheet: View {
    @Bindable var editor: KeepTaskEditor
    /// How tall it may be: as the window it hangs in.
    var room = CGFloat.infinity
    var close: @MainActor () -> Void = {}
    var openBenchmark: @MainActor () -> Void = {}

    static let width: CGFloat = 540
    private static let labels: CGFloat = 54

    var body: some View {
        SheetRoom(height: room) { content }
            .frame(width: Self.width)
            .task { await editor.find() }
            .task(id: editor.start) { await editor.look() }
            .onDisappear { editor.close() }
    }
    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Keep as Benchmark Task").font(.title2.bold())
                Spacer()
                Text((editor.project as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }
            .padding([.top, .horizontal], 18)
            if editor.phase == .asking {
                asking
            } else {
                OwnTrialView(phase: editor.phase, stop: { editor.stopTrying() }, openBenchmark: openBenchmark, close: close, back: { editor.back() })
                    .padding(.horizontal, 18).padding(.vertical, 16)
            }
        }
    }

    @ViewBuilder private var asking: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("The benchmark gives this task to every harness and model you choose, each in a fresh copy of the project, and runs your check on the result.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text("Name").fontWeight(.semibold).frame(width: Self.labels, alignment: .leading)
                TextField("Name", text: $editor.title).labelsHidden().textFieldStyle(.roundedBorder)
            }
            HStack(alignment: .top, spacing: 0) {
                Text("Task").fontWeight(.semibold).frame(width: Self.labels, alignment: .leading).padding(.top, 6)
                VStack(alignment: .leading, spacing: 5) {
                    KeepTaskWords(text: $editor.words)
                        .padding(.horizontal, 2).padding(.vertical, 4)
                        .frame(height: editor.start == .chat ? 130 : 52)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.separator))
                        .accessibilityLabel("Task")
                    Text("Every harness gets exactly these words. Add what you only said later.")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            settings
            Text("The task is a copy of the project's code. It stays on this Mac.").font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 16)
        Divider()
        HStack(spacing: 8) {
            Spacer()
            Button("Cancel", action: close).keyboardShortcut(.cancelAction)
            Button("Try and Keep") { editor.tryAndKeep() }
                .buttonStyle(.borderedProminent).disabled(editor.choice == nil)
                .help("Runs the check without the change and twice with it, in the benchmark's sandbox, and keeps the task if it can tell the two apart")
        }
        .padding(16)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Starts")
                Spacer()
                Picker("Starts", selection: Binding(get: { editor.start }, set: { editor.begin($0) })) {
                    ForEach(KeepTaskEditor.Start.allCases.filter { $0 == .message || editor.earlier }, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
            .padding(.horizontal, 10).frame(height: 40)
            Divider().padding(.leading, 10)
            HStack(spacing: 5) {
                Text("Passes When")
                Spacer(minLength: 12)
                Text(editor.check.command).font(.body.monospaced()).lineLimit(1).truncationMode(.tail).help(editor.check.command)
                Text("passes").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).frame(height: 37)
            Divider().padding(.leading, 10)
            row("Hidden From the Harness", hiddenWords) {
                VStack(alignment: .trailing, spacing: 2) {
                    let tests = editor.hidden ?? []
                    ForEach(tests.prefix(tests.count > 3 ? 2 : 3), id: \.self) { path in
                        Text(path).font(.callout.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    }
                    if tests.count > 3 { Text("and \(tests.count - 2) more").font(.callout).foregroundStyle(.secondary) }
                    if editor.hidden == [] { Text("None").foregroundStyle(.secondary) }
                }
                .help((editor.hidden ?? []).joined(separator: "\n"))
            }
            ForEach(editor.needs, id: \.self) { name in
                Divider().padding(.leading, 10)
                row("Take \(name) Along", (editor.sizes[name].map { $0.formatted(.byteCount(style: .file).locale(Locale(identifier: "en_US"))) + ". " } ?? "")
                    + "It isn't in git, but the check may need it.") {
                    Toggle("Take \(name) Along", isOn: Binding(get: { !editor.without.contains(name) },
                                                               set: { if $0 { editor.without.remove(name) } else { editor.without.insert(name) } }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                        .help("It takes no extra room on the disk until something in it changes")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quinary.opacity(0.7), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
    private var hiddenWords: String {
        let who = editor.start == .chat ? "This chat" : "This turn"
        return switch editor.hidden?.count {
        case nil: "Tests that it changed are put in place only to check the result."
        case 0: who + " changed no tests."
        case 1: who + " changed it. It is put in place only to check the result."
        default: who + " changed them. They are put in place only to check the result."
        }
    }
    private func row(_ title: String, _ text: String, @ViewBuilder _ value: () -> some View) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(text).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 272, alignment: .leading)
            Spacer(minLength: 0)
            value()
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
    }
}

/// How trying a task goes, line by line, and how it ended.
struct OwnTrialView: View {
    let phase: KeepTaskEditor.Phase
    /// A task that was kept before is tried again: it stays, and there is nothing to keep.
    var again = false
    var stop: @MainActor () -> Void = {}
    var openBenchmark: @MainActor () -> Void = {}
    var close: @MainActor () -> Void = {}
    /// To the form again, as it was filled in.
    var back: (@MainActor () -> Void)?

    private enum Mark { case done, working, waiting, failed }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch phase {
            case .asking: EmptyView()
            case .trying(let step):
                line(step == .without ? .working : .done, "Without the change, the check fails")
                line(step == .without ? .waiting : .working, "With the change, it passes, twice", step == .with(2) ? "Second time…" : nil)
                if !again { line(.waiting, "Kept") }
                buttons { Button("Stop", action: stop).keyboardShortcut(.cancelAction).help(again ? "Ends the trial" : "Ends the trial. Nothing is kept.") }
            case .kept(let count):
                line(.done, "Without the change, the check fails")
                line(.done, "With the change, it passes, twice")
                if !again { line(.done, "Kept. My Tasks has \(count == 1 ? "1 task" : "\(count) tasks").") }
                buttons {
                    if !again { Button("Open Benchmark", action: openBenchmark) }
                    Button("Done", action: close).buttonStyle(.borderedProminent).closesSheet(close)
                }
            case .refused(let why):
                line(.failed, why.title, why.text)
                if let output = why.output, !output.isEmpty {
                    ChatOutputView(output: output, tail: true, yields: true).padding(.leading, 22)
                }
                buttons {
                    if let back { Button("Back", action: back).help("To what you filled in") }
                    Button("Close", action: close).keyboardShortcut(.cancelAction)
                }
            }
        }
    }

    private func line(_ mark: Mark, _ title: String, _ text: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Group {
                switch mark {
                case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .working: ProgressView().controlSize(.mini).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                case .waiting: Image(systemName: "circle.dotted").foregroundStyle(.tertiary)
                case .failed: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                }
            }
            .frame(width: 14)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(mark == .waiting ? .secondary : .primary).fixedSize(horizontal: false, vertical: true)
                if let text { Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
        .accessibilityValue(mark == .done ? "Done" : mark == .working ? "At work" : mark == .failed ? "Failed" : "")
    }
    private func buttons(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 8) {
            Spacer()
            content()
        }
        .padding(.top, 2)
    }
}

/// The task's words: a plain editor, so that a command in them stays as it was typed.
private struct KeepTaskWords: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        PlainTextEditor.plain(view)
        view.drawsBackground = false
        view.font = .preferredFont(forTextStyle: .body)
        view.textContainerInset = NSSize(width: 0, height: 2)
        view.string = text
        view.delegate = context.coordinator
        view.setAccessibilityLabel("Task")
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        // Only what changed elsewhere, as with another beginning: the selection stays while the person types.
        if let view = scroll.documentView as? NSTextView, view.string != text, !view.hasMarkedText() { view.string = text }
    }
    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func textDidChange(_ notification: Notification) {
            if let view = notification.object as? NSTextView { text.wrappedValue = view.string }
        }
    }
}

// MARK: In a chat

/// The "…" beside Copy Reply, with Keep as Benchmark Task…: dimmed with the reason where a turn can't be kept.
struct KeepTurnMenu: View {
    let turn: OwnTurn
    var keep: @MainActor () -> Void = {}

    var body: some View {
        Menu { KeepTurnItem(turn: turn, keep: keep) } label: {
            Image(systemName: "ellipsis").font(.system(size: 11)).foregroundStyle(ChatInk.secondary).frame(width: 18, height: 18).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("More for this turn")
        .accessibilityLabel("More")
    }
}
/// The menu as it is under a reply in the column. A view of its own, so that only it is gone through when a turn can be kept.
struct ChatKeepMenu: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    let turn: String
    var body: some View { KeepTurnMenu(turn: state.keeps(conversation, turn)) { state.keepTask(chat, turn) } }
}
/// The item itself, for that menu and any other.
struct KeepTurnItem: View {
    let turn: OwnTurn
    var keep: @MainActor () -> Void = {}

    var body: some View {
        MenuButton(title: OwnTurn.title, note: turn.reason, off: turn != .ready, action: keep)
    }
}

// MARK: In the benchmark window

/// My Tasks chosen in the benchmark window: the tasks, each with its project, its date and what can be done with it.
struct OwnTasksList: View {
    struct Actions {
        var tryAgain: @MainActor (OwnTask) -> Void = { _ in }
        var rename: @MainActor (OwnTask) -> Void = { _ in }
        var show: @MainActor (URL) -> Void = { _ in }
        var delete: @MainActor (_ id: String, _ title: String) -> Void = { _, _ in }
    }
    let listing: BenchOwn.Listing
    /// The tasks' folder.
    let root: URL
    /// A benchmark runs, or one of them is being tried: they can be looked at.
    var locked = false
    var actions = Actions()

    static let empty = "Keep a turn as a benchmark task from its menu in a chat."

    var body: some View {
        if listing.tasks.isEmpty, listing.broken.isEmpty {
            Text(Self.empty).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(listing.tasks) { task in
            row(task.title, task.project + " · " + Self.day(task.origin.kept)) {
                Button("Try Again") { actions.tryAgain(task) }.disabled(locked).help("Runs the check without the change and twice with it, as when it was kept")
                Button("Rename…") { actions.rename(task) }.disabled(locked)
                Button("Show in Finder") { actions.show(task.task.folder) }
                Divider()
                Button("Delete…", role: .destructive) { actions.delete(task.id, task.title) }.disabled(locked)
            }
        }
        ForEach(listing.broken) { task in
            row(task.title, "Can't be run. " + task.why, broken: true) {
                Button("Show in Finder") { actions.show(root.appendingPathComponent(task.id)) }
                Divider()
                Button("Delete…", role: .destructive) { actions.delete(task.id, task.title) }.disabled(locked)
            }
        }
    }
    private func row(_ title: String, _ text: String, broken: Bool = false, @ViewBuilder _ items: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(1).truncationMode(.tail)
                Text(text).font(.subheadline).foregroundStyle(broken ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Menu { items() } label: { Image(systemName: "ellipsis.circle").foregroundStyle(.secondary) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("More for \(title)")
        }
    }
    static func day(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day().locale(Locale(identifier: "en_US"))) }
}

/// Over a result of the person's own tasks: that it compares nobody yet. Nothing from six tasks on.
struct OwnResultNote: View {
    let result: BenchResult

    var body: some View {
        if let text = OwnNote.text(result) {
            Label { Text(text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "info.circle") }
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// The items of the Export menu for a result of the person's own tasks.
struct OwnExportItems: View {
    let tasks: Int
    var export: @MainActor (BenchExport.Kind) -> Void = { _ in }

    var body: some View {
        let offers = OwnExport.offers(tasks)
        ForEach(offers.indices, id: \.self) { index in
            if index > 0, offers[index - 1].enabled, !offers[index].enabled { Divider() }
            MenuButton(title: offers[index].title, note: offers[index].text, off: !offers[index].enabled) { export(offers[index].kind) }
        }
    }
}
