import SwiftUI

/// What a project's folder holds, as far as a new chat offers something to begin with. Read from the folder alone, and
/// nothing of it runs.
struct ChatProject: Equatable, Sendable {
    /// There is something in it to explain.
    var holds = false
    /// It has instructions for a harness: any one's, as most read more than their own.
    var instructed = false
    /// It has tests: a folder of them, or a `test` script in its package.json.
    var tested = false

    /// The harnesses' files that `InstructionFiles` does not count.
    static let others = ["QWEN.md", ".github/copilot-instructions.md"]
    static let tests = ["Tests", "tests", "test", "__tests__", "spec"]

    static func read(_ folder: String) -> ChatProject {
        let base = URL(fileURLWithPath: folder, isDirectory: true)
        func path(_ name: String) -> String { base.appendingPathComponent(name).path }
        func directory(_ name: String) -> Bool {
            var directory: ObjCBool = false
            return FileManager.default.fileExists(atPath: path(name), isDirectory: &directory) && directory.boolValue
        }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return ChatProject(holds: names.contains { !$0.hasPrefix(".") },
                           instructed: !InstructionFiles.scan(folder).empty || others.contains { ProjectInstructions.regular(path($0)) != nil },
                           tested: tests.contains(where: directory) || script(path("package.json")))
    }

    /// Whether a package.json has tests to run: not npm's own line for a project without any.
    private static func script(_ path: String) -> Bool {
        guard ProjectInstructions.regular(path) != nil,
              let package = try? JSONSerialization.jsonObject(with: Data(InstructionFiles.text(path).utf8)) as? [String: Any],
              let test = (package["scripts"] as? [String: Any])?["test"] as? String else { return false }
        return !test.allSatisfy(\.isWhitespace) && !test.contains("no test specified")
    }
}

/// A thing to begin with in a new chat: what its row says, and what choosing it writes in the composer.
struct ChatStarter: Equatable, Identifiable {
    let symbol: String
    let title: String
    /// What it is about, in this project: "3 changes on main".
    let detail: String
    let draft: String
    var id: String { title }

    /// Three at most, and only what the project has something for: its uncommitted changes, what is in it, and its
    /// instructions while it has none, else its tests. `file`: what the harness's /init writes them into, nil for a
    /// harness that has none.
    static func all(_ project: ChatProject, repository: Repository?, file: String?) -> [ChatStarter] {
        var starters: [ChatStarter] = []
        if let repository, let changes = repository.changes, changes > 0 {
            starters.append(ChatStarter(symbol: "plusminus", title: "Review my changes",
                                        detail: (changes == 1 ? "1 change" : "\(changes) changes") + " on " + repository.branch,
                                        draft: "Review my uncommitted changes. Look for bugs, and for anything left unfinished."))
        }
        guard project.holds else { return starters }
        starters.append(ChatStarter(symbol: "map", title: "Explain this project", detail: "what it does and where things are",
                                    draft: "Explain this project: what it does, how it is laid out, and where to start reading."))
        if let file, !project.instructed {
            starters.append(ChatStarter(symbol: "doc.badge.plus", title: "Write \(file)", detail: "so that every chat knows the project",
                                        draft: "/init "))
        } else if project.tested {
            starters.append(ChatStarter(symbol: "checkmark.circle", title: "Run the tests", detail: "and fix what fails",
                                        draft: "Run the tests, and fix what fails."))
        }
        return starters
    }

    /// The composer's text once `starter` is chosen over `draft`. Words of the person's own stay, before it or after a
    /// command; those of another starter give way to it.
    static func written(_ starter: ChatStarter, over draft: String, of starters: [ChatStarter]) -> String {
        let words = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if words.isEmpty || starters.contains(where: { $0.draft.trimmingCharacters(in: .whitespaces) == words }) { return starter.draft }
        return starter.draft.hasPrefix("/") ? starter.draft + words : words + "\n" + starter.draft
    }
}

/// A new chat before its first message: a few things to begin with, under the composer they write in, as on a project's
/// page. Choosing one sends nothing: the person reads it, changes it and sends it.
struct ChatOpening: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    /// Nil until the folder was read.
    @State private var project: ChatProject?

    /// Not while the turns of a conversation from before are read, nor while the folder waits for the person's trust:
    /// that is the one question then.
    static func shows(_ conversation: ChatSessionController) -> Bool { conversation.loaded && !conversation.rereads && conversation.folderTrust == nil }
    /// Things to begin with are for a new conversation whose program runs, or is on its way. In a folder that is not
    /// trusted nothing runs, also after Not Now, and a chat from before begins where it was.
    static func begins(_ conversation: ChatSessionController) -> Bool { shows(conversation) && conversation.active && !conversation.recorded }

    var body: some View {
        // One without a project is for anything: nothing in its folder is what it is about.
        let loose = LooseChats.is(chat.folder)
        let starters = Self.begins(conversation) && !loose ? project.map {
            ChatStarter.all($0, repository: state.path == chat.folder ? state.repository : nil,
                            file: conversation.commands.contains { $0.named("init") } ? ChatCommand.instructions[chat.tool] : nil)
        } ?? [] : []
        // The stack is there before the starters are: a task on a view that is empty never runs.
        VStack(alignment: .leading, spacing: 0) { ChatStarters(starters: starters, conversation: conversation) }
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: chat.folder) {
                let folder = chat.folder
                project = await Task.detached { ChatProject.read(folder) }.value
            }
    }

    /// What this is, over the field: "New chat in coffee-store".
    struct Title: View {
        let folder: String
        @Environment(\.chatType) private var type
        var body: some View {
            Text(ChatOpening.title(folder))
                .font(.system(size: type.words + 9, weight: .semibold))
                // Two lines at most: with no limit it wraps letter by letter at the least width, and the window takes
                // that for its least height.
                .lineLimit(2).truncationMode(.middle).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, ProjectPage.inset)
                .accessibilityAddTraits(.isHeader)
        }
    }
    /// A worktree is named after its project, as over its chats: which one it is the line under the field says.
    @MainActor static func title(_ folder: String) -> String {
        LooseChats.is(folder) ? "New chat" : "New chat in \(Project(path: SidebarWorktree.of(folder)?.origin ?? folder).name)"
    }
}

/// Things to begin with, a row each. Choosing one writes it in the composer and sends nothing.
struct ChatStarters: View {
    let starters: [ChatStarter]
    let conversation: ChatSessionController

    var body: some View {
        if !starters.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(starters) { starter in
                    ChatStarterRow(starter: starter) {
                        conversation.draft = ChatStarter.written(starter, over: conversation.draft, of: starters)
                        ChatAttachments.focus(conversation)
                    }
                }
            }
        }
    }
}

private struct ChatStarterRow: View {
    let starter: ChatStarter
    let choose: () -> Void
    @State private var over = false
    @Environment(\.chatType) private var type

    var body: some View {
        Button(action: choose) {
            // In a narrow column the title alone says it.
            ViewThatFits(in: .horizontal) {
                line(detail: true)
                line(detail: false)
            }
            .font(.system(size: type.words - 1))
            .padding(.horizontal, 12).frame(minHeight: 32)
            .background(over ? ChatColumn.well : .clear, in: RoundedRectangle(cornerRadius: ChatRadius.well, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .help("Writes it in the field, to change or send")
        .accessibilityLabel(starter.title + ", " + starter.detail)
        .accessibilityHint("Writes it in the field")
    }

    private func line(detail: Bool) -> some View {
        HStack(spacing: 9) {
            Image(systemName: starter.symbol).foregroundStyle(ChatInk.secondary).frame(width: 18)
            Text(starter.title).foregroundStyle(.primary).lineLimit(1).frame(minWidth: 124, alignment: .leading)
            if detail { Text(starter.detail).foregroundStyle(ChatInk.secondary).lineLimit(1) }
            Spacer(minLength: 8)
        }
    }
}
