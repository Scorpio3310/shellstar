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
    }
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

/// The project page's row, under Keep to This Folder.
struct ProjectCheckRow: View {
    let check: ProjectCheck?
    var edit: @MainActor () -> Void = {}

    static let title = "Check After Each Turn"

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                Text(value).font(shown ? .body.monospaced() : .body).lineLimit(1).truncationMode(.tail).help(check?.command ?? "")
                Button(check == nil ? "Add…" : "Edit…", action: edit).controlSize(.small).padding(.vertical, -2)
                    .help("A command, such as npm test, that says after each turn whether the project still works")
            }
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.title)
                    if let check, check.on, check.tries > 0 {
                        Text("Sends failures back by itself").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            } icon: { Image(systemName: "checkmark.seal") }
        }
    }
    private var shown: Bool { check?.on == true }
    private var value: String { check.map { $0.on ? $0.command : "Off" } ?? "None" }
}

/// The sheet Check After Each Turn: the command, how long it may take, and whether its failures go back by themselves.
struct CheckSheet: View {
    @Bindable var editor: CheckEditor
    /// The project's name.
    let project: String
    var remove: @MainActor () -> Void = {}
    var cancel: @MainActor () -> Void = {}
    var save: @MainActor (ProjectCheck) -> Void = { _ in }

    static let width: CGFloat = 540

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(ProjectCheckRow.title).font(.title2.bold())
                Spacer()
                Text(project).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }
            .padding([.top, .horizontal], 18)
            VStack(alignment: .leading, spacing: 14) {
                Text("Runs this command in the project's folder when a turn has changed files, and says whether it passed. It runs code the chat has written, with your rights"
                     + (editor.kept ? ", kept to this folder." : "."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                command
                settings
                Text("Runs after turns in the Chat view, not in the terminal.").font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 16)
            Divider()
            HStack(spacing: 8) {
                if editor.saved != nil || !editor.empty {
                    Button("Remove", action: remove).disabled(editor.saved == nil).help("The project has no check from then on")
                }
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Save") { if let check = editor.check { save(check) } }
                    .keyboardShortcut("s", modifiers: .command).buttonStyle(.borderedProminent).disabled(editor.check == nil)
            }
            .padding(16)
        }
        .frame(width: Self.width)
        .task { await editor.look() }
        .onDisappear { editor.close() }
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
            } else if let run = editor.result {
                CheckTried(run: run)
            }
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
                if run.failed, !run.output.isEmpty {
                    ChatOutputView(output: run.output, failed: true, tail: true, command: run.check.command).frame(maxHeight: 160)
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
