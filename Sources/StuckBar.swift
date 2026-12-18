import SwiftUI

/// Over a chat that may be going in circles while its program works: what it repeats, and what can help. It looks as
/// the bar over a chat whose turn stopped does (see `ChatStopBar`). Interrupt presses the harness's own key for that;
/// Interrupt and Ask Why then asks the model, in a fixed message, what blocks it. A long reply has no step to ask about.
struct StuckBar: View {
    let state: PickerState
    let chat: OpenChat
    let finding: StuckFinding

    var body: some View {
        // One row where the words and the buttons fit beside each other, else the buttons go under the words.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                mark
                words
                Spacer(minLength: 8)
                actions
                dismiss
            }
            VStack(alignment: .trailing, spacing: 6) {
                HStack(alignment: .top, spacing: 10) {
                    mark
                    words
                    Spacer(minLength: 8)
                    dismiss
                }
                actions
            }
        }
        .font(.callout)
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    private var mark: some View {
        Image(systemName: StuckWords.symbol).foregroundStyle(.orange).accessibilityHidden(true)
    }
    private var words: some View {
        let title = StuckWords.title(finding, harness: chat.harness.name), detail = StuckWords.detail(finding)
        return VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: title).lineLimit(2)
            Group {
                if let code = detail.code {
                    Text("\(Text(verbatim: code).font(.caption.monospaced()))\(Text(verbatim: detail.rest))")
                } else {
                    Text(verbatim: detail.rest)
                }
            }
            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title + ". " + (detail.code ?? "") + detail.rest)
    }
    private var actions: some View {
        let name = chat.harness.name
        return HStack(spacing: 8) {
            if chat.interrupts {
                Button("Interrupt") { chat.interrupt() }
                    .help("Presses Escape in the chat, which stops \(name)'s turn. \(name) goes on running.")
            }
            if chat.asksWhy {
                Button("Interrupt and Ask Why") { chat.interruptAndAsk() }
                    .help("Stops the turn, then asks the model what blocks it and for another approach, in a message sent for you.")
            }
            if state.resumesElsewhere(chat) {
                Button("Resume with Another Model…") { state.resumeElsewhere(chat) }
                    .help("Choose a model, then go on with this conversation, here. \(name) stops and starts again.")
            }
        }
        .fixedSize()
    }
    private var dismiss: some View {
        Button("Dismiss", systemImage: "xmark") { chat.dismissStuck() }
            .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
            .help("Hide this until the turn ends")
    }
}
