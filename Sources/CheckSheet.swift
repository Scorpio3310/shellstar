import SwiftUI

/// What the sheet Check After Each Turn is about to save, and what Try Now said. It writes nothing itself.
@MainActor @Observable
final class CheckEditor {
    /// The folder the check is for: the project's, where Try Now runs it.
    let path: String
    /// What is saved now. Nil: the project has no check yet.
    let saved: ProjectCheck?
    var command: String
    var minutes: Int
    var sends: Bool
    var tries: Int
    /// The project keeps its chats to their folder, and so their checks: the sheet says so.
    let kept: Bool
    /// What the project's files speak for, offered while the field is empty.
    private(set) var suggestion: CheckSuggestion?
    /// What Try Now came to.
    private(set) var tried: CheckRun?

    /// What Try Now needs of the app. As in a chat: a folder that is not trusted runs nothing, and what holds the
    /// project's chats holds this too.
    struct Port {
        var trusted: @MainActor () -> Bool
        var fence: @MainActor () async -> CheckFence
        var runner: CheckRunner
        /// What a chat here would ask before it starts, and the person's yes to it.
        var question: @MainActor () -> ChatFolderTrust? = { nil }
        var trust: @MainActor (ChatFolderTrust) -> Void = { _ in }
    }
    /// Whether the person trusts the folder, asked by Try Now in one where nothing has run yet.
    private(set) var asking: ChatFolderTrust?
    @ObservationIgnored private let port: Port
    @ObservationIgnored private var stop: CheckStop?

    init(path: String, saved: ProjectCheck?, suggestion: CheckSuggestion? = nil, kept: Bool = false, port: Port) {
        self.path = path
        self.saved = saved
        self.kept = kept
        self.port = port
        self.suggestion = suggestion
        command = saved?.command ?? ""
        minutes = saved?.minutes ?? ProjectCheck.standardMinutes
        sends = (saved?.tries ?? 0) > 0
        tries = saved.flatMap { $0.tries > 0 ? $0.tries : nil } ?? ProjectCheck.standardTries
    }

    /// Looks for a command to offer. It reads the project's files, so away from the main thread.
    func look() async {
        let path = path
        if suggestion == nil { suggestion = await Task.detached { CheckSuggestion.find(in: path) }.value }
    }
    /// What Save writes. Nil while there is no command, or none that can be kept. A check that was off is on again.
    var check: ProjectCheck? {
        let check = ProjectCheck(command: command, minutes: minutes, tries: sends ? tries : 0)
        return check.sound ? check : nil
    }
    var empty: Bool { command.allSatisfy(\.isWhitespace) }
    func use() { if let suggestion { command = suggestion.command } }

    /// The result of Try Now, while the field still has the command it is about: "Passed" under another one would be a
    /// promise nobody kept.
    var result: CheckRun? { tried.flatMap { $0.check.command == check?.command ? $0 : nil } }
    var trying: Bool { stop != nil }
    func tryNow() {
        guard !trying, let check else { return }
        asking = port.trusted() ? nil : port.question()
        guard asking == nil else { tried = nil; return }
        let stop = CheckStop(), path = path, port = port
        self.stop = stop
        tried = CheckRun(check)
        Task {
            var done = CheckRun(check, state: .unstarted(.untrusted))
            if port.trusted() {
                done = await port.runner.run(check, folder: path, fence: await port.fence(), stop: stop) { date in
                    await MainActor.run { if self.stop === stop { self.tried?.began = date } }
                }
            }
            guard self.stop === stop else { return }
            self.stop = nil
            tried = done
        }
    }
    func trustAndTry() {
        guard let asking else { return }
        port.trust(asking)
        self.asking = nil
        tryNow()
    }
    func putOff() { asking = nil }
    func stopTrying() { stop?.set(.person) }
    /// The sheet closes: nothing of it runs on.
    func close() {
        stop?.set(.closed)
        stop = nil
    }
    /// For the pictures.
    func show(_ run: CheckRun) {
        tried = run
        stop = run.running ? CheckStop() : nil
    }
}

/// The sheet Check After Each Turn: the command, how long it may take, and whether its failures go back by themselves.
struct CheckSheet: View {
    @Bindable var editor: CheckEditor
    /// The project's name.
    let project: String
    /// How tall it may be: as the window it hangs in.
    var room = CGFloat.infinity
    var remove: @MainActor () -> Void = {}
    var cancel: @MainActor () -> Void = {}
    var save: @MainActor (ProjectCheck) -> Void = { _ in }

    static let title = "Check After Each Turn", width: CGFloat = 540
    /// Between its parts. Taller lines bring air of their own, and the smallest window has no room for both.
    private var gap: CGFloat { room.isFinite && TextLines.extra > 0 ? 9 : 14 }

    var body: some View {
        SheetRoom(height: room) { content }
            .frame(width: Self.width)
            .task { await editor.look() }
            .onDisappear { editor.close() }
    }
    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(Self.title).font(.title2.bold())
                Spacer()
                Text(project).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }
            .padding([.top, .horizontal], 18)
            VStack(alignment: .leading, spacing: gap) {
                Text("Runs this command in the project's folder when a turn has changed files, and says whether it passed. It runs code the chat has written, with your rights"
                     + (editor.kept ? ", kept to this folder." : "."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                command
                settings
                Text("Runs after turns in the Chat view, not in the terminal.").font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.top, gap).padding(.bottom, gap + 2)
            Divider()
            HStack(spacing: 8) {
                if editor.saved != nil || !editor.empty {
                    Button("Remove", action: remove).disabled(editor.saved?.on != true).help("The project has no check from then on")
                }
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Save") { if let check = editor.check { save(check) } }
                    .keyboardShortcut("s", modifiers: .command).buttonStyle(.borderedProminent).disabled(editor.check == nil)
                    // Blue is what Return does, too.
                    .background { Button("") { if let check = editor.check { save(check) } }.keyboardShortcut(.defaultAction).disabled(editor.check == nil).opacity(0).allowsHitTesting(false).accessibilityHidden(true) }
            }
            .padding(16)
        }
    }

    private var command: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                TextField("Command", text: $editor.command, prompt: Text("Command, such as npm test"))
                    .labelsHidden().textFieldStyle(.roundedBorder).font(.body.monospaced()).autocorrectionDisabled()
                if !editor.empty {
                    if editor.trying {
                        Button("Stop") { editor.stopTrying() }
                    } else {
                        Button("Try Now") { editor.tryNow() }.disabled(editor.check == nil).help("Runs the command once, now")
                    }
                }
            }
            if editor.empty {
                if let found = editor.suggestion {
                    HStack(spacing: 6) {
                        Text("Found in \(found.file):").foregroundStyle(.secondary)
                        Text(found.command).font(.callout.monospaced())
                        Button("Use") { editor.use() }.controlSize(.small).help("Puts it in the field. Nothing runs yet.")
                    }
                    .font(.callout)
                }
            } else { CheckAnswer(editor: editor) }
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Stop After")
                Spacer()
                Picker("Stop After", selection: $editor.minutes) {
                    ForEach(ProjectCheck.limits, id: \.self) { Text($0 == 1 ? "1 minute" : "\($0) minutes").tag($0) }
                }
                .labelsHidden().fixedSize()
            }
            .padding(.horizontal, 10).frame(height: 38)
            Divider().padding(.leading, 10)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Send Failures Back by Itself")
                    Text(editor.sends ? "The chat goes on until the command passes, or has tried this often." : "The chat goes on until the command passes.")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if editor.sends {
                    Picker("Times", selection: $editor.tries) {
                        ForEach(1 ... ProjectCheck.mostTries, id: \.self) { Text($0 == 1 ? "1 time" : "\($0) times").tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                Toggle("Send Failures Back by Itself", isOn: $editor.sends).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quinary.opacity(0.7), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

/// What stands under a command that is tried: the question of trust before it, and then what came of it.
struct CheckAnswer: View {
    let editor: CheckEditor
    var body: some View {
        if let trust = editor.asking {
            ChatFolderQuestion(trust: trust) {
                Button("Not Now") { editor.putOff() }.help("Nothing runs")
                Button("Trust and Try") { editor.trustAndTry() }
                    .help("Trusts this folder for \(trust.name) in the Chat view, and runs the command")
            }
        } else if let run = editor.result { CheckTried(run: run) }
    }
}

/// What Try Now came to, under the command.
struct CheckTried: View {
    let run: CheckRun

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if run.running {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    if let began = run.began {
                        TimelineView(.periodic(from: began, by: 1)) { context in
                            Text(ChatProgress.clock(context.date.timeIntervalSince(began))).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                Label { Text(words).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: symbol).foregroundStyle(tint) }
                    .help(run.detail ?? "")
                if run.failed || run.blocked != nil, !run.output.isEmpty {
                    ChatOutputView(output: run.output, tail: true, command: run.check.command, yields: true)
                }
            }
        }
        .font(.callout)
    }
    /// "Passed · 13 passed in 12 s", "Failed · 1 failed in 12 s", and the line's own words for the rest.
    private var words: String {
        let time = ChatTimes.length(run.took)
        switch run.state {
        case .passed: return (run.words == "Passed" ? "Passed" : "Passed · " + run.words) + " in " + time
        case .failed: return (run.words.hasPrefix("Failed") ? run.words : "Failed · " + run.words) + " in " + time
        case .unstarted: return run.words + (run.detail.map { ". " + $0 } ?? "")
        default: return run.words
        }
    }
    private var symbol: String {
        switch run.state {
        case .passed: "checkmark.circle.fill"
        case .failed, .missing, .unstarted: "xmark.circle.fill"
        default: "stop.circle"
        }
    }
    private var tint: Color {
        switch run.state {
        case .passed: run.clean ? .green : .secondary
        case .failed, .missing, .unstarted: .red
        default: .secondary
        }
    }
}
