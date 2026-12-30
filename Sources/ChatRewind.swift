import SwiftUI
import AppKit

// Edit and resend: the person's earlier message goes back into the composer, and sending it takes the conversation
// back to before it, as Claude Code's Esc Esc and Codex's backtrack do in their terminals. Claude Code forgets the
// message and what came after (`rewind_conversation`), and can put the project's files back as they were before it
// (`rewind_files`, from its file checkpoints); Codex forgets the turns (`thread/revert`) and leaves the files.

extension ChatRewinding {
    /// What a harness's engine can take back, before one has run in the chat.
    static func standard(_ harness: String) -> ChatRewinding {
        switch harness {
        case "claude": [.conversation, .files]
        case "codex": [.conversation, .turns]
        default: []
        }
    }
}

extension EnvironmentValues {
    /// The person's message being written again, by its id: the column marks it.
    @Entry var chatEditing: String? = nil
}

/// An earlier message of the person's, written again in the composer. Sending it goes back to before it: the harness
/// forgets it and what came after, and the new words go in its place.
struct ChatEdit: Equatable, Sendable {
    /// The message, by its item's id, and which of the person's messages it is, the first being 0: a Codex chat that
    /// starts again says its turns anew, under other ids.
    var message: String
    var ordinal: Int
    /// What it said.
    var text: String
    /// How many of the person's messages go, itself among them, and how many turns.
    var messages: Int
    var turns: Int
    /// What putting the files back would do, once the harness has said. Nil while it is asked, or for a harness that
    /// cannot put them back.
    var preview: ChatRewindPreview?
    /// The person chose to put the files back as well.
    var files = false
    /// What the composer held before, which comes back with Cancel, and once the message was sent.
    var held = ""
    var heldFiles: [ChatAttachment] = []

    /// Whether the files can be put back and anything would change.
    var restores: Bool { preview.map { $0.possible && !$0.files.isEmpty } ?? false }

    /// "Sending replaces this message and the 2 after it, with their replies." and the like.
    var consequence: String {
        let later = messages - 1
        return later == 0 ? "Sending replaces this message and its reply."
            : "Sending replaces this message and the \(later) after it, with their replies."
    }
}

extension ChatSessionController {
    /// The person's messages in order, each with the turn it is in.
    var messages: [(item: ChatItem, turn: String)] {
        turns.flatMap { turn in
            turn.items.compactMap { item in
                // Words that answered a question are no message to the harness.
                guard item.parent == nil, case .user(let message) = item.content, !message.answer else { return nil }
                return (item, turn.id)
            }
        }
    }

    /// No turn runs and nothing is on its way: the conversation can go back.
    var still: Bool { transcript.openTurn == nil && queued.isEmpty && phase != .starting && !onItsWay }

    /// Whether the person's message `id` can be written again: the harness can go back (`ChatCapabilities.rewind`), and
    /// no turn runs. A harness that goes back by turns takes only a message that begins its turn, not one sent into a
    /// turn that ran.
    func editable(_ id: String) -> Bool {
        guard capabilities.rewind, still, let found = messages.first(where: { $0.item.id == id }) else { return false }
        guard rewinding.contains(.turns) else { return true }
        let turn = turns.first { $0.id == found.turn }
        let first = turn?.items.first { item in
            guard item.parent == nil, case .user = item.content else { return false }
            return true
        }
        return first?.id == id
    }

    /// Puts the person's message `id` back in the composer, to be sent in its place (see `submit`). What the composer
    /// held is kept for Cancel. A harness that can put the files back is asked what that would do, and starts for it
    /// when it does not run.
    func edit(_ id: String) {
        let all = messages
        guard editable(id), let ordinal = all.firstIndex(where: { $0.item.id == id }),
              case .user(let message) = all[ordinal].item.content else { return }
        let turnIDs = turns.map(\.id)
        let first = turnIDs.firstIndex(of: all[ordinal].turn) ?? turnIDs.count
        var edit = ChatEdit(message: id, ordinal: ordinal, text: message.text, messages: all.count - ordinal,
                            turns: turnIDs.count - first)
        if let open = editing {
            edit.held = open.held
            edit.heldFiles = open.heldFiles
        } else {
            edit.held = draft
            edit.heldFiles = attachments
        }
        editing = edit
        // The note of files taken back went with the message once; what it said is the harness's now.
        let parted = ChatUndo.parted(message.text)
        draft = parted.text
        attachments = parted.onLines.map { ChatAttachment($0) } + message.attachments
        guard rewinding.contains(.files) else { return }
        Task { [weak self] in
            guard let self, let engine = try? await self.ready(), self.editing?.message == id,
                  let target = self.target(of: edit) else { return }
            let preview = (try? await engine.rewindPreview(before: target.item.id)) ?? ChatRewindPreview()
            guard self.editing?.message == id else { return }
            self.editing?.preview = preview
        }
    }

    /// Leaves the message as it was, and gives the composer back what it held.
    func cancelEdit() {
        guard let edit = editing else { return }
        editing = nil
        draft = edit.held
        attachments = edit.heldFiles
    }

    /// The message an edit is of, as the conversation has it now: by its id, or by its place among the person's
    /// messages once a Codex chat has said its turns anew.
    func target(of edit: ChatEdit) -> (item: ChatItem, turn: String)? {
        let all = messages
        if let found = all.first(where: { $0.item.id == edit.message }) { return found }
        guard edit.ordinal < all.count, case .user(let message) = all[edit.ordinal].item.content, message.text == edit.text else { return nil }
        return all[edit.ordinal]
    }

    /// Goes back to before the message being edited: the harness forgets it and what came after, and the files too
    /// where the person chose so; then the chat does. The harness starts first when it does not run.
    func rewind(_ edit: ChatEdit) async throws {
        let engine = try await ready()
        guard still else { throw ChatEngineError.refused("Wait for the turn to end, then send the message again.") }
        guard let target = target(of: edit) else {
            throw ChatEngineError.refused("The message is no longer in the conversation.")
        }
        try await engine.rewind(before: target.item.id, turn: target.turn, files: edit.files && rewinding.contains(.files))
        forget(from: target.item.id)
        guard editing?.message == edit.message else { return }
        editing = nil
        // What the composer held before comes back, as Cancel gives it back, before what is written there since.
        draft = [edit.held, draft].filter { !$0.isEmpty }.joined(separator: "\n\n")
        attachments = edit.heldFiles + attachments.filter { file in !edit.heldFiles.contains { $0.id == file.id } }
    }

    /// Notes when an item and a turn came, and how long a finished turn took (see `seen`, `took`).
    func stamp(_ event: ChatEvent) {
        let now = Date()
        if let open = transcript.openTurn, seen[open.id] == nil { seen[open.id] = now }
        switch event {
        case .user(let id, _), .text(let id, _), .textDelta(let id, _):
            if seen[id] == nil { seen[id] = now }
        case .turnEnded:
            if let last = transcript.turns.last, let began = seen[last.id], took[last.id] == nil { took[last.id] = now.timeIntervalSince(began) }
        default:
            break
        }
    }
}

/// Over the composer while the person writes an earlier message again: what sending it takes back, the choice to put
/// the files back too where the harness can, and Cancel.
struct ChatEditBanner: View {
    let chat: OpenChat
    @Bindable var conversation: ChatSessionController
    let edit: ChatEdit

    var body: some View {
        ChatBanner(symbol: "pencil.line", title: "Editing an earlier message", text: edit.consequence, tone: .asking) {
            Button("Cancel") { conversation.cancelEdit() }
                .keyboardShortcut(.cancelAction)
                .help("Keep the conversation as it is")
        } detail: {
            files
        }
    }

    /// "Also undo file changes (1 file, +3 −1)", the counts in their colours; a count of none left out, as ChatCounts does.
    static func undo(files: Int, added: Int, removed: Int) -> AttributedString {
        func run(_ text: String, _ color: Color? = nil) -> AttributedString {
            var run = AttributedString(text)
            if let color { run.swiftUI.foregroundColor = color }
            return run
        }
        var line = run("Also undo file changes ") + run("(" + (files == 1 ? "1 file" : "\(files) files") + ", ", ChatInk.secondary)
        if added > 0 || removed == 0 { line += run("+\(added)", ChatColumn.added) }
        if added > 0, removed > 0 { line += run(" ") }
        if removed > 0 { line += run("−\(removed)", ChatColumn.removed) }
        return line + run(")", ChatInk.secondary)
    }

    @ViewBuilder private var files: some View {
        if !conversation.rewinding.contains(.files) {
            Text("\(chat.harness.name) leaves the project’s files as they are.").font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
        } else if let preview = edit.preview {
            if edit.restores {
                Toggle(isOn: Binding(get: { conversation.editing?.files ?? false }, set: { conversation.editing?.files = $0 })) {
                    Text(ChatEditBanner.undo(files: preview.files.count, added: preview.added, removed: preview.removed))
                        .font(.system(size: 12))
                }
                .toggleStyle(.checkbox)
                .help(preview.files.map { ChatToolWords.short($0, folder: conversation.folder) }.joined(separator: "\n"))
            } else if preview.possible {
                Text("No files changed since this message.").font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
            } else {
                Text("The files stay as they are: \(chat.harness.name) kept no copy of them for this chat.")
                    .font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
            }
        } else {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Asking what changed in the files since…").font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
            }
        }
    }
}

extension ClaudeHistory {
    /// The records of the conversation as it is now. Claude Code keeps every record when it goes back to before a
    /// message (`rewind_conversation`, or Esc Esc in its terminal): the next message's record names the one it follows
    /// (`parentUuid`), and a `last-prompt` record with `rewound` names where the conversation is when nothing came
    /// after. In a conversation that went back, which such a record says, only the chain's records are kept, and the
    /// records that are no message (no `uuid`). One that never went back is as it was written.
    static func current(_ lines: [Substring]) -> [Substring] {
        var uuids: [Int: String] = [:], parents: [String: String] = [:], prompts: [String] = []
        var leaf: String?, rewound = false
        for (index, line) in lines.enumerated() {
            guard line.contains("\"uuid\"") || line.contains("\"last-prompt\""), let record = ClaudeStreamJSON.parse(line),
                  let type = record["type"]?.string else { continue }
            if type == "last-prompt" {
                if record["rewound"]?.bool == true, let id = record["leafUuid"]?.string {
                    leaf = id
                    rewound = true
                }
                continue
            }
            guard record["isSidechain"]?.bool != true, let id = record["uuid"]?.string else { continue }
            uuids[index] = id
            // A compaction's boundary begins the chain again, and names the record before it as its logical parent.
            if let parent = record["parentUuid"]?.string ?? record["logicalParentUuid"]?.string { parents[id] = parent }
            guard ["user", "assistant", "system", "attachment"].contains(type) else { continue }
            leaf = id
            if type == "user", record["toolUseResult"] == nil, record["isMeta"]?.bool != true, !ClaudeSender.named(record["origin"]?["kind"]?.string), !line.contains("\"tool_result\"") {
                prompts.append(id)
            }
        }
        guard rewound, let leaf else { return lines }
        var chain: Set<String> = [], at: String? = leaf
        while let id = at, chain.insert(id).inserted { at = parents[id] }
        guard prompts.contains(where: { !chain.contains($0) }) else { return lines }
        return lines.indices.compactMap { index in uuids[index].map { chain.contains($0) ? lines[index] : nil } ?? lines[index] }
    }
}
