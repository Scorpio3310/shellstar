import AppKit
import SwiftUI

/// The line on a project's page: the chat that Claude Code deletes first, of all projects, and the way to keep them. It stays until
/// it is answered in the sheet, where the facts are. One row, however narrow the page is, so that what stands under it never moves.
struct KeepChatsLine: View {
    let going: ClaudeKeeping.Going
    let folder: String
    let now: Date
    let calendar: Calendar
    let keep: () -> Void

    var body: some View {
        let parts = ClaudeKeeping.parts(going, shown: folder, now: now, calendar: calendar), whole = ClaudeKeeping.text(parts)
        HStack(spacing: 14) {
            KeepChatsWords {
                ForEach(Array(parts.enumerated()), id: \.offset) { at, part in
                    switch part {
                    // The whole sentence, with the whole names, is behind each name: that is what gets cut.
                    case .chat(let name): Text(verbatim: name).truncationMode(.middle).help(whole).layoutValue(key: KeepChatsWords.Turn.self, value: 1)
                    case .project(let name): Text(verbatim: name).truncationMode(.middle).help(whole).layoutValue(key: KeepChatsWords.Turn.self, value: 2)
                    case .words(let words): Text(verbatim: words).truncationMode(.tail).layoutValue(key: KeepChatsWords.Turn.self, value: at == parts.count - 1 ? 3 : 0)
                    }
                }
                .lineLimit(1)
            }
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isStaticText).accessibilityLabel(Text(verbatim: whole))
            .help(ClaudeKeeping.help(going.on(folder, now)))
            Button("Keep Chats…", action: keep).buttonStyle(.plain).foregroundStyle(Color.primary).fixedSize()
                .help("Shows the line it would add to Claude Code's settings")
        }
        .frame(maxWidth: .infinity)
    }
}

/// A sentence in one row. Where the room is too small, its pieces are cut in turn: the chat's name in its middle, then the projects',
/// the longest first, each to a rest that can still be read, and only then the end of the sentence.
struct KeepChatsWords: Layout {
    /// When a piece is cut: never (0), or first, second and last (1 to 3).
    struct Turn: LayoutValueKey { static let defaultValue = 0 }
    /// How wide a chat's name is at most, also with more room.
    static let most: CGFloat = 240
    /// Which pieces give way after which, and to what width: about "Move…als", then "M…ls". The last is for three long names in the
    /// narrowest window.
    static let steps: [(turn: Int, least: CGFloat)] = [(1, 64), (2, 56), (1, 36), (2, 36), (3, 60), (1, 26), (2, 26), (3, 26)]

    /// How wide each piece is. `room`: nil for as much as it takes.
    static func widths(_ pieces: [(width: CGFloat, turn: Int)], _ room: CGFloat?) -> [CGFloat] {
        var widths = pieces.map { $0.turn == 1 ? min($0.width, most) : $0.width }
        guard let room else { return widths }
        for step in steps {
            for index in pieces.indices.filter({ pieces[$0].turn == step.turn }).sorted(by: { widths[$0] > widths[$1] }) {
                let over = widths.reduce(0, +) - room
                guard over > 0 else { return widths }
                widths[index] -= min(over, max(0, widths[index] - step.least))
            }
        }
        return widths
    }
    /// What each piece is offered, nil where it is whole, and how wide it is then: a name that was cut takes less than it was offered,
    /// and the words after it close up.
    private func pieces(_ views: Subviews, _ room: CGFloat?) -> [(offered: ProposedViewSize, size: CGSize)] {
        let whole = views.map { $0.sizeThatFits(.unspecified) }
        // Half a point more than there is: what was measured is rounded, and nothing is cut for that.
        return zip(views, zip(whole, Self.widths(zip(views, whole).map { ($1.width, $0[Turn.self]) }, room.map { $0 + 0.5 }))).map { view, both in
            let (whole, width) = both
            guard width < whole.width else { return (.unspecified, whole) }
            let offered = ProposedViewSize(width: width, height: whole.height)
            return (offered, CGSize(width: min(width, view.sizeThatFits(offered).width), height: whole.height))
        }
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let pieces = pieces(subviews, proposal.width)
        return CGSize(width: pieces.map(\.size.width).reduce(0, +), height: pieces.map(\.size.height).max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        // By the room it was offered, not by what it took of it: that would cut once more.
        for (view, piece) in zip(subviews, pieces(subviews, proposal.width ?? bounds.width)) {
            view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: piece.offered)
            x += piece.size.width
        }
    }
}

/// Keep Claude Code's Chats: what Claude Code deletes and when, the one line that Keep Chats adds to its settings and in which
/// file, and what comes with it. Nothing is written before Keep Chats is pressed. When it can't be, the sheet stays and says why.
/// Once Claude Code's own settings have a number, what is left to say is where a project's own lower one stands. The app writes
/// into no project's settings.
struct KeepChatsSheet: View {
    let state: PickerState
    /// The project whose page it was opened from. None in Settings.
    var shown = ""
    /// Kept: the sheet has closed, and these are the words for it. From Settings the row says it, and nothing else has to.
    var kept: (String) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss

    @State private var written: ClaudeKeeping.Written?
    @State private var writing = false
    @State private var size: Int64?
    @State private var own: String?
    @State private var file: ClaudeKeeping.File

    /// `written` is for the pictures: the sheet begins without a word of what went wrong.
    init(state: PickerState, shown: String = "", written: ClaudeKeeping.Written? = nil, size: Int64? = nil, own: String? = nil, kept: @escaping (String) -> Void = { _ in }) {
        (self.state, self.shown, self.kept) = (state, shown, kept)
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
                if theirs.isEmpty { mine } else { others }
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

    /// The projects with a lower number, while that is all there is left to do. Not while Keep Chats writes, nor over what came of it.
    private var theirs: [ClaudeKeeping.Own] {
        guard case .set? = keeper.state, written == nil, !writing else { return [] }
        // The one that the line names comes first.
        let named = keeper.going?.on(shown, keeper.now).limit.by ?? []
        return keeper.own.filter { named.contains($0.place) } + keeper.own.filter { !named.contains($0.place) }
    }
    private func counted(_ first: String?) -> String {
        ((first.map { [$0] } ?? []) + (keeper.going.map { [ClaudeKeeping.count(state.named($0), shown: shown, now: keeper.now, calendar: keeper.source.calendar, it: first == nil ? "Claude Code" : "it")] } ?? [])).joined(separator: " ")
    }

    @ViewBuilder private var others: some View {
        if keeper.going != nil { Text(verbatim: counted(nil)).fixedSize(horizontal: false, vertical: true) }
        Text(verbatim: (ClaudeKeeping.own(theirs.map { ($0.place.name, $0.days) }, still: false) ?? "")
             + " \(appName) writes into no project's settings: raise the number there, or take the line out.").fixedSize(horizontal: false, vertical: true)
        // More than a few would be a list to scroll, and Show File shows the first.
        ForEach(theirs.prefix(3), id: \.file) { line($0.days, in: shortened($0.file.path), "\(ClaudeKeeping.span($0.days))") }
        if case .set(let days)? = keeper.state {
            Text("Claude Code's own settings say \(ClaudeKeeping.span(days)). A project's go before them.")
                .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var mine: some View {
        Text(verbatim: counted(ClaudeKeeping.sentence(.standard)))
            .fixedSize(horizontal: false, vertical: true)
        Text(file.there ? "Keep Chats adds one line to Claude Code's own settings and changes nothing else there:"
             : "Keep Chats makes Claude Code's settings file, with one line in it:")
            .fixedSize(horizontal: false, vertical: true)
        line(ClaudeKeeping.long, in: file.words, "10 years")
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

    private func line(_ days: Int, in path: String, _ span: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: path).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: ClaudeKeeping.words(days))
                Spacer(minLength: 12)
                Text(verbatim: span).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .font(.system(.callout, design: .monospaced))
        .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .quaternarySystemFill)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(ClaudeKeeping.key) \(days), \(span), in \(path)"))
    }

    @ViewBuilder private var buttons: some View {
        switch written {
        case nil where !theirs.isEmpty:
            refuse
            Spacer()
            Button("Show File") { state.showClaudeSettings(theirs.first?.file) }
            close
        case nil, .kept?:
            refuse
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
    private var refuse: some View {
        Button("Don't Keep") {
            state.letClaudeChatsGo()
            dismiss()
        }
        .help("Claude Code goes on deleting old chats. You can still keep them later, in Settings › Chats.")
    }
    private var close: some View { Button("Close") { dismiss() }.closesSheet { dismiss() } }

    private func keep() {
        guard !writing else { return }
        writing = true
        Task {
            let result = await state.keepClaudeChats()
            file = ClaudeKeeping.File(keeper.source.places().user)
            if let fault = ClaudeKeeping.fault(result) {
                (written, writing) = (result, false)
                AccessibilityNotification.Announcement(fault).post()
            } else {
                // Ten years are not the whole truth where a project deletes sooner. The line says it, if a chat is in danger now.
                let own = ClaudeKeeping.own(keeper.own.map { ($0.place.name, $0.days) })
                dismiss()
                kept(keeper.line != nil ? ClaudeKeeping.keptButTheirs : ([ClaudeKeeping.kept] + (own.map { [$0] } ?? [])).joined(separator: " "))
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
    /// The projects that delete sooner than the number says, which would else be no more than half the truth.
    private var own: String? { ClaudeKeeping.own(state.keeper.own.map { ($0.place.name, $0.days) }, still: false) }

    var body: some View {
        SettingLine(text: Self.said(text, state.keeper.state, own)) {
            switch state.keeper.state {
            case nil, .standard?: Button("Keep Chats…") { asking = true }.disabled(state.keeper.state == nil)
            // The number is there. The sheet shows what a project's own still takes.
            case .set? where own != nil: Button("Keep Chats…") { asking = true }
            case .set?, .paused?: Button("Show File") { state.showClaudeSettings() }
            case .managed?: EmptyView()
            }
        }
        .sheet(isPresented: $asking) { KeepChatsSheet(state: state) }
        .task { await state.lookAtKeeping() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await state.lookAtKeeping() } }
    }
    static func said(_ text: SettingText, _ state: ClaudeKeeping.State?, _ own: String? = nil) -> SettingText {
        var text = text
        if let state { text.detail = ([ClaudeKeeping.sentence(state)] + (own.map { [$0] } ?? [])).joined(separator: " ") }
        return text
    }
}
