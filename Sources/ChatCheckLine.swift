import SwiftUI

/// What a check's line does when it is pressed.
struct ChatCheckActions {
    var flip: @MainActor () -> Void = {}
    var stop: @MainActor () -> Void = {}
    var runAgain: @MainActor () -> Void = {}
    var sendBack: @MainActor () -> Void = {}
    var edit: @MainActor () -> Void = {}
    /// Brings the packages that a worktree lacks, by their folder's name, and runs the check again.
    var bring: @MainActor (String) -> Void = { _ in }
}

/// How a project's check went after a turn, in the look of a tool's line: the last line of the card with the turn's
/// changes, or a card of its own where there is none (`ChatCheckCard`). In a narrow column the command gives way, and
/// what came of it never does. Opened, the line has the whole command and the end of what it printed.
struct ChatCheckLine: View {
    let run: CheckRun
    var open = false
    @Environment(\.chatScroll) private var scroll
    /// It is the newest run and nothing is at work: only then there is something to do about it.
    var acts = true
    /// Send Failure Back is here. Not while the banner over the composer has it: once is enough.
    var sends = true
    var actions = ChatCheckActions()
    @Environment(\.chatType) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if opens {
                Button { scroll.fold(opens: !open) { actions.flip() } } label: { line.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityValue(open ? "Open" : "Closed")
                    .accessibilityHint(open ? "Hides what the check printed" : "Shows what the check printed")
            } else { line }
            if opens, open { opened }
        }
        .font(type.stepFont)
        .contextMenu {
            Button("Copy Command") { ChatCopy.put(run.check.command) }
            if !run.output.isEmpty { Button("Copy Output") { ChatCopy.put(run.output) } }
        }
    }

    /// A run that passed or failed has something to show. The others say it all in the line.
    private var opens: Bool { run.state == .passed || run.failed || run.blocked != nil }

    private var line: some View {
        HStack(alignment: open ? .firstTextBaseline : .center, spacing: 8) {
            Image(systemName: "checkmark.seal").foregroundStyle(ChatInk.secondary).frame(width: 16).accessibilityHidden(true)
            Text(verb).fontWeight(.semibold).fixedSize()
            Text(run.check.command).font(type.codeFont).foregroundStyle(ChatInk.secondary)
                .lineLimit(open ? nil : 1).truncationMode(.tail).multilineTextAlignment(.leading)
                .help(run.check.command)
            if !run.tests.isEmpty, opens {
                ChatFileBadge(words: "Tests changed").fixedSize().help(Self.list(run.tests))
            }
            Spacer(minLength: 8)
            result
        }
        .padding(.horizontal, 12).padding(.vertical, open ? 8 : 0)
        .frame(minHeight: opens || run.running == false && button == nil ? 34 : 40)
    }
    private var verb: String { run.running ? "Checking" : opens ? "Checked" : "Check" }

    @ViewBuilder private var result: some View {
        if run.running {
            ProgressView().controlSize(.mini)
            // Without a time it waits for another chat's check in the same folder.
            if let began = run.began {
                TimelineView(.periodic(from: began, by: 1)) { context in
                    Text(ChatProgress.clock(context.date.timeIntervalSince(began))).monospacedDigit().foregroundStyle(ChatInk.secondary).fixedSize()
                }
            }
            Button("Stop", action: actions.stop).controlSize(.small).fixedSize().help("Ends the check and everything it started")
        } else {
            // A host can be so long that the command would have no room left. The banner has it, and the help here.
            Text(run.blocked == nil ? run.words : "Blocked").foregroundStyle(tint).monospacedDigit().fixedSize()
                .help([run.blocked == nil ? nil : run.words, run.detail].compactMap(\.self).joined(separator: ". "))
            if opens {
                Text(ChatTimes.length(run.took)).foregroundStyle(ChatInk.secondary).monospacedDigit().fixedSize()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(open ? 90 : 0)).accessibilityHidden(true)
            } else if let button {
                Button(button.title, action: button.action).controlSize(.small).fixedSize()
            }
        }
    }
    private var button: (title: String, action: @MainActor () -> Void)? {
        guard acts else { return nil }
        switch run.state {
        case .unstarted(.lacking(let folder)) where ProjectNeeds.names.contains(folder): return ("Take It Along", { actions.bring(folder) })
        case .late, .stopped(.person), .unstarted(.lacking): return ("Run Again", actions.runAgain)
        case .missing, .unstarted(.broken), .unstarted(.nested): return ("Edit Check…", actions.edit)
        default: return nil
        }
    }
    private var tint: Color {
        switch run.state {
        case .passed: run.clean ? ChatColumn.added : ChatInk.secondary
        case .failed, .missing, .unstarted: ChatColumn.removed
        case .running, .late, .stopped: ChatInk.secondary
        }
    }

    private var opened: some View {
        VStack(alignment: .leading, spacing: 9) {
            ChatOutputView(output: run.output.isEmpty ? "It printed nothing." : run.output, tail: true, command: run.check.command)
            if acts {
                HStack(spacing: 8) {
                    Button("Run Again", action: actions.runAgain)
                    Spacer(minLength: 8)
                    if run.failed, sends {
                        Button("Send Failure Back", action: actions.sendBack).buttonStyle(.borderedProminent)
                            .help("Sends the end of this output to the chat and asks it to fix the cause")
                    }
                }
            }
        }
        .padding(.horizontal, 12).padding(.top, 2).padding(.bottom, 12)
    }

    private static func list(_ files: [String]) -> String {
        "The chat changed " + (files.count > 6 ? files.prefix(6).joined(separator: "\n") + "\nand \(files.count - 6) more" : files.joined(separator: "\n"))
    }
}

/// The check's line as the last one of the card with its turn's changes (`ChatTurnCard`).
struct ChatCheckFoot: View {
    let line: ChatCheckLine
    var body: some View {
        VStack(spacing: 0) {
            Divider().padding(.leading, 12)
            line
        }
    }
}

/// The check's line in a card of its own, for a turn that has no card with its changes.
struct ChatCheckCard: View {
    let run: CheckRun
    var open = false
    var acts = true
    var sends = true
    var actions = ChatCheckActions()
    var body: some View {
        ChatCheckLine(run: run, open: open, acts: acts, sends: sends, actions: actions)
            .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: ChatRadius.card, style: .continuous).strokeBorder(ChatColumn.line))
    }
}

/// In the place of the person's bubble, where the app sent a failure back.
struct ChatSentBackLine: View {
    /// Which try it was. Nil for one read back from the records, and for one the person sent on.
    var tries: (number: Int, of: Int)?
    @Environment(\.chatType) private var type
    var body: some View {
        Label("Sent the failure back" + (tries.map { " · try \($0.number) of \($0.of)" } ?? ""), systemImage: "arrow.turn.down.right")
            .font(type.stepFont).foregroundStyle(ChatInk.secondary)
    }
}

/// Over the composer, while failures go back by themselves and once after that.
struct ChatCheckBanner: View {
    let banner: ChatChecker.Banner
    var stop: @MainActor () -> Void = {}
    /// Keep Going and Send Failure Back: both send the newest failure.
    var sendBack: @MainActor () -> Void = {}
    var close: @MainActor () -> Void = {}

    var body: some View {
        ChatBanner(symbol: "checkmark.seal", title: banner.title, text: banner.text, tone: banner.warning ? .warning : .plain,
                   close: banner.action == .stop ? nil : { close() }) {
            switch banner.action {
            case .stop: Button("Stop", action: stop).help("Stops the chat's turn or the check, and sends nothing more by itself")
            case .keepGoing: Button("Keep Going", action: sendBack).help("Sends the last failure back and tries as often again")
            case .sendBack: Button("Send Failure Back", action: sendBack)
            case nil: EmptyView()
            }
        }
    }
}
