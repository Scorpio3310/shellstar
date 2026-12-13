import SwiftUI
import AppKit

/// An open chat in the sidebar: how it is doing, whose project it is, and what Claude Code calls it.
struct OpenChatRow: View {
    let chat: OpenChat
    let close: () -> Void
    @State private var hovering = false

    /// What the sidebar's selection calls this row. A project is called by its path, which starts with a slash.
    static func tag(_ id: OpenChat.ID) -> String { "chat:" + id.uuidString }

    var body: some View {
        HStack(spacing: 6) {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(chat.name).lineLimit(1).truncationMode(.middle)
                    Text(chat.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            } icon: {
                mark
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(chat.name), \(chat.subtitle)")
            .accessibilityValue(chat.wakeful ? chat.status + ", keeps the Mac awake" : chat.status)
            Spacer(minLength: 4)
            if chat.wakeful {
                Image(systemName: KeepAwakeToggle.symbol(on: true)).font(.caption).foregroundStyle(.secondary)
                    .help("Keeps the Mac awake while it runs").accessibilityHidden(true)
            }
            if hovering {
                Button("Close Chat", systemImage: "xmark", action: close)
                    .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                    .help("Close Chat")
            }
        }
        .onHover { hovering = $0 }
        .accessibilityAction(named: "Close Chat", close)
        .help("\(shortened(chat.folder)) · \(chat.model) · \(chat.status)")
    }

    // Plain colours, not the system's green and orange: in a sidebar those are drawn with vibrancy,
    // which a picture made off screen leaves out, and the previews would show no marks.
    private static let running = Color(red: 0.2, green: 0.78, blue: 0.35), waiting = Color(red: 1, green: 0.58, blue: 0)

    /// Each state has a shape of its own, so that the colour is not the only thing that tells them apart.
    @ViewBuilder private var mark: some View {
        if chat.attention {
            Image(systemName: "bell.badge.fill").foregroundStyle(Self.waiting)
        } else if case .ended(let code) = chat.phase {
            Image(systemName: code == 0 ? "checkmark.circle" : "exclamationmark.circle")
        } else if chat.running {
            Image(systemName: "circle.fill").font(.caption2).foregroundStyle(Self.running)
                .symbolEffect(.pulse, isActive: chat.activity == .working)
        } else {
            Image(systemName: "circle.dotted")
        }
    }
}

/// Turns keeping the Mac awake on and off for one chat. The toolbar and the chat's menu both show it.
struct KeepAwakeToggle: View {
    let state: PickerState
    let chat: OpenChat

    static func symbol(on: Bool) -> String { on ? "cup.and.heat.waves.fill" : "cup.and.heat.waves" }
    static let help = "Keep the Mac from going to sleep while this chat runs. The display may still turn off."

    var body: some View {
        Toggle(Command.keepAwake.title, systemImage: Self.symbol(on: chat.wakeful), isOn: Binding(
            get: { chat.wakeful }, set: { state.terminals.keepAwake(chat, $0) }))
            .disabled(chat.over)
    }
}

/// The bar under a chat whose program has ended. The terminal above it keeps what was printed.
struct ChatEndBar: View {
    let state: PickerState
    let chat: OpenChat

    var body: some View {
        HStack(spacing: 8) {
            Label(chat.outcome, systemImage: chat.phase == .ended(0) ? "checkmark.circle" : "exclamationmark.triangle")
                .foregroundStyle(.secondary).lineLimit(1)
                .accessibilityLabel(chat.outcome)
            Spacer(minLength: 12)
            Button("Close") { state.requestClose(chat) }
                .help("Close this chat. It stays saved and can be resumed later.")
            Button(state.title(.newChat)) { state.restart(chat) }
                .help("Start a new chat in \(chat.name), here")
            if state.tool == "claude" {
                Button("Resume") { state.resume(in: chat) }
                    .buttonStyle(.borderedProminent)
                    .help("Continue the last chat of \(chat.name), here")
            }
        }
        .controlSize(.large)
    }
}

extension EnvironmentValues {
    /// What to draw in the terminal's place. The pictures of the window that the checks draw set this:
    /// a terminal that is not on a screen draws nothing, and a blank area would look like a fault.
    @Entry var terminalStandIn: AnyView? = nil
}

/// The detail area while an open chat is shown: its terminal, and under it whatever there is to say.
struct ChatDetail: View {
    let state: PickerState
    let chat: OpenChat
    @Environment(\.terminalStandIn) private var standIn

    var body: some View {
        let terminals = state.terminals
        VStack(spacing: 0) {
            if let standIn { standIn } else {
                TerminalHost(terminals: terminals, chat: chat, view: chat.view, theme: terminals.theme,
                             focusRequests: terminals.focusRequests)
            }
            if chat.over || !state.notice.isEmpty {
                Divider()
                VStack(spacing: 10) {
                    Feedback(state: state)
                    if chat.over { ChatEndBar(state: state, chat: chat) }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
            }
            let facts = state.status(of: chat)
            if !facts.isEmpty {
                Divider()
                ChatStatusBar(items: facts)
            }
        }
    }
}

/// One line under a running chat: the model that answers, its effort, the context in use, speed and memory.
/// A window too narrow for all of it drops facts from the end.
struct ChatStatusBar: View {
    let items: [StatusItem]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach((1 ... max(1, items.count)).reversed(), id: \.self) { count in
                HStack(spacing: 14) {
                    ForEach(items.prefix(count)) { item in
                        Label(item.text, systemImage: item.symbol)
                            .labelStyle(StatusLabel())
                            .help(item.help)
                            .accessibilityLabel(item.help + ": " + item.text)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .font(.callout).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
        .padding(.horizontal, 12).frame(height: 26)
        .accessibilityElement(children: .contain).accessibilityLabel("Chat status")
    }
}

/// A small symbol close to its text, and text that never wraps or shrinks out of the row.
private struct StatusLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.imageScale(.small).accessibilityHidden(true)
            configuration.title.fixedSize()
        }
    }
}

/// Asks before a running chat is closed.
struct CloseConfirmation: ViewModifier {
    let state: PickerState

    func body(content: Content) -> some View {
        content.alert("End this chat?", isPresented: Binding(
            get: { state.closeRequest != nil && state.screen == .projects },
            set: { if !$0 { state.cancelClose() } }), presenting: state.closeRequest) { id in
            // The button names the chat it was shown for, as the question before an unload does.
            Button("End Chat", role: .destructive) { state.confirmClose(id) }
            Button("Cancel", role: .cancel) { state.cancelClose() }
        } message: { _ in
            Text("Claude Code stops now. The conversation is saved, and you can resume it later from the project's recent chats.")
        }
    }
}
