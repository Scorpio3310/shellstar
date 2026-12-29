import SwiftUI

// The field of a project's page. It is the Chat view's composer (`ChatComposer`) over the project's chat that has not
// begun (ProjectDraft.swift), with the same buttons under it (`ChatChoices`), where the harness can still be chosen.

/// What the composer does otherwise on a project's page.
struct ProjectField {
    /// The chats without a project have no folder of the person's.
    var loose = false
    /// The chat opens in a terminal, with what is written as the harness's first message. Its commands and its mode are
    /// the harness's own there.
    var terminal = false
    /// A panel of the field is open: the harness's or the model's.
    @Binding var choosing: Bool
    /// Return: the chat begins.
    let begin: @MainActor () -> Void

    /// How many lines an empty field is tall, here and in a chat without a message.
    static let lines = 3
    static func terminalHint(_ harness: String, app: Bool, _ fits: (String) -> Bool = { _ in true }) -> String {
        let whole = "Write a task. \(harness) opens in \(app ? "the Terminal app" : "its terminal") with it"
        return fits(whole) ? whole : "Write a task…"
    }
}
