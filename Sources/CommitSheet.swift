import SwiftUI
import AppKit

// The sheet of Commit…: the files with a tick each, the message with the model's draft, and what a hook said when it
// refused. What it does to the repository is in GitCommit.swift.

struct GitLineView: View {
    let line: GitLine
    /// Nil once a later line has the next step.
    let act: (() -> Void)?
    @Environment(\.chatType) private var type

    var body: some View {
        HStack(spacing: ChatStep.gap) {
            Image(systemName: line.symbol).imageScale(.small).frame(width: ChatStep.mark).accessibilityHidden(true)
            Text(line.text).lineLimit(1).truncationMode(.tail)
            if let act, let next = line.next {
                Button(next, action: act).buttonStyle(.plain).foregroundStyle(Color(nsColor: .linkColor)).fixedSize()
            }
        }
        .font(type.stepFont).foregroundStyle(ChatInk.secondary)
        .padding(.vertical, 5)
        .accessibilityElement(children: .contain)
    }
}

// MARK: While git is at it

/// What a sheet knows of the commit or the merge that it began: the word to stop it, and the hook it is at.
@MainActor @Observable final class GitGoing {
    private(set) var run: GitRun?
    private(set) var hook: String?
    var stopping = false
    @ObservationIgnored private var watch: Task<Void, Never>?
    /// A hook is named once it takes longer than this.
    static let soon: Duration = .seconds(3)

    func begin() -> GitRun {
        let run = GitRun()
        (self.run, hook, stopping) = (run, nil, false)
        watch = Task { [weak self] in
            try? await Task.sleep(for: Self.soon)
            while !Task.isCancelled {
                let hook = await run.hook()
                guard !Task.isCancelled, let self else { return }
                self.hook = hook
                try? await Task.sleep(for: .seconds(1))
            }
        }
        return run
    }
    func end() {
        watch?.cancel()
        (run, hook, stopping) = (nil, nil, false)
    }
    func stop() {
        stopping = true
        run?.stop()
    }
    /// For a picture.
    func show(hook: String?, stopping: Bool = false) { (self.hook, self.stopping) = (hook, stopping) }
}
/// In the foot of a sheet, at its left: that git is at it, and in which hook of the repository's.
struct GitGoingLine: View {
    let going: GitGoing
    let doing: String
    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(going.hook.map { "The \($0) hook is running…" } ?? doing).font(.callout).foregroundStyle(ChatInk.secondary).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}
/// In the place of Cancel while git is at it: ends git and what it started.
struct GitStopButton: View {
    let going: GitGoing
    var body: some View {
        Button(going.stopping ? "Stopping…" : "Stop") { going.stop() }.keyboardShortcut(.cancelAction).disabled(going.stopping)
            .help("Ends git and the hook it is at. The folder stays as it was.")
    }
}
/// A command for a terminal, to copy.
struct GitCommandRow: View {
    let command: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(command).font(.system(.callout, design: .monospaced)).lineLimit(6).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Copy") { GitDesk.copy([command]) }.controlSize(.small)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
    }
}
/// On the project's page: a merge from before that is not settled, and what can be done about it.
struct GitPendingCard: View {
    let merge: GitPending
    let again: () -> Void
    @State private var stopping = false
    var body: some View {
        GitBox {
            GitStateRow(tone: .warning, text: merge.words) {
                if let run = merge.run {
                    Button(stopping ? "Stopping…" : "Stop It") {
                        stopping = true
                        run.stop()
                    }
                    .disabled(stopping).help("Ends git and the hook it is at, and takes the merge back")
                } else {
                    Button("Look Again", action: again).help("Takes the merge back, if nothing is in the way any more")
                }
            }
            if let command = merge.command { GitCommandRow(command: command) }
        }
        .onChange(of: merge.run) { stopping = false }
    }
}

// MARK: What the sheet knows

@MainActor @Observable final class CommitModel: Identifiable {
    struct Row: Identifiable, Equatable {
        /// Nil for a file outside the project, which is only shown.
        var change: GitChange?
        var shown: String
        var badge: String?
        var note: String?
        var id: String { change.map { "in:" + $0.path.text } ?? "out:" + shown }
        var can: Bool { change != nil && change?.kind != .nested }
    }
    enum Draft: Equatable {
        /// None was asked for, or it was stopped, or there is one.
        case quiet
        case writing(String)
        case silent
        /// The model is on another computer, and nothing is sent there without a click.
        case remote(String)
    }
    enum Problem: Equatable {
        case hook(String, [String])
        case words(String)
    }

    let chat: GitChat
    let work: GitWork
    /// How the model is asked. The checks put an answer of their own here.
    var ask: @Sendable (ModelNote.Source, String) async -> String? = { await ModelNote.ask($0, $1) }
    let going = GitGoing()
    private(set) var place: GitPlace?
    private(set) var state: GitState?
    private(set) var own: [Row] = []
    private(set) var others: [Row] = []
    private(set) var ticks: Set<GitPath> = []
    private(set) var draft = Draft.quiet
    private(set) var problem: Problem?
    private(set) var busy = false
    private(set) var copied = false
    /// The person changed files of the chat's since its last turn, so that what its check said is of other ones.
    private var changedSince = false
    /// The project's check, as it stands.
    var check: GitCheck? {
        var check = chat.check()
        if changedSince { check?.result = .stale }
        return check
    }
    /// The line of the commit that was made. The sheet closes then.
    private(set) var done: GitLine?
    var message = ""
    /// The last draft as it went into the field. What the person made of it since is theirs.
    @ObservationIgnored private var drafted: String?
    private(set) var asked = false
    @ObservationIgnored private var drafting: Task<Void, Never>?

    static let moved = "The files changed while this was open. Look at them again, then commit."

    init(_ chat: GitChat, work: GitWork) {
        self.chat = chat
        self.work = work
    }

    var branch: String { GitPath.shown(state?.branch ?? Git.repository(chat.folder)?.branch ?? "") }
    /// Without a branch, and in a folder that is gone, there is none to name.
    var title: String { state != nil && state?.branch == nil || branch.isEmpty ? "Commit" : "Commit to " + branch }
    var ticked: [GitChange] { (own + others).compactMap(\.change).filter { ticks.contains($0.path) } }
    /// Why nothing can be committed now.
    var obstacle: String? {
        if chat.working(place?.top ?? chat.folder) { return GitDesk.wait }
        guard let state else { return nil }
        return state.obstacle ?? ((own + others).contains(where: \.can) ? nil : GitDesk.committed)
    }
    var button: String { ticked.isEmpty ? "Commit" : ticked.count == 1 ? "Commit 1 File" : "Commit \(ticked.count) Files" }
    private var blank: Bool { message.allSatisfy(\.isWhitespace) }
    var ready: Bool { !busy && obstacle == nil && !ticked.isEmpty && !blank }
    /// A new draft may take the place of the last one, never of what the person wrote.
    var draftable: Bool { obstacle == nil && !busy && !ticked.isEmpty && (blank || message == drafted) }

    // MARK: The files

    /// Reads the files. The first time what the chat changed is ticked; later the ticks stay as the person has them.
    func load() async {
        let first = state == nil
        guard let place = await work.place(chat.folder) else {
            problem = .words(GitDesk.nowhere)
            return
        }
        do {
            let state = try await work.state(place)
            self.place = place
            await sort(state, place)
            self.state = state
        } catch {
            problem = .words(error.text)
            return
        }
        let there = Set((own + others).filter(\.can).compactMap(\.change?.path))
        ticks = first ? Set(own.filter(\.can).compactMap(\.change).filter { !$0.secret }.map(\.path)) : ticks.intersection(there)
        if first, blank { begin() }
    }

    /// Puts the chat's own files first, those a command of it changed among them. A file outside the project is shown with them, and can't be ticked.
    private func sort(_ state: GitState, _ place: GitPlace) async {
        var mine: Set<GitPath> = [], ran: Set<GitPath> = [], outside: [Row] = []
        let known = Dictionary(state.changes.flatMap { change in change.paths.map { (ChatChanges.plain(place.file($0)), change.path) } }) { first, _ in first }
        for file in chat.changed ?? [] {
            for path in [file.path] + (file.oldPath.map { [$0] } ?? []) {
                let whole = ChatChanges.absolute(path, folder: chat.folder)
                if ChatChanges.outside(path, folder: chat.folder) {
                    outside.append(Row(shown: GitPath.shown(shortened(ChatRevert.relative(path, folder: chat.folder))), badge: ChatFileBadge.outsideWords))
                    continue
                }
                if let found = known[ChatChanges.placed(path, folder: chat.folder)] ?? known[ChatChanges.resolved(whole)] { mine.insert(found) }
            }
        }
        for path in await chat.commanded() { if let found = known[path], mine.insert(found).inserted { ran.insert(found) } }
        // Asked once for all of them: each time the pictures are read again.
        let since = await chat.changedSince(state.changes.filter { mine.contains($0.path) && !$0.secret && $0.from == nil }.map { place.file($0.path) })
        changedSince = !since.isEmpty
        var own: [Row] = [], others: [Row] = []
        for change in state.changes {
            let isOwn = mine.contains(change.path)
            var row = Row(change: change, shown: shown(change.path, place))
            row.badge = change.kind == .nested ? "Another repository" : change.kind == .deleted ? "Deleted" : change.partly ? "Partly staged" : nil
            if change.secret { row.note = "Looks like a secret" }
            else if let from = change.from { row.note = "Was " + shown(from, place) }
            else if isOwn, since.contains(place.file(change.path)) { row.note = "You changed this after the chat" }
            else if ran.contains(change.path) { row.note = "By a command, or by you" }
            if isOwn { own.append(row) } else { others.append(row) }
        }
        self.own = own + outside
        self.others = others
    }
    /// A path as the project has it.
    private func shown(_ path: GitPath, _ place: GitPlace) -> String {
        guard !place.inner.isEmpty, path.within(place.inner) else { return path.shown }
        return GitPath(path.bytes.dropFirst(place.inner.bytes.count + 1)).shown
    }
    func tick(_ row: Row, _ on: Bool) {
        guard row.can, let path = row.change?.path, !busy else { return }
        if on { ticks.insert(path) } else { ticks.remove(path) }
    }

    // MARK: The draft

    /// The first draft comes by itself, where the model is on this Mac.
    private func begin() {
        guard !ticks.isEmpty, obstacle == nil else { return }
        guard let source = chat.source() else {
            draft = .silent
            asked = true
            return
        }
        if let host = source.host { draft = .remote(host) } else { write() }
    }
    /// Asks the model for a message. It is told of the ticked files, and of one that looks like a secret only the name.
    func write() {
        drafting?.cancel()
        asked = true
        guard draftable, let state, let place else { return }
        guard let source = chat.source() else {
            draft = .silent
            return
        }
        draft = .writing(source.name)
        let files = ticked, work = work, ask = ask
        drafting = Task { [weak self] in
            let told = await work.noted(files, as: state, in: place)
            guard !Task.isCancelled else { return }
            let answer = await ask(source, ModelNote.prompt(told, branch: state.branch ?? ""))
            guard !Task.isCancelled, let self else { return }
            guard let text = answer.flatMap(ModelNote.message) else {
                self.draft = .silent
                return
            }
            self.draft = .quiet
            self.take(text)
        }
    }
    /// Puts a draft in the field, unless the person has written there.
    private func take(_ text: String) {
        guard blank || message == drafted else { return }
        message = text
        drafted = text
    }
    func stop() {
        drafting?.cancel()
        drafting = nil
        if case .writing = draft { draft = .quiet }
    }

    // MARK: The commit

    func commit() async {
        guard ready, let state, let place else { return }
        stop()
        busy = true
        problem = nil
        copied = false
        let text = message
        let end = await work.commit(ticked, message: text, as: state, in: place, going: going.begin())
        going.end()
        switch end {
        case .done(let commit, let note):
            let subject = GitWork.message(text).split(separator: "\n").first.map(String.init) ?? ""
            let line = GitLine.committed(commit, subject: GitPath.shown(subject), linked: place.linked, note: note)
            chat.note(line)
            done = line
        case .refused(let hook, let output):
            // The hook may have put the files in order. The ticks and the message stay.
            await load()
            problem = .hook(hook, output)
        case .moved:
            await load()
            problem = .words(Self.moved)
        case .failed(let words): problem = .words(words)
        }
        busy = false
    }

    /// What the chat is told of a hook that refused.
    static func told(_ hook: String, _ output: [String]) -> String {
        "The repository's \(hook) hook refused the commit. Fix what it says, and leave the commit to me.\n\n" + output.map { "    " + $0 }.joined(separator: "\n")
    }
    /// Hands the hook's words to the chat. Whether they were sent, and not copied for the terminal.
    func hand(over board: NSPasteboard = .general) -> Bool {
        guard case .hook(let hook, let output) = problem else { return false }
        copied = !chat.hand(Self.told(hook, output), over: board)
        return !copied
    }

    /// Puts the model in a state for a picture.
    func show(place: GitPlace?, state: GitState, own: [Row], others: [Row], ticks: Set<GitPath>, message: String = "", draft: Draft = .quiet, asked: Bool = true, problem: Problem? = nil, busy: Bool = false) {
        (self.place, self.state, self.own, self.others, self.ticks) = (place, state, own, others, ticks)
        (self.message, self.draft, self.asked, self.problem, self.busy) = (message, draft, asked, problem, busy)
        drafted = message
    }
}

// MARK: The sheet

struct CommitSheet: View {
    @Bindable var model: CommitModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        GitSheetFrame(title: model.title, project: model.chat.project) {
            if model.state == nil, model.problem == nil {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 80)
            }
            if let obstacle = model.obstacle { GitBox { GitStateRow(text: obstacle) } }
            files
            if model.state != nil {
                CommitMessageField(model: model)
                if let check = model.check { CommitCheckLine(check: check) }
            }
            switch model.problem {
            case .hook(let hook, let output):
                GitProblemCard(title: "The repository's \(hook) hook refused", text: "Nothing was committed. Your ticks and your message stay.", output: output) {
                    Button("Copy") { GitDesk.copy(output) }
                } trailing: {
                    if model.copied { Text(GitDesk.pasted).foregroundStyle(ChatInk.secondary) }
                    Button("Send to Chat") { if model.hand() { dismiss() } }.buttonStyle(.borderedProminent)
                }
            case .words(let words): GitBox { GitStateRow(tone: .warning, text: words) }
            case nil: EmptyView()
            }
        } foot: {
            if model.busy { GitGoingLine(going: model.going, doing: "Committing…") }
            Spacer()
            if model.busy { GitStopButton(going: model.going) } else { Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction) }
            Button(model.button) { Task { await model.commit() } }
                .modifier(GitMainButton(on: !hooked)).disabled(!model.ready)
                // Return makes a new line in the message, so Command-Return commits from there.
                .background { Button("Commit") { Task { await model.commit() } }.keyboardShortcut(.return).disabled(!model.ready).opacity(0).accessibilityHidden(true) }
        }
        // A commit that has begun is seen to its end.
        .interactiveDismissDisabled(model.busy)
        .onDisappear { model.stop() }
        .onChange(of: model.done) { if model.done != nil { dismiss() } }
    }

    /// Then the blue button is the one that helps: Send to Chat.
    private var hooked: Bool { if case .hook = model.problem { true } else { false } }

    @ViewBuilder private var files: some View {
        let lists = VStack(alignment: .leading, spacing: 14) {
            if !model.own.isEmpty { list("Changed by This Chat", model.own) }
            if !model.others.isEmpty { list(model.chat.changed == nil || model.own.isEmpty ? "Changed in This Folder" : "Also Changed in This Folder", model.others) }
        }
        // As tall as the list is, up to what leaves room for the rest on a small screen.
        let rows = model.own + model.others, height = rows.reduce(0) { $0 + ($1.note == nil ? 28 : 43) }, most = hooked ? 200 : 300
        if height > most {
            ScrollView { lists }.frame(height: CGFloat(most))
        } else if !(model.own.isEmpty && model.others.isEmpty) { lists }
    }
    private func list(_ title: String, _ rows: [CommitModel.Row]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).fontWeight(.medium)
            GitBox {
                LongRows(items: rows, id: \.id, guess: { $0.note == nil ? 28 : 43 }) { row in
                    VStack(alignment: .leading, spacing: 0) {
                        if row.id != rows.first?.id { Divider().padding(.leading, 34) }
                        CommitFileRow(row: row, on: row.change.map { model.ticks.contains($0.path) } ?? false) { model.tick(row, $0) }
                    }
                }
            }
        }
    }
}

struct CommitFileRow: View {
    let row: CommitModel.Row
    let on: Bool
    let tick: (Bool) -> Void

    var body: some View {
        if row.can {
            Toggle(isOn: Binding(get: { on }, set: tick)) { line }.toggleStyle(GitTickStyle())
        } else {
            HStack(spacing: 8) {
                Image(systemName: "minus").foregroundStyle(.tertiary).frame(width: 15).accessibilityHidden(true)
                line
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .opacity(0.55)
            .accessibilityElement(children: .combine)
        }
    }
    private var line: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(row.shown).font(.system(.callout, design: .monospaced)).lineLimit(1).truncationMode(.middle).help(row.shown)
                    if let badge = row.badge { ChatFileBadge(words: badge) }
                }
                if let note = row.note { Text(note).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
            }
            Spacer(minLength: 8)
            if let added = row.change?.added, let removed = row.change?.removed { ChatCounts(added: added, removed: removed).font(.callout) }
        }
    }
}

/// A tick box with the whole row to click on.
struct GitTickStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(configuration.isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(nsColor: .controlBackgroundColor)))
                    .overlay {
                        if configuration.isOn { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white) }
                        else { RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color(nsColor: .tertiaryLabelColor)) }
                    }
                    .frame(width: 15, height: 15)
                configuration.label
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The message, with where its draft stands.
struct CommitMessageField: View {
    @Bindable var model: CommitModel
    var height: CGFloat = 80

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Message").fontWeight(.medium)
                Spacer()
                switch model.draft {
                case .writing(let name):
                    ProgressView().controlSize(.mini)
                    quiet("Drafting with \(name)…")
                    Button("Stop") { model.stop() }.controlSize(.small)
                case .silent:
                    quiet("The model did not answer.")
                    again
                case .remote(let host):
                    quiet("The draft sends the changes to \(host)")
                    again
                case .quiet: again
                }
            }
            GitMessageEditor(text: $model.message, label: "Commit message")
                .frame(height: height)
                .overlay(alignment: .topLeading) {
                    if model.message.isEmpty {
                        Text("What changed, and why").foregroundStyle(.tertiary).padding(.horizontal, 7).padding(.vertical, 6).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.quaternary))
        }
    }
    private func quiet(_ words: String) -> some View { Text(words).lineLimit(1).truncationMode(.middle).font(.callout).foregroundStyle(.secondary) }
    private var again: some View {
        Button(model.asked ? "Draft Again" : "Draft") { model.write() }.controlSize(.small).disabled(!model.draftable)
            .help(model.draftable ? "Ask the chat's model for a message" : model.ticked.isEmpty ? "Tick a file first" : "Empty the field for a new draft")
    }
}

struct CommitCheckLine: View {
    let check: GitCheck
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.seal").foregroundStyle(.secondary).accessibilityHidden(true)
            if check.result != .stale { Text(check.command).font(.callout.monospaced()).lineLimit(1).truncationMode(.tail) }
            Text(check.words).foregroundStyle(.secondary)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

/// A plain field with several lines, in the system's own text. Undo takes a draft back out.
struct GitMessageEditor: NSViewRepresentable {
    @Binding var text: String
    var label: String

    func makeCoordinator() -> PlainTextEditor.Coordinator { PlainTextEditor.Coordinator(text: $text) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        PlainTextEditor.plain(view)
        view.drawsBackground = false
        view.font = .preferredFont(forTextStyle: .body)
        view.textColor = .labelColor
        view.textContainerInset = NSSize(width: 2, height: 6)
        view.string = text
        view.delegate = context.coordinator
        view.setAccessibilityLabel(label)
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let view = scroll.documentView as? NSTextView, view.string != text, !view.hasMarkedText() else { return }
        let all = NSRange(location: 0, length: (view.string as NSString).length)
        // As if it had been typed, so that Undo knows of it.
        guard view.shouldChangeText(in: all, replacementString: text) else { return }
        // Into an empty field text comes without a font: it gets what typed text has.
        view.textStorage?.replaceCharacters(in: all, with: NSAttributedString(string: text, attributes: view.typingAttributes))
        view.didChangeText()
    }
}

// MARK: The parts the sheets share

struct GitSheetFrame<Content: View, Foot: View>: View {
    let title: String
    let project: String
    @ViewBuilder let content: Content
    @ViewBuilder let foot: Foot

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                // A long branch goes on in a second line, and the project's name stays whole unless it is long itself.
                Text(title).font(.title2.bold()).lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Text(project).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).fixedSize(horizontal: project.count <= 24, vertical: false).layoutPriority(-1)
            }
            .padding(.horizontal, 18).padding(.top, 18)
            VStack(alignment: .leading, spacing: 14) { content }
                .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 16)
            Divider()
            HStack(spacing: 8) { foot }.padding(16)
        }
        .frame(width: 540)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// The sheet's own button: blue, and what Return does. A sheet has one of them.
struct GitMainButton: ViewModifier {
    var on = true
    func body(content: Content) -> some View {
        if on { content.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction) } else { content }
    }
}

/// A box in a sheet, as a grouped form's card.
struct GitBox<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quinary.opacity(0.7), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

/// A line that says how something stands, with what can be done about it at its right.
struct GitStateRow<Buttons: View>: View {
    enum Tone { case good, warning, plain, bad }
    var tone = Tone.plain
    let text: String
    @ViewBuilder var buttons: Buttons

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 16).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Spacer(minLength: 8)
            HStack(spacing: 8) { buttons }.controlSize(.small).fixedSize()
        }
        .font(.callout)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }
    private var symbol: String {
        switch tone {
        case .good: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .plain: "info.circle"
        case .bad: "xmark.octagon.fill"
        }
    }
    private var tint: AnyShapeStyle {
        switch tone {
        case .good: AnyShapeStyle(.green)
        case .warning: AnyShapeStyle(.orange)
        case .plain: AnyShapeStyle(.secondary)
        case .bad: AnyShapeStyle(.red)
        }
    }
}
extension GitStateRow where Buttons == EmptyView {
    init(tone: Tone = .plain, text: String) { self.init(tone: tone, text: text) { EmptyView() } }
}

/// What a hook said when it refused, with what to do about it.
struct GitProblemCard<Leading: View, Trailing: View>: View {
    let title: String
    let text: String
    var output: [String] = []
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 14)).foregroundStyle(.orange).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                    Text(text).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !output.isEmpty { words }
            HStack(spacing: 8) {
                leading
                Spacer(minLength: 8)
                trailing
            }
        }
        .font(.callout).padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous).strokeBorder(ChatColumn.line))
    }
    /// All of it scrolls in a small well, from its end, where the reason usually is.
    @ViewBuilder private var words: some View {
        let text = Text(output.joined(separator: "\n")).font(.system(.caption, design: .monospaced)).foregroundStyle(ChatInk.secondary)
            .textSelection(.enabled).padding(.horizontal, 9).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading)
        Group {
            if output.count > 8 { ScrollView { text }.frame(height: 130).defaultScrollAnchor(.bottom) } else { text.fixedSize(horizontal: false, vertical: true) }
        }
        .background(ChatColumn.well, in: RoundedRectangle(cornerRadius: ChatRadius.well, style: .continuous))
    }
}
