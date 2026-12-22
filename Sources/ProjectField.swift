import SwiftUI

// The field of a project's page. It is the Chat view's composer (`ChatComposer`) over the project's chat that has not
// begun (ProjectDraft.swift); what is of its own is its foot, where the harness, the model and the engine are chosen, the
// mode, and whether the chat works here or in a worktree of its own.

/// What the composer does otherwise on a project's page.
struct ProjectField {
    /// The chats without a project have no folder of the person's.
    var loose = false
    /// The chat opens in a terminal, with what is written as the harness's first message. Its commands and its mode are
    /// the harness's own there.
    var terminal = false
    /// The panel of harness, model and engine is open.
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

/// The row under the text: Add Files, what the chat runs on, its mode, where it works, and Send.
struct ProjectFieldFoot: View {
    let state: PickerState
    let chat: OpenChat
    let conversation: ChatSessionController
    let field: ProjectField
    let attach: () -> Void
    let send: () -> Void
    @State private var width: CGFloat?

    /// What gives way in a narrow window: first the mode's name, which its symbol stands for, then the engine, which the
    /// line under the field has while something is wrong with it. The harness and the model always stay.
    enum Room: Equatable, CaseIterable {
        case whole, short, least

        static func of(_ width: CGFloat, runs: CGFloat, mode: CGFloat, symbol: CGFloat, branch: CGFloat) -> Room {
            // Add Files, Send, and the gaps.
            let left = width - 26 - 26 - 20 - branch
            return left >= runs + mode ? .whole : left >= runs + symbol ? .short : .least
        }
    }

    var body: some View {
        let mode = conversation.capabilities.modes && !field.terminal ? conversation.permissionMode : nil
        let branch = field.loose ? nil : state.repository.map(\.branch)
        let names = ProjectRunsButton.names(state)
        let room = width.map {
            Room.of($0, runs: ChatMenuLabel.width(names.joined(separator: " · ")),
                    mode: mode.map { ChatMenuLabel.width($0.title, mark: $0.mark) } ?? 0, symbol: mode.map { ChatMenuLabel.width(nil, mark: $0.mark) } ?? 0,
                    branch: branch.map { min(ChatMenuLabel.width($0), ProjectBranchMenu.widest) } ?? 0)
        } ?? .whole
        HStack(spacing: 2) {
            Button(action: attach) {
                Image(systemName: "plus").font(.system(size: 13)).frame(width: 26, height: ChatMenuLabel.height)
            }
            .buttonStyle(ChatActionStyle())
            .help("Add files or pictures to the message")
            .accessibilityLabel("Add Files…")
            ProjectRunsButton(state: state, open: field.$choosing, names: room == .least ? Array(names.prefix(2)) : names)
            if let mode { ChatModeMenu(state: state, conversation: conversation, current: mode, short: room != .whole).layoutPriority(1) }
            if let branch { ProjectBranchMenu(state: state, branch: branch).layoutPriority(1) }
            Spacer(minLength: 8)
            ChatSendButton(sending: conversation.sending, name: chat.harness.name, short: true, later: state.canRunLater(chat) ? { state.runLater(chat) } : nil, action: send).layoutPriority(1)
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { width = $0 }
        .foregroundStyle(ChatInk.secondary)
        .font(.system(size: ChatMenuLabel.size))
        .padding(.leading, -7)
    }
}

/// "Claude Code · Qwen4-35B · oMLX", in the page's full ink with the arrows of a pop-up, where what is only said is grey:
/// all three names, so that one sees at once that all three are chosen here. A click opens the panel under it.
struct ProjectRunsButton: View {
    let state: PickerState
    @Binding var open: Bool
    let names: [String]

    /// The harness, the model by its short name, and the engine.
    static func names(_ state: PickerState) -> [String] {
        let id = state.chosen?.id ?? state.modelID
        let models = state.catalog.models.map(\.id)
        // While the engine lists none it is not known whether another one is called the same.
        return [state.harness.name, id.isEmpty ? "Choose a Model" : models.isEmpty ? id : ProjectRuns.short(id, among: models), state.engine.name]
    }

    var body: some View {
        let missing = state.chosen?.blocked != false && state.catalog.state == .ready || !state.harness.usable
        Button { open.toggle() } label: {
            ChatMenuLabel(title: names.joined(separator: " · "), symbol: "cube")
                .foregroundStyle(missing ? ChatInk.warning : .primary)
                .background(open ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
        }
        .buttonStyle(ProjectChoiceStyle())
        .popover(isPresented: $open, arrowEdge: .bottom) { ProjectRunsPanel(state: state) { open = false } }
        .help("Harness, model and engine of this project’s new chats\n" + [state.harness.name, state.modelID, state.engine.name].filter { !$0.isEmpty }.joined(separator: " · "))
        .accessibilityLabel("Harness, model and engine")
        .accessibilityValue([state.harness.name, state.modelID, state.engine.name].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

/// A choice in the field that keeps its own ink, with a ground under the pointer.
struct ProjectChoiceStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Label(configuration: configuration) }
    private struct Label: View {
        let configuration: ButtonStyleConfiguration
        @State private var over = false
        var body: some View {
            configuration.label
                .background(over || configuration.isPressed ? ChatColumn.well : .clear, in: RoundedRectangle(cornerRadius: ChatRadius.row, style: .continuous))
                .onHover { over = $0 }
        }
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
            Toggle(isOn: .constant(true)) {
                Text("Here, on \(branch)")
                Text(Self.changes(state.repository))
            }
            Button { state.perform(.worktreeChat) } label: {
                Text("In a New Worktree…")
                Text("On a branch of its own, beside the others")
            }
            .disabled(!state.enabled(.worktreeChat))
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
