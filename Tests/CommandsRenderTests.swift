import AppKit
import SwiftUI

/// The pictures of a command that runs on after its turn, and of what became of it: SHELLSTAR_RENDER_ONLY=commands
/// Tests/render.sh puts them in build/commands.
extension Tests {
    @MainActor static func renderCommands() throws {
        _ = NSApplication.shared
        for (end, name) in [("", NSAppearance.Name.aqua), ("-dark", .darkAqua)] {
            for state in commandStates() {
                try undoPicture(AnyView(state.view.frame(width: state.width).padding(24).environment(\.appearsActive, true)), state.name + end, NSAppearance(named: name), in: "commands")
            }
        }
    }

    @MainActor private static func commandStates() -> [(name: String, width: CGFloat, view: AnyView)] {
        let conversation = ChatSessionController(harness: "codex", folder: "/Users/someone/Sites/coffee-store", model: "gpt-6", session: nil) { _ in FakeChatEngine() }
        func row(_ id: String, _ command: String, _ status: ChatToolCall.Status, output: String = "") -> ChatItem {
            var call = ChatToolCall(name: "commandExecution", kind: .execute, title: command, input: #"{"command":"x"}"#, inputState: .whole, status: status)
            call.output = output
            return ChatItem(id: id, content: .tool(call))
        }
        func rows(_ items: [ChatItem]) -> AnyView {
            AnyView(ChatToolGroup(conversation: conversation, items: items)
                .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                .background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous)))
        }
        let server = row("server", "npm run dev", .runsOn), long = row("long", "xcodebuild -scheme CoffeeStore -destination 'platform=macOS' -derivedDataPath build/derived clean build test", .runsOn)
        let all = [row("a", "npm install", .done), server, long, row("b", "npm run dev", .cancelled), row("c", "npm run build", .failed, output: "error"), row("d", "npm run watch", .ranOn)]
        let note = ChatNoteView(note: ChatNote(level: .warning, text: "Codex ended the turn, but this command still runs: npm run dev", running: "server"), stop: {})
        return [
            ("still-running", 560, rows([row("a", "npm install", .done), server])),
            ("what-became-of-it", 560, rows(all)),
            ("narrow", 320, rows([server, long])),
            ("could-not-be-ended", 560, AnyView(note.padding(16).frame(maxWidth: .infinity, alignment: .leading).background(ChatColumn.page, in: RoundedRectangle(cornerRadius: 16, style: .continuous)))),
        ]
    }
}
