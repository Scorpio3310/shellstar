import AppKit
import SwiftUI

/// The line on a project's page: the chat that Claude Code deletes first, of all projects, and the way to keep them. It stays until
/// it is answered in the sheet, where the facts are.
struct KeepChatsLine: View {
    let going: ClaudeKeeping.Going
    let folder: String
    let now: Date
    let calendar: Calendar
    let keep: () -> Void

    var body: some View {
        ProjectLine {
            Text(verbatim: ClaudeKeeping.line(going, shown: folder, now: now, calendar: calendar))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).help(ClaudeKeeping.lineHelp)
            Button("Keep Chats…", action: keep).buttonStyle(.plain).foregroundStyle(Color.primary).fixedSize()
                .help("Shows the line it would add to Claude Code's settings")
        }
    }
}

/// Keep Claude Code's Chats: what Claude Code deletes and when, the one line that Keep Chats adds to its settings and in which
/// file, and what comes with it. Nothing is written before Keep Chats is pressed. When it can't be, the sheet stays and says why.
struct KeepChatsSheet: View {
    let state: PickerState
    /// Kept: the sheet has closed, and these are the words for it. From Settings the row says it, and nothing else has to.
    var kept: (String) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss

    @State private var written: ClaudeKeeping.Written?
    @State private var writing = false
    @State private var size: Int64?
    @State private var own: String?
    @State private var file: ClaudeKeeping.File

    /// `written` is for the pictures: the sheet begins without a word of what went wrong.
    init(state: PickerState, written: ClaudeKeeping.Written? = nil, size: Int64? = nil, own: String? = nil, kept: @escaping (String) -> Void = { _ in }) {
        (self.state, self.kept) = (state, kept)
        _written = State(initialValue: written)
        _size = State(initialValue: size)
        _own = State(initialValue: own)
        _file = State(initialValue: ClaudeKeeping.File(state.keeper.source.places().user))
    }

    private var keeper: ClaudeKeeper { state.keeper }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Keep Claude Code's Chats").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(verbatim: ([ClaudeKeeping.sentence(.standard)] + (keeper.going.map { [ClaudeKeeping.count($0, now: keeper.now, calendar: keeper.source.calendar)] } ?? [])).joined(separator: " "))
                    .fixedSize(horizontal: false, vertical: true)
                Text(file.there ? "Keep Chats adds one line to Claude Code's own settings and changes nothing else there:"
                     : "Keep Chats makes Claude Code's settings file, with one line in it:")
                    .fixedSize(horizontal: false, vertical: true)
                line
                if let fault = written.flatMap(ClaudeKeeping.fault) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(ChatInk.warning).accessibilityHidden(true)
                        Text(fault).fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text(verbatim: (["This holds for every project, and outside \(appName) too. What Claude Code keeps beside its chats, such as plans and copies of files from before its edits, stays as long. All of it is plain text on this Mac."]
                         + (size.map { [ClaudeKeeping.size($0)] } ?? []) + (own.map { [$0] } ?? [])).joined(separator: " "))
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(18)
            Divider()
            HStack(spacing: 8) { buttons }.padding(.horizontal, 16).padding(.vertical, 14)
        }
        .frame(width: 480)
        .task {
            await state.lookAtKeeping(anyway: true)
            if own == nil { own = await state.ownKeeping() }
            guard size == nil, keeper.source.looks else { return }
            let root = keeper.source.root()
            // Until it is known nothing is said of it.
            let found = await Task.detached(priority: .utility) { ClaudeKeeping.size(root) }.value
            if found > 0 { size = found }
        }
    }

    private var line: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: file.words).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: ClaudeKeeping.words())
                Spacer(minLength: 12)
                Text("10 years").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .font(.system(.callout, design: .monospaced))
        .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .quaternarySystemFill)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(ClaudeKeeping.key) \(ClaudeKeeping.long), 10 years, in \(file.words)"))
    }

    @ViewBuilder private var buttons: some View {
        switch written {
        case nil, .kept?:
            Button("Don't Keep") {
                state.letClaudeChatsGo()
                dismiss()
            }
            .help("Claude Code goes on deleting old chats. You can still keep them later, in Settings › Chats.")
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Keep Chats") { keep() }.keyboardShortcut(.defaultAction).disabled(writing)
        case .there?:
            Spacer()
            close
        case let failed?:
            Button("Show File") { state.showClaudeSettings() }
            if failed == .changed { Button("Try Again") { keep() }.disabled(writing) } else {
                Button("Copy Line") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(ClaudeKeeping.words(), forType: .string)
                }
            }
            Spacer()
            close
        }
    }
    private var close: some View { Button("Close") { dismiss() }.closesSheet { dismiss() } }

    private func keep() {
        guard !writing else { return }
        writing = true
        Task {
            let result = await state.keepClaudeChats()
            writing = false
            file = ClaudeKeeping.File(keeper.source.places().user)
            if let fault = ClaudeKeeping.fault(result) {
                written = result
                AccessibilityNotification.Announcement(fault).post()
            } else {
                // Ten years are not the whole truth where a project deletes sooner. Looked at anew: the sheet may not have it yet.
                let own = await state.ownKeeping()
                dismiss()
                kept(([ClaudeKeeping.kept] + (own.map { [$0] } ?? [])).joined(separator: " "))
            }
        }
    }
}

extension ClaudeKeeping {
    /// The settings file as the sheet names it: its path, and for a link where that leads.
    struct File: Equatable, Sendable {
        var words: String
        /// Whether there is one. Else Keep Chats makes it.
        var there: Bool

        init(_ url: URL) {
            var info = stat()
            there = lstat(url.path, &info) == 0
            words = shortened(url.path)
            // The file may be a link, or its folder.
            let links = [url, url.deletingLastPathComponent()].contains { lstat($0.path, &info) == 0 && info.st_mode & S_IFMT == S_IFLNK }
            guard there, links else { return }
            let leads = real(url.path) ?? (try? fm.destinationOfSymbolicLink(atPath: url.path))
            if let leads { words += ", a link to " + shortened(leads) }
        }
    }
}

/// Settings › Chats › Keep Claude Code's Chats: what Claude Code does with its chats now, read from its settings, and the way to the
/// sheet, or to the file where somebody has decided already.
struct KeepChatsRow: View {
    let state: PickerState
    let text: SettingText
    @State private var asking = false
    /// A project that deletes sooner than the number says, which would else be no more than half the truth.
    @State private var own: String?

    /// `own` is for the pictures.
    init(state: PickerState, text: SettingText, own: String? = nil) {
        (self.state, self.text) = (state, text)
        _own = State(initialValue: own)
    }

    var body: some View {
        SettingLine(text: Self.said(text, state.keeper.state, own)) {
            switch state.keeper.state {
            case nil, .standard?: Button("Keep Chats…") { asking = true }.disabled(state.keeper.state == nil)
            case .set?, .paused?: Button("Show File") { state.showClaudeSettings() }
            case .managed?: EmptyView()
            }
        }
        .sheet(isPresented: $asking) { KeepChatsSheet(state: state) }
        .task(id: state.keeper.state) { await look() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await look() } }
    }
    private func look() async {
        await state.lookAtKeeping()
        guard state.keeper.source.looks else { return }
        // An organization's number goes before a project's, and with a broken file nothing is deleted.
        own = switch state.keeper.state {
        case .standard?: await state.ownKeeping(than: ClaudeKeeping.standard, still: false)
        case .set(let days)?: await state.ownKeeping(than: days, still: false)
        default: nil
        }
    }
    static func said(_ text: SettingText, _ state: ClaudeKeeping.State?, _ own: String? = nil) -> SettingText {
        var text = text
        if let state { text.detail = ([ClaudeKeeping.sentence(state)] + (own.map { [$0] } ?? [])).joined(separator: " ") }
        return text
    }
}
