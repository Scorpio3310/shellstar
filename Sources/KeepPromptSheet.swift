import AppKit
import SwiftUI

// The sheet that keeps a message as a prompt, and the same one to change a prompt that is kept (KeptPrompts.swift).

/// What the sheet is about to keep or to change.
@MainActor @Observable final class KeepPromptEditor: Identifiable {
    /// The one grey line under the name: the first of these that is true.
    enum Word: Equatable {
        case unnamed
        /// The harness that has a command of this name.
        case harness(String, String)
        /// A file of that name which is no prompt that can be read: it is nobody's to replace unseen.
        case there(String)
        /// The prompt of that name in the same place, which goes to the Trash.
        case replaces(String)
        /// Beside one of the name in the other place. The project's comes first.
        case before(String, project: String), after(String, project: String)
        case plain(String)

        var text: String {
            switch self {
            case .unnamed: "Give it a name, such as check-diff."
            case .harness(let harness, let name): "\(harness) has its own /\(name). Choose another name."
            case .there(let file): KeptFault.there(file).localizedDescription
            case .replaces(let name): "Replaces the /\(name) you have. The old one goes to the Trash."
            case .before(let name, let project): "In \(project) this one comes before the /\(name) for every project."
            case .after(let name, let project): "In \(project) its own /\(name) comes first."
            case .plain(let name): "/\(name) writes it into the field of any chat."
            }
        }
        var refuses: Bool {
            switch self {
            case .harness, .there: true
            default: false
            }
        }
    }

    /// The prompt that is changed, and its file as it was read. Nil while a message is kept.
    private(set) var prompt: KeptPrompt?
    private(set) var was: (text: String, data: Data, bare: Bool)?
    /// The project whose chats alone could have it. Nil in a chat without one: then it is for every project.
    let project: String?
    /// How many files the message had, which are not kept.
    let files: Int
    /// As it is written, not as it will be: `Word` says that.
    var name: String
    var text: String
    /// Only for the project.
    var here: Bool

    private(set) var looksLikeKey = false
    /// What looks like a key can be taken out.
    private(set) var takesOut = false
    /// Why it was not kept.
    private(set) var fault: String?
    /// The file has changed since the sheet was opened.
    private(set) var changed = false
    private(set) var busy = false
    /// What there is for every project, and for this one.
    private var everywhere: [KeptPrompt]
    private var own: [KeptPrompt]
    /// The names the harnesses have, with whose they are (`ChatCommand.owners`).
    @ObservationIgnored private let owners: [String: String]
    @ObservationIgnored private let shelf: KeptShelf
    /// The sheet closes: something was kept, changed or thrown away, or nothing.
    @ObservationIgnored var close: @MainActor () -> Void = {}
    /// The text as the sheet opened.
    private var first: String
    /// How it is left without its text, which is asked about where that was changed.
    enum Leaving { case close, trash }
    var leaving: Leaving?

    init(text: String, files: Int, project: String?, everywhere: [KeptPrompt], own: [KeptPrompt], owners: [String: String], shelf: KeptShelf) {
        self.text = text
        first = text
        self.files = files
        self.project = project
        self.everywhere = everywhere
        self.own = own
        self.owners = owners
        self.shelf = shelf
        here = false
        name = KeptPrompt.suggested(for: text) { name in owners[name] != nil || everywhere.contains { $0.name == name } }
    }
    init(_ prompt: KeptPrompt, read: (text: String, data: Data, bare: Bool), project: String?, everywhere: [KeptPrompt], own: [KeptPrompt], owners: [String: String], shelf: KeptShelf) {
        self.prompt = prompt
        was = read
        self.project = project
        self.everywhere = everywhere
        self.own = own
        self.owners = owners
        self.shelf = shelf
        name = prompt.name
        text = read.text
        first = read.text
        here = prompt.project != nil
        files = 0
    }

    static func called(_ project: String) -> String { (project as NSString).lastPathComponent }

    // MARK: What it says

    var kept: String { KeptPrompt.name(name) }
    private var place: String? { here ? project : nil }
    /// The prompt it would take the place of.
    private var over: KeptPrompt? { (here ? own : everywhere).first { $0.name == kept && $0.file != prompt?.file } }
    /// A name it has already is its own, also where a harness got one like it since.
    private var renamed: Bool { prompt.map { $0.name != kept } ?? true }
    var word: Word {
        let name = kept
        guard !name.isEmpty else { return .unnamed }
        if renamed, let harness = owners[name] { return .harness(harness, name) }
        if let over { return over.flaw == nil ? .replaces(name) : .there(over.file.lastPathComponent) }
        if let project {
            if here, everywhere.contains(where: { $0.name == name && $0.file != prompt?.file }) { return .before(name, project: Self.called(project)) }
            if !here, own.contains(where: { $0.name == name && $0.file != prompt?.file }) { return .after(name, project: Self.called(project)) }
        }
        return .plain(name)
    }
    var tooLong: Bool { text.utf8.count > KeptPrompt.longest && text.count > KeptPrompt.longest }
    /// A prompt that is a link is only shown: what it leads to is not the app's to write.
    var shut: Bool { prompt?.link == true }
    /// Where the link leads, as the sheet says it.
    var leads: String { prompt.map { shortened(Fence.real($0.file.path)) } ?? "" }
    /// Whether the button can be pressed: there is a name nobody else has, there are words, and in a prompt that is there something
    /// is another than it was.
    var ready: Bool {
        guard !busy, !shut, !kept.isEmpty, !word.refuses, !tooLong else { return false }
        let words = KeptPrompt.clean(text)
        return !words.isEmpty && (prompt == nil || changed || renamed || prompt?.project != place || was?.text != words)
    }
    var button: String { changed || over.map { $0.flaw == nil } == true ? "Replace" : prompt == nil ? "Keep" : "Save" }
    var filesLine: String? { files == 0 ? nil : files == 1 ? "Only the words are kept, not the file." : "Only the words are kept, not the \(files) files." }

    /// Looks through the text for a key, away from the main thread: it may be long.
    func look() async {
        let text = text
        let found = await Task.detached { () -> (holds: Bool, out: Bool) in
            let holds = KeptPrompt.holdsKey(text)
            return (holds, holds && KeptPrompt.withoutKey(text) != nil)
        }.value
        guard text == self.text else { return }
        looksLikeKey = found.holds
        takesOut = found.out
    }
    /// Out of the text as it is now, which may be a key's stroke further.
    func takeKeyOut() {
        guard let out = KeptPrompt.withoutKey(text) else { return }
        text = out
        looksLikeKey = false
        takesOut = false
    }

    // MARK: What it does

    /// What was written in the text would go with the sheet.
    var unsaved: Bool { KeptRule.asks.holds && !shut && KeptPrompt.clean(text) != KeptPrompt.clean(first) }
    /// Cancel, Escape and Move to Trash.
    func leave(_ how: Leaving = .close) { if unsaved { leaving = how } else { go(how) } }
    func go(_ how: Leaving) {
        leaving = nil
        switch how {
        case .close: close()
        case .trash: moveToTrash()
        }
    }
    static let question = "Discard what you changed?", discards = "The text you wrote here isn’t saved."

    /// Writes it. The sheet stays when it can't, and says why.
    @discardableResult func keep() -> Task<Void, Never>? {
        guard ready else { return nil }
        let shelf = shelf, prompt = prompt, was = was, words = KeptPrompt.clean(text), name = kept, place = place, over = over, anyway = changed
        return act(prompt == nil ? "Not kept: " : "Not saved: ") {
            if let prompt, let was { try shelf.change(prompt, was: was.data, text: words == was.text ? nil : words, name: name, project: place, over: over, anyway: anyway) } else {
                try shelf.keep(words, as: name, for: place, over: over)
            }
        }
    }
    @discardableResult func moveToTrash() -> Task<Void, Never>? {
        guard let prompt, !busy else { return nil }
        let shelf = shelf
        return act("Not moved: ") { try shelf.remove(prompt) }
    }
    private func act(_ failed: String, _ work: @escaping @Sendable () throws -> Void) -> Task<Void, Never> {
        busy = true
        fault = nil
        return Task {
            let result = await Task.detached { Result { try work() } }.value
            busy = false
            switch result {
            case .success: return close()
            // The line under the name says it, from what is there now.
            case .failure(KeptFault.taken): await readAgain()
            case .failure(KeptFault.changed): changed = true
            case .failure(let error): fault = failed + error.localizedDescription
            }
            if changed || fault != nil { AccessibilityNotification.Announcement(fault ?? KeptFault.changed.localizedDescription).post() }
        }
    }
    private func readAgain() async {
        let shelf = shelf, project = project
        let found = await Task.detached { (everywhere: shelf.list(nil), own: project.map { shelf.list($0) } ?? []) }.value
        everywhere = found.everywhere
        own = found.own
    }
    /// The file's text as it is now, in place of what is in the sheet.
    @discardableResult func useTheirs() -> Task<Void, Never>? {
        guard let prompt, !busy else { return nil }
        return Task {
            guard let read = await Task.detached(operation: { KeptShelf.read(prompt.file) }).value else { return fault = "The file can’t be read any more." }
            was = read
            text = read.text
            first = read.text
            changed = false
            fault = nil
        }
    }
    #if TESTING
    func show(fault: String? = nil, changed: Bool = false) {
        self.fault = fault
        self.changed = changed
    }
    #endif
}

/// Name, text and for whom. One line under the name says what will be; anything else is said only while it is true.
struct KeepPromptSheet: View {
    @Bindable var editor: KeepPromptEditor
    /// How tall it may be: as the window it hangs in.
    var room = CGFloat.infinity
    var show: @MainActor (KeptPrompt) -> Void = { _ in }
    @FocusState private var naming: Bool
    /// The line under the name as it was read out last.
    @State private var heard: KeepPromptEditor.Word?

    static let width: CGFloat = 480
    private static let labels: CGFloat = 52
    /// A line of the text's, and how many of them stand in the box.
    static let line: CGFloat = NSLayoutManager().defaultLineHeight(for: .preferredFont(forTextStyle: .body))
    static let lines = 4 ... 8

    var body: some View {
        SheetRoom(height: room) { content }
            .frame(width: Self.width)
            .task(id: editor.text) {
                // Not with every key: a text can be long.
                if editor.looksLikeKey || editor.text.utf8.count > 4_000 { try? await Task.sleep(for: .milliseconds(200)) }
                if !Task.isCancelled { await editor.look() }
            }
            .task(id: editor.word) {
                // Read out when it has changed, once the person has stopped typing.
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, heard != editor.word else { return }
                if heard != nil { AccessibilityNotification.Announcement(editor.word.text).post() }
                heard = editor.word
            }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(editor.prompt == nil ? "Keep as a Prompt" : "Edit Prompt").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                .padding([.top, .horizontal], 18)
            VStack(alignment: .leading, spacing: 14) {
                row("Name") {
                    TextField("Name", text: $editor.name).labelsHidden().textFieldStyle(.roundedBorder).autocorrectionDisabled().focused($naming).disabled(editor.shut)
                    Text(verbatim: editor.word.text).foregroundStyle(editor.word.refuses ? ChatInk.warning : ChatInk.secondary)
                        .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
                row("Text", top: 5) {
                    PlainTextEditor(text: $editor.text, label: "Text", font: .preferredFont(forTextStyle: .body), editable: !editor.shut)
                        .padding(.horizontal, 2).padding(.vertical, 4)
                        .frame(minHeight: Self.line * 2 + 12, idealHeight: height, maxHeight: height)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.separator))
                    if !editor.shut { quiet("Write ___ where something is to be filled in.") }
                }
                if let project = editor.project {
                    row("For") {
                        Picker("For", selection: $editor.here) {
                            Text("Every Project").tag(false)
                            Text(verbatim: "Only " + KeepPromptEditor.called(project)).tag(true)
                        }
                        .labelsHidden().fixedSize().frame(maxWidth: 360, alignment: .leading).disabled(editor.shut)
                    }
                }
                notes
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 16)
            Divider()
            HStack(spacing: 8) { buttons }.padding(16)
        }
        .onAppear { naming = !editor.shut }
        .alert(KeepPromptEditor.question, isPresented: Binding(get: { editor.leaving != nil }, set: { if !$0 { editor.leaving = nil } }), presenting: editor.leaving) { how in
            Button("Discard", role: .destructive) { editor.go(how) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text(KeepPromptEditor.discards) }
    }

    private func row(_ title: String, top: CGFloat = 0, @ViewBuilder _ value: () -> some View) -> some View {
        HStack(alignment: top == 0 ? .firstTextBaseline : .top, spacing: 0) {
            Text(title).fontWeight(.semibold).frame(width: Self.labels, alignment: .leading).padding(.top, top).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) { value() }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private func quiet(_ words: String) -> some View {
        Text(verbatim: words).font(.subheadline).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
    }
    /// As high as the text is, four to eight lines, then it scrolls.
    private var height: CGFloat {
        let start = String(editor.text.prefix(2_000)) as NSString
        let tall = start.boundingRect(with: NSSize(width: Self.width - 36 - Self.labels - 18, height: .infinity), options: .usesLineFragmentOrigin,
                                      attributes: [.font: NSFont.preferredFont(forTextStyle: .body)]).height
        return (min(max(tall, Self.line * CGFloat(Self.lines.lowerBound)), Self.line * CGFloat(Self.lines.upperBound)) + 14).rounded(.up)
    }

    /// Only what is true just now, a line each.
    @ViewBuilder private var notes: some View {
        if editor.shut { quiet("This is a link to \(editor.leads). Change it there.") }
        if editor.was?.bare == true { quiet("Characters in the file that don’t show were left out.") }
        if let files = editor.filesLine { quiet(files) }
        if editor.looksLikeKey {
            note {
                Text("This looks like it holds a key or a password.").fontWeight(.semibold).foregroundStyle(ChatInk.warning)
                    + Text(" The prompt is a plain file on this Mac, and its words go to the model each time you send it.")
            } button: {
                if editor.takesOut, !editor.shut { Button("Take It Out") { editor.takeKeyOut() }.help("Puts ___ in its place") }
            }
        }
        if editor.tooLong { note { Text(verbatim: "Too long to keep: \(KeptPrompt.longest.formatted(.number.locale(Locale(identifier: "en_US")))) characters at most.") } button: { EmptyView() } }
        if editor.changed {
            note { Text("The file has changed meanwhile.") } button: {
                Button("Use Theirs") { editor.useTheirs() }.help("Puts the file’s text in place of what is written here")
            }
        }
        if let fault = editor.fault { note { Text(verbatim: fault) } button: { EmptyView() } }
    }
    private func note(_ words: () -> Text, @ViewBuilder button: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(ChatInk.warning).accessibilityHidden(true)
            words().foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            button().controlSize(.small).fixedSize()
        }
        .font(.subheadline)
    }

    @ViewBuilder private var buttons: some View {
        if let prompt = editor.prompt {
            Button("Move to Trash") { editor.leave(.trash) }.disabled(editor.busy)
            Button("Show in Finder") { show(prompt) }
        }
        Spacer()
        Button(editor.shut ? "Close" : "Cancel") { editor.leave() }.keyboardShortcut(.cancelAction)
        if !editor.shut {
            Button(editor.button) { editor.keep() }.keyboardShortcut(.defaultAction).disabled(!editor.ready)
                // In the text Return is a new line.
                .background { Button("") { editor.keep() }.keyboardShortcut(.return, modifiers: .command).disabled(!editor.ready).opacity(0).allowsHitTesting(false).accessibilityHidden(true) }
        }
    }
}

// MARK: Where it is asked for

/// What a message of the person's is kept as, where it can be.
struct KeepablePrompt: Equatable {
    var words: String
    var files = 0
    /// It is in the field, not sent yet.
    var unsent = false
    var title: String { unsent ? "Keep Unsent Message as a Prompt…" : "Keep Last Message as a Prompt…" }

    static let title = "Keep as a Prompt…"
    init?(_ message: ChatUserMessage) {
        guard let words = KeptPrompt.words(of: message.text) else { return nil }
        (self.words, files) = (words, message.attachments.count)
    }
    /// For the Chat menu: what is in the field, more than a name behind a slash, else the last message that has words.
    @MainActor init?(_ conversation: ChatSessionController) {
        if ChatSlashMenu.query(conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines)) == nil, let words = KeptPrompt.words(of: conversation.draft) {
            (self.words, files, unsent) = (words, conversation.attachments.count { $0.kind != .note }, true)
            return
        }
        for message in conversation.messages.reversed() {
            if case .user(let said) = message.item.content, let own = KeepablePrompt(said) { self = own; return }
        }
        return nil
    }
}

extension PickerState {
    /// The chat whose message Chat › Keep … as a Prompt takes: the one shown, or what is written on the project's page.
    var promptToKeep: (prompt: KeepablePrompt, conversation: ChatSessionController)? {
        guard let conversation = laterChat?.conversation, let prompt = KeepablePrompt(conversation) else { return nil }
        return (prompt, conversation)
    }
    /// The sheet for a message, once it is known which names are taken.
    @discardableResult func keep(_ message: KeepablePrompt, of conversation: ChatSessionController) -> Task<Void, Never> {
        prompt(conversation) { project, everywhere, own, owners, shelf in
            KeepPromptEditor(text: message.words, files: message.files, project: project, everywhere: everywhere, own: own, owners: owners, shelf: shelf)
        }
    }
    /// The sheet for a prompt in the list.
    @discardableResult func change(_ command: ChatCommand, of conversation: ChatSessionController) -> Task<Void, Never>? {
        guard let prompt = keptPrompt(command, in: conversation) else { return nil }
        return self.prompt(conversation) { [weak self] project, everywhere, own, owners, shelf in
            guard let read = KeptShelf.read(prompt.file) else {
                self?.insert(prompt, into: conversation)
                return nil
            }
            return KeepPromptEditor(prompt, read: read, project: project, everywhere: everywhere, own: own, owners: owners, shelf: shelf)
        }
    }
    private func keptPrompt(_ command: ChatCommand, in conversation: ChatSessionController) -> KeptPrompt? { kept.list(conversation.folder).first { $0.file.path == command.path } }
    private func prompt(_ conversation: ChatSessionController,
                        _ make: @escaping @MainActor (String?, [KeptPrompt], [KeptPrompt], [String: String], KeptShelf) -> KeepPromptEditor?) -> Task<Void, Never> {
        let shelf = kept.shelf, folder = conversation.folder, owners = ChatCommand.owners(first: conversation.harness)
        return Task {
            let (project, everywhere, own) = await Task.detached(priority: .userInitiated) { () -> (String?, [KeptPrompt], [KeptPrompt]) in
                let project = KeptShelf.project(folder)
                return (project, shelf.list(nil), project.map { shelf.list($0) } ?? [])
            }.value
            guard prompting == nil, let editor = make(project, everywhere, own, owners, shelf) else { return }
            editor.close = { [weak self] in
                self?.prompting = nil
                self?.kept.read(folder)
            }
            prompting = editor
        }
    }
    func show(kept command: ChatCommand) {
        if let path = command.path { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
    }
    @discardableResult func trash(kept command: ChatCommand, of conversation: ChatSessionController) -> Task<Void, Never>? {
        guard let prompt = keptPrompt(command, in: conversation) else { return nil }
        let shelf = kept.shelf
        return Task {
            let result = await Task.detached { Result { try shelf.remove(prompt) } }.value
            if case .failure(let error) = result { say("Not moved: " + error.localizedDescription, in: conversation) }
            await kept.read(conversation.folder).value
        }
    }
}

extension ChatCommand {
    /// The names of commands that the app knows a harness to have, with the harness's name: what the app has of each itself, and
    /// what each has said since the start, by names and aliases. A name that more than one has is the chat's own harness's first.
    @MainActor static func owners(first: String) -> [String: String] {
        var owners: [String: String] = [:]
        for harness in [first] + ProjectInstructions.harnesses.filter({ $0 != first }) {
            var list = app(harness, skills: true) + terminal(harness)
            if harness == "codex" { list += codex }
            if harness == "pi" { list += PiRpc.builtIns }
            for (key, heard) in ChatSessionController.remembered where key.hasPrefix(harness + "\u{0}") { list += heard }
            var names = list.flatMap { [$0.name] + $0.aliases } + ["usage", "cost"]
            if harness == "claude" { names += claudeLocal.sorted() + descriptions.keys.sorted() + hidden.sorted() }
            if instructions[harness] != nil { names.append("init") }
            for name in names where owners[name.lowercased()] == nil { owners[name.lowercased()] = Harness.named(harness).name }
        }
        return owners
    }
}
