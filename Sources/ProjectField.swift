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
    static func terminalHint(_ harness: String, _ fits: (String) -> Bool = { _ in true }) -> String {
        let whole = "Write a task. \(harness) opens in its terminal with it"
        return fits(whole) ? whole : "Write a task…"
    }
}

/// Where the chat works: here, on the branch that is checked out, or on a new branch in a worktree of its own.
struct ProjectBranchMenu: View {
    let state: PickerState
    let branch: String
    /// A long branch's name is cut in its middle.
    static let widest: CGFloat = 150

    var body: some View {
        Menu {
            MenuSwitch(title: "Here, on \(branch)", note: Self.changes(state.repository), on: .constant(true))
            MenuButton(title: "In a New Worktree…", note: state.git.pending(in: state.path) == nil ? "On a branch of its own, beside the others" : GitOffer.under(GitPending.reason), off: !state.enabled(.worktreeChat)) { state.perform(.worktreeChat) }
        } label: {
            ChatMenuLabel(title: branch, symbol: "arrow.triangle.branch")
        }
        .menuStyle(.button).buttonStyle(ChatActionStyle()).menuIndicator(.hidden)
        .frame(maxWidth: Self.widest).fixedSize()
        .help("Where the chat works")
        .accessibilityLabel("Where the chat works").accessibilityValue(branch)
    }
    static func changes(_ repository: Repository?) -> String {
        switch repository?.changes {
        case nil: "In the project’s folder"
        case 0: "Nothing is uncommitted"
        case 1: "1 change isn’t committed"
        case let count?: "\(count) changes aren’t committed"
        }
    }
}
