import Foundation
import SQLite3

/// A Codex conversation that went back to an earlier message (`thread/revert`), as Codex 0.179 writes it down: it goes on
/// in a new file that names the old one and how much of it was kept.
extension Tests {
    static func chatCodexReverts() throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("codex-revert-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        let day = root.appendingPathComponent("sessions/2026/12/20", isDirectory: true)
        try fm.createDirectory(at: day, withIntermediateDirectories: true)
        let id = "01a29459-8c23-7921-8a89-ef969940d507", first = "01a29999-0000-7000-8000-0000000000aa", second = "01a29999-0000-7000-8000-0000000000bb"

        func turn(_ number: Int) -> [String] {
            [#"{"type":"event_msg","payload":{"type":"task_started","turn_id":"turn-\#(number)"}}"#,
             #"{"type":"turn_context","payload":{"model":"demo-model","approval_policy":"on-request","sandbox_policy":{"type":"workspace-write"}}}"#,
             #"{"type":"event_msg","payload":{"type":"user_message","message":"Message \#(number)"}}"#,
             #"{"type":"response_item","payload":{"type":"message","id":"reply-\#(number)","role":"assistant","content":[{"type":"output_text","text":"Reply \#(number)"}]}}"#,
             #"{"type":"event_msg","payload":{"type":"token_count","info":{"last_token_usage":{"total_tokens":\#(number * 100)}}}}"#,
             #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"turn-\#(number)"}}"#]
        }
        func meta(_ base: (file: String, end: Int)? = nil) -> String {
            let from = base.map { #","history_base":{"thread_id":"\#($0.file)","end_ordinal_exclusive":9,"end_byte_offset":\#($0.end)}"# } ?? ""
            return #"{"type":"session_meta","payload":{"session_id":"\#(id)","id":"\#(id)","cwd":"/p","cli_version":"0.179.0","source":"cli","history_mode":"paginated"\#(from)}}"#
        }
        func bytes(_ lines: [String]) -> Int { lines.reduce(0) { $0 + $1.utf8.count + 1 } }
        func write(_ lines: [String], _ name: String) throws -> URL {
            let url = day.appendingPathComponent(name)
            try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        func said(_ history: ChatHistory?) -> [String] {
            (history?.turns ?? []).flatMap(\.items).compactMap { item in
                switch item.content {
                case .user(let message): message.text
                case .assistant(let text): text.text
                default: nil
                }
            }
        }
        func read() -> [String] { said(ChatHistory.read(harness: "codex", folder: "/p", session: id, codex: root, pictures: nil)) }
        func words(_ numbers: Int...) -> [String] { numbers.flatMap { ["Message \($0)", "Reply \($0)"] } }

        let old = [meta()] + turn(1) + turn(2) + turn(3)
        let oldFile = try write(old, "rollout-2026-12-20T17-47-06-\(id).jsonl")
        check(read() == words(1, 2, 3), "Codex: a conversation is read from its file")

        // Back to before the third message, and on with a fourth.
        let kept = bytes([meta()] + turn(1) + turn(2))
        let again = [meta((id, kept))] + turn(4)
        let newFile = try write(again, "rollout-2026-12-20T18-30-00-\(id)_\(first).jsonl")
        check(CodexStore.id(of: oldFile) == id && CodexStore.id(of: newFile) == id,
              "Codex: a file that goes on after a revert is still the conversation's, whose id comes before the file's own")
        check(CodexStore.rollout(of: id, in: root)?.lastPathComponent == newFile.lastPathComponent,
              "Codex: without its list the newest of a conversation's files is the one that counts")
        check(read() == words(1, 2, 4), "Codex: after a revert the kept turns are read from the file before, up to where it was cut, and the new ones after them")
        check(CodexStore.facts(of: id, in: root)?.tokens == 400, "Codex: the conversation's figures are the newest file's")

        // Back again, now to before the second message: the file between adds nothing.
        _ = try write([meta((id, bytes([meta()] + turn(1))))] + turn(5), "rollout-2026-12-20T18-40-00-\(id)_\(second).jsonl")
        check(read() == words(1, 5), "Codex: a second revert to further back goes on from the first file")
        // And one that keeps a turn of the file between, which itself goes on from the first.
        _ = try write([meta((first, bytes(again)))] + turn(6), "rollout-2026-12-20T18-50-00-\(id)_\(second).jsonl")
        try fm.removeItem(at: day.appendingPathComponent("rollout-2026-12-20T18-40-00-\(id)_\(second).jsonl"))
        check(read() == words(1, 2, 4, 6), "Codex: a revert of a conversation that was reverted before is followed through every file")
        // A file that goes on from itself, or from one that is gone, is read as far as it goes.
        _ = try write([meta((second, 40))] + turn(7), "rollout-2026-12-20T18-50-00-\(id)_\(second).jsonl")
        check(read() == words(7), "Codex: a file that names itself is read once")
        _ = try write([meta(("01a29999-0000-7000-8000-0000000000cc", 40))] + turn(8), "rollout-2026-12-20T18-50-00-\(id)_\(second).jsonl")
        check(read() == words(8), "Codex: with the file before gone, the conversation has what is left")

        // The process that writes it, for the terminal's chat, for moving to the Chat view and for a second Codex.
        let holder = Process()
        holder.executableURL = URL(fileURLWithPath: "/bin/sleep")
        holder.arguments = ["60"]
        try holder.run()
        defer { holder.terminate() }
        if let leader = ProcessTree.entry(holder.processIdentifier) {
            check(CodexStore.session(of: leader, in: root, files: { _ in [newFile.path] }) == id
                  && ChatSurface.recorded(harness: "codex", folder: "/p", session: id, codex: root),
                  "Codex: a terminal's conversation is known after a revert too")
        } else { check(false, "Codex: a terminal's conversation is known after a revert too") }
        let table = [ProcessEntry(pid: 300, parent: 1, group: 300)]
        check(ChatWriters.outside("codex", session: id, own: [], table: table, codex: root, executable: { _ in "/opt/bin/codex" },
                                  files: { _ in [newFile.path] }) == 300,
              "Codex: a conversation another Codex has open is seen after a revert too")
    }
}
