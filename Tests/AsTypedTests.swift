import AppKit
import SwiftUI

// Commands and code stay as they are typed (AsTyped.swift), in the app's real fields, with macOS set to change all it can.
// The windows are never on a screen. Part of SHELLSTAR_TEST_ONLY=composer.

extension Tests {
    /// Sets macOS, for this process alone, to change what is typed wherever it can, or nowhere.
    static func typedSwitches(_ on: Bool) {
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let words = defaults.volatileDomain(forName: domain).merging(AsTyped.switches.map { ($0, on) }) { $1 }
        defaults.removeVolatileDomain(forName: domain)
        defaults.setVolatileDomain(words, forName: domain)
    }
    /// What AppKit would change in the fields of this process.
    static var typedChanges: [String] {
        [("full stop for two spaces", NSSpellChecker.isAutomaticPeriodSubstitutionEnabled), ("quotes", NSSpellChecker.isAutomaticQuoteSubstitutionEnabled),
         ("dashes", NSSpellChecker.isAutomaticDashSubstitutionEnabled), ("capitals", NSSpellChecker.isAutomaticCapitalizationEnabled),
         ("corrections", NSSpellChecker.isAutomaticSpellingCorrectionEnabled), ("predictions", NSSpellChecker.isAutomaticInlinePredictionEnabled)].filter(\.1).map(\.0)
    }

    static func typedStays(_ temp: URL) async throws {
        typedSwitches(true)
        check(typedChanges.count == AsTyped.switches.count, "macOS can be set to change what is typed: \(typedChanges)")
        AsTyped.begin()
        check(typedChanges.isEmpty, "The app turns all of it off for its own fields: \(typedChanges)")

        let folder = temp.appendingPathComponent("typed").path
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let engine = FakeEngine(kind: .omlx, answer: { _ in Catalog(state: .timeout) })
        let state = PickerState(store: Store(temp.appendingPathComponent("typed-state")), handoff: { _ in }, chats: { _ in [] },
                                fetch: { _, _ in Catalog(state: .timeout) }, services: inert, engines: { _, _ in engine })
        state.projects = [Project(path: folder, time: 1_700_000_000)]
        state.path = folder
        func talk() -> (OpenChat, ChatSessionController) {
            let chat = OpenChat.still(folder: folder, model: "m", tool: "claude", mode: .new, phase: .running, title: "New chat", engine: state.engine)
            state.terminals.add(chat)
            let conversation = ChatSessionController(harness: "claude", folder: folder, model: "m") { _ in FakeChatEngine() }
            chat.enterChat(conversation, resting: false)
            conversation.load(nil)
            return (chat, conversation)
        }
        let (chat, conversation) = talk(), (draft, page) = talk()
        defer { for one in [chat, draft] { state.terminals.close(one) } }
        try await typedIn("A chat's composer", ChatDock(state: state, chat: chat, conversation: conversation, opens: false)) { conversation.draft }
        try await typedIn("The project's page", ChatComposer(state: state, chat: draft, conversation: page, page: ProjectField(choosing: .constant(false), begin: {}), high: true)) { page.draft }
        let quick = QuickChat(state: state)
        try await typedIn("The small window", QuickChatView(chat: quick)) { quick.composer.draft }

        let task = LaterTask(folder: folder, message: "", harness: "claude", model: "m", engine: "omlx", engineName: "oMLX", added: Date())
        let later = RunLater(LaterList(tasks: [task]), port: RunLater.Port(
            facts: { _ in LaterFacts() }, ground: { _ throws(LaterFault) in throw .fence }, open: { _, _, _ throws(LaterFault) in throw .fence }, changed: { _ in nil },
            answers: { _ in false }, mac: { _ in LaterMac() }, awake: { _ in }, save: { _ in }, tell: { _, _ in }))
        try await typedIn("A task of Run Later", LaterTaskCard(later: later, id: task.id))
        let checking = CheckEditor(path: folder, saved: nil, port: .init(trusted: { false }, fence: { .unproved("") }, runner: CheckRunner(environment: [:])))
        try await typedIn("The check's command", CheckSheet(editor: checking, project: "shop")) { checking.command }
        let sheet = TypedWords()
        try await typedIn("The instructions", PlainTextEditor(text: sheet.binding, label: "Instructions")) { sheet.text }
        let commit = CommitModel(GitChat(folder: folder), work: GitWork(tool: "/usr/bin/false", shell: ChatShell(path: "/bin/sh", flags: []), environment: [:]))
        try await typedIn("The commit's message", CommitMessageField(model: commit)) { commit.message }
        try await typedIn("Add Site…", AddSite(add: { _, _ in }))
    }

    /// Types into the first field of a view as a person does, key by key, and reads it back, there and where the app has it.
    private static func typedIn(_ name: String, _ view: some View, held: () -> String? = { nil }) async throws {
        let words = "\"a\"  --b 'c'... omw teh  i. x"
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        window.contentView = NSHostingView(rootView: view.frame(width: 600))
        func rest(_ time: Int) async { try? await Task.sleep(for: .milliseconds(time)) }
        func parts(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(parts) }
        func field() -> NSTextView? { (window.firstResponder as? NSTextView).flatMap { $0.isEditable ? $0 : nil } }
        await rest(200)
        window.contentView?.layoutSubtreeIfNeeded()
        if field() == nil {
            for part in parts(window.contentView!).dropFirst() where part.acceptsFirstResponder && window.makeFirstResponder(part) && field() != nil { break }
        }
        await rest(50)
        guard let editor = field() else { return check(false, "\(name) has a field: \(String(describing: window.firstResponder))") }
        var changing: Set<String> = []
        for letter in words {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                         characters: String(letter), charactersIgnoringModifiers: String(letter), isARepeat: false, keyCode: letter == " " ? 49 : 0)!
            // The application hands a key to the app's monitors, and on to the key window. There is none here, so this one gets it.
            NSApp.sendEvent(event)
            if editor.isAutomaticSpellingCorrectionEnabled { changing.insert("corrections") }
            if editor.isAutomaticTextReplacementEnabled { changing.insert("replacements") }
            if editor.isAutomaticQuoteSubstitutionEnabled { changing.insert("quotes") }
            if editor.isAutomaticDashSubstitutionEnabled { changing.insert("dashes") }
            window.sendEvent(event)
            await rest(15)
        }
        await rest(250)
        check(editor.string == words && held() ?? words == words && changing.isEmpty,
              "\(name) keeps what is typed as it is typed: \(editor.string)\(held().map { $0 == editor.string ? "" : ", held: " + $0 } ?? "")\(changing.isEmpty ? "" : ", on: \(changing.sorted())")")
    }
}

@MainActor private final class TypedWords {
    var text = ""
    var binding: Binding<String> { Binding { self.text } set: { self.text = $0 } }
}
