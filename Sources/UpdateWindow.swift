import AppKit
import SwiftUI

/// A release's notes as they are written on GitHub, in Markdown: headings, bullets, numbered items and paragraphs, each
/// with its own bold, italics, code and links. Anything Markdown has beyond that shows as the text it is.
enum ReleaseNotes {
    enum Block: Equatable {
        case heading(AttributedString)
        case bullet(AttributedString)
        /// An item of a numbered list, with its number as it is written, such as "1.".
        case numbered(String, AttributedString)
        case paragraph(AttributedString)
    }
    /// The most of the notes that is shown, in characters. A release's notes are a page or two; anything longer is
    /// cut at a line, so that notes of any length cannot hold the window up. The rest is on the release's page.
    static let most = 20_000
    static let rest = "The rest of the notes is on the release's page."
    /// The same with a link to that page.
    static func rest(on page: URL?) -> AttributedString {
        var words = AttributedString(rest)
        if let page, page.scheme?.lowercased() == "https", let place = words.range(of: "the release's page") { words[place].link = page }
        return words
    }

    /// `page`: the release's, for what is cut.
    static func blocks(_ text: String, page: URL? = nil) -> [Block] {
        var text = text
        let cut = text.count > most
        if cut {
            text = String(text.prefix(most))
            if let end = text.lastIndex(of: "\n") { text = String(text[..<end]) }
        }
        text = pictures(text)
        var blocks: [Block] = [], lines: [String] = []
        var kind: (String) -> Block = { .paragraph(inline($0)) }
        func finish() {
            if !lines.isEmpty {
                let block = kind(lines.joined(separator: " "))
                // A picture without a word to it leaves an empty paragraph.
                if case .paragraph(let text) = block, text.characters.allSatisfy(\.isWhitespace) {} else { blocks.append(block) }
            }
            lines = []
        }
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || tags(line) || line.hasPrefix("```") || line.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" }) && line.count >= 3 {
                finish()
            } else if let heading = heading(line) {
                finish()
                blocks.append(.heading(inline(heading)))
            } else if let item = item(line) {
                finish()
                let number = item.number
                kind = { text in number.map { .numbered($0, inline(text)) } ?? .bullet(inline(text)) }
                lines = [item.text]
            } else {
                // A line under an item that is not a new one carries the item on. Elsewhere lines make a paragraph.
                if lines.isEmpty { kind = { .paragraph(inline($0)) } }
                lines.append(line)
            }
        }
        finish()
        if cut { blocks.append(.paragraph(rest(on: page))) }
        return blocks
    }
    /// GitHub writes a picture that is dropped into the notes as `<img alt="…" src="…">`. Here it is Markdown's `![…](…)`, and says
    /// what that would: its words, but for GitHub's own "Image". Comments go, as GitHub shows none.
    static func pictures(_ text: String) -> String {
        guard text.contains("<") else { return text }
        return text.replacing(/<!--(?:[^-]|-(?!->))*-->/, with: "").replacing(/<img\b[^>]*>/.ignoresCase()) { tag in
            func value(_ found: Regex<(Substring, Substring?, Substring?)>.Match?) -> String {
                String((found?.1 ?? found?.2) ?? "").filter { !"[]()<>\n".contains($0) }
            }
            let words = value(tag.output.firstMatch(of: /\salt\s*=\s*(?:"([^"]*)"|'([^']*)')/.ignoresCase()))
            let address = value(tag.output.firstMatch(of: /\ssrc\s*=\s*(?:"([^"]*)"|'([^']*)')/.ignoresCase())).replacing(" ", with: "%20")
            return "![\(words.lowercased() == "image" ? "" : words)](\(address))"
        }
    }
    /// A line of nothing but HTML's tags, which would stand there as they are.
    private static func tags(_ line: String) -> Bool {
        line.hasPrefix("<") && line.wholeMatch(of: /(?:<\/?[A-Za-z][A-Za-z0-9-]*(?:\s[^>]*)?\/?>\s*)+/) != nil
    }
    /// One line's bold, italics, code and links. A line that is not Markdown is its own text. Only a link to a web
    /// page over https stays a link: one to a file, a share, a setting or a script is plain text, as it is not
    /// something a release's notes have reason to open.
    static func inline(_ text: String) -> AttributedString {
        var found = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        let other = found.runs.compactMap { run in run.link.flatMap { $0.scheme?.lowercased() == "https" ? nil : run.range } }
        for range in other { found[range].link = nil }
        // A picture without words leaves a sign in its place.
        let bare = found.runs.compactMap { run in run.imageURL != nil && found[run.range].characters.allSatisfy { $0 == "\u{FFFC}" } ? run.range : nil }
        for range in bare.reversed() { found.removeSubrange(range) }
        return found
    }
    /// The blocks of the notes that were shown last. The window is drawn again and again as a download goes on, and
    /// the notes stay the same.
    @MainActor private static var last: (notes: String, page: URL?, blocks: [Block])?
    @MainActor static func shown(_ notes: String, page: URL? = nil) -> [Block] {
        if let last, last.notes == notes, last.page == page { return last.blocks }
        let made = blocks(notes, page: page)
        last = (notes, page, made)
        return made
    }
    private static func heading(_ line: String) -> String? {
        let marks = line.prefix { $0 == "#" }
        guard (1 ... 6).contains(marks.count), line.dropFirst(marks.count).first == " " else { return nil }
        return line.dropFirst(marks.count + 1).trimmingCharacters(in: .whitespaces)
    }
    /// A list item: its text, and for "1. " and the like, its number as written.
    private static func item(_ line: String) -> (number: String?, text: String)? {
        for mark in ["- ", "* ", "+ "] where line.hasPrefix(mark) { return (nil, String(line.dropFirst(2))) }
        let digits = line.prefix { $0.isASCII && $0.isNumber }
        if !digits.isEmpty, digits.count <= 3, line.dropFirst(digits.count).hasPrefix(". ") {
            return (digits + ".", String(line.dropFirst(digits.count + 2)))
        }
        return nil
    }
}

/// The notes in a scroll view of their own, as a text that can be selected.
struct ReleaseNotesView: View {
    let notes: String
    var page: URL?

    var body: some View {
        let blocks = ReleaseNotes.shown(notes, page: page)
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if blocks.isEmpty { Text("This release has no notes.").foregroundStyle(.secondary) }
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    switch block {
                    case .heading(let text): Text(text).font(.headline).padding(.top, 4)
                    case .bullet(let text):
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("•").foregroundStyle(.secondary).accessibilityHidden(true)
                            Text(text)
                        }
                    case .numbered(let number, let text):
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(number).foregroundStyle(.secondary).monospacedDigit()
                            Text(text)
                        }
                    case .paragraph(let text): Text(text)
                    }
                }
            }
            .font(.callout)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .frame(height: UpdateView.notesHeight)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.separator))
        .accessibilityLabel("Release Notes")
    }
}

/// The Software Update window: what the last look at GitHub found, with what can be done about it. A new version has a head with its
/// name and Aster, under it what is new in rows that open, and Install and Relaunch.
struct UpdateView: View {
    static let width: CGFloat = 560
    static let notesHeight: CGFloat = 230
    /// The most room for the rows: with it the window is about as high as it is wide. More of them scroll.
    static let rowsHeight: CGFloat = 308
    let updates: SoftwareUpdate
    /// Whether Aster is shown, and whether it may move, as Settings › Appearance says.
    var aster: @MainActor () -> (shown: Bool, moves: Bool) = { (true, true) }
    /// The rows that are open at first: none, but in a picture of the window.
    var open: Set<Int> = []
    /// Whether a row has the keyboard's ring. Return is that row's then, and installs nothing.
    @State var ringed = false

    var body: some View {
        if case .available(let release) = updates.phase { available(release) } else { plain }
    }

    private var plain: some View {
        HStack(alignment: .top, spacing: 18) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().interpolation(.high)
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 14) {
                switch updates.phase {
                case .available, .idle, .checking: checking
                case .current: current
                case .failed(let text): failed(text)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 20)
        .frame(width: Self.width)
    }

    private func heading(_ title: String, _ line: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(line).font(.callout).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func available(_ release: UpdateRelease) -> some View {
        let aster = aster(), line = "A new version is out. You have \(AppVersion.words(updates.running))."
        return VStack(spacing: 0) {
            UpdateHead(version: release.version, aster: aster.shown, moves: aster.moves)
            VStack(alignment: .leading, spacing: 0) {
                Text(updates.releaseSkipped ? line + " You skipped this version. Choose Later to be reminded of it again." : line)
                    .foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
                if let rows = ReleaseRows.shown(release.notes, page: release.page) {
                    ReleaseRowsView(notes: rows, most: Self.rowsHeight, ringed: $ringed, open: open).id(release.version).padding(.top, 8).padding(.bottom, 16)
                } else {
                    ReleaseNotesView(notes: release.notes, page: release.page).padding(.vertical, 14)
                }
                if let too = release.alsoNew {
                    Text(too).font(.callout).foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 16)
                }
                VStack(alignment: .leading, spacing: 14) { ways(release) }
            }
            .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 20)
        }
        .frame(width: Self.width)
    }

    /// What can be done about it: the buttons, or how far it is.
    @ViewBuilder private func ways(_ release: UpdateRelease) -> some View {
        if !updates.place.installable {
            Label(updates.place.reason, systemImage: "info.circle")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if updates.progress.busy {
            progress
        } else {
            if case .failed(let text) = updates.progress {
                Label(text, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(ChatInk.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button("Skip This Version") { updates.skip() }
                Spacer(minLength: 12)
                Button("Later") { updates.later() }
                    .keyboardShortcut(.cancelAction)
                if updates.place.installable {
                    Button("Install and Relaunch") { updates.install() }
                        .keyboardShortcut(ringed ? nil : .defaultAction)
                        .help("Downloads \(appName) \(AppVersion.words(release.version)), checks that its developer signed it, and puts it in place of this one. \(appName) quits and opens again.")
                } else {
                    Button("Download") { updates.download() }
                        .keyboardShortcut(ringed ? nil : .defaultAction)
                        .help("Opens the release's page on GitHub.")
                }
            }
        }
    }

    /// The download and the checks, with a bar that fills where the size is known.
    private var progress: some View {
        VStack(alignment: .leading, spacing: 8) {
            if case .downloading(let received, let total?) = updates.progress, total > 0 {
                ProgressView(value: Double(min(received, total)), total: Double(total))
            } else {
                ProgressView().progressViewStyle(.linear)
            }
            HStack(spacing: 10) {
                Text(updates.progressLine).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                Spacer(minLength: 12)
                if updates.progress != .relaunching {
                    Button("Cancel") { updates.cancel() }.keyboardShortcut(.cancelAction)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var checking: some View {
        heading("Checking for updates…", "\(appName) asks GitHub whether a newer version is out.")
        ProgressView().progressViewStyle(.linear)
        HStack {
            Spacer()
            Button("Cancel") { updates.later() }.keyboardShortcut(.cancelAction)
        }
    }

    @ViewBuilder private var current: some View {
        heading("\(appName) is up to date", "Version \(AppVersion.words(updates.running)) is the newest version.")
        HStack {
            Spacer()
            Button("OK") { updates.later() }.keyboardShortcut(.defaultAction)
        }
    }

    @ViewBuilder private func failed(_ text: String) -> some View {
        heading("Could not check for updates", text)
        HStack(spacing: 10) {
            Spacer()
            Button("Try Again") { Task { await updates.check(manual: true) } }
            Button("OK") { updates.later() }.keyboardShortcut(.defaultAction)
        }
    }
}

/// The head of a new version: Shellstar's mark, its name and the version, and Aster on the line under them. The app draws all of it,
/// and asks no server for a picture.
struct UpdateHead: View {
    static let height: CGFloat = 148
    static let edge: CGFloat = 24
    let version: String
    var aster = true, moves = true
    @Environment(\.colorScheme) private var look

    var body: some View {
        let scene = AsterScene.greeting(version)
        ZStack(alignment: .bottomTrailing) {
            HStack(spacing: 11) {
                ShellstarMarkShape().frame(width: ShellstarMark.width(height: 25), height: 25).accessibilityHidden(true)
                Text("\(appName) \(AppVersion.words(version))")
                    .font(.system(size: 40, weight: .bold)).tracking(-1.4)
                    // A beta's number is longer, and goes smaller before it goes under Aster.
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .accessibilityAddTraits(.isHeader)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // It may stand over the small ones, whose heads are lower than its foot, and ends before the star.
            .padding(.leading, Self.edge).padding(.trailing, aster ? AsterGreeting.room(scene) - AsterGreeting.before + 8 + Self.edge : Self.edge)
            .foregroundStyle(look == .dark ? Color(white: 0.97) : Color(white: 0.09))
            .frame(height: 48).padding(.bottom, 42)
            if aster { AsterGreetingFigure(scene: scene, moves: moves).padding(.trailing, Self.edge).accessibilityHidden(true) }
        }
        .frame(width: UpdateView.width, height: Self.height, alignment: .bottomTrailing)
        .background(look == .dark ? Color.black : .white)
        .overlay(alignment: .bottom) { Rectangle().fill(ChatColumn.line).frame(height: 0.5) }
        // The window has no title bar of its own there: it is moved by its head.
        .contentShape(Rectangle())
        .gesture(WindowDragGesture())
        .allowsWindowActivationEvents(true)
    }
}

/// The mark as a shape, as high as its room.
struct ShellstarMarkShape: Shape {
    nonisolated func path(in rect: CGRect) -> Path {
        let high = Double(rect.height)
        return Path(ShellstarMark.path(ShellstarMark.shapes(height: high, left: Double(rect.minX), middle: Double(rect.midY)), radius: ShellstarMark.corner * high))
    }
}

/// The trailing end of Settings' Latest Version row: Check Now, or the update that was found.
struct UpdateCheckControl: View {
    let updates: SoftwareUpdate

    var body: some View {
        HStack(spacing: 8) {
            if updates.phase == .checking { ProgressView().controlSize(.small).accessibilityLabel("Checking") }
            if updates.release != nil {
                Button("Show Update…") { updates.show() }
            } else {
                Button("Check Now") { Task { await updates.check(manual: true) } }
                    .disabled(updates.phase == .checking || updates.progress.busy)
            }
        }
    }
}

@MainActor
enum UpdateWindow {
    static let title = "Software Update"

    /// A small window of its own, as tall as what it says. It never takes a full screen, and closing it is Later.
    static func make(updates: SoftwareUpdate, aster: @escaping @MainActor () -> (shown: Bool, moves: Bool) = { (true, true) }, delegate: NSWindowDelegate?) -> NSWindow {
        let controller = NSHostingController(rootView: UpdateView(updates: updates, aster: aster))
        controller.sizingOptions = .preferredContentSize
        // The head goes to the window's top edge, under its buttons.
        controller.safeAreaRegions = []
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable]
        window.title = title
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenNone)
        window.delegate = delegate
        follow(updates, window)
        window.center()
        return window
    }

    /// The title bar goes by what the window says: a new version's head takes its place, and else it is as any window's.
    private static func follow(_ updates: SoftwareUpdate, _ window: NSWindow) {
        let headed = withObservationTracking { if case .available = updates.phase { true } else { false } } onChange: { [weak updates, weak window] in
            Task { @MainActor in if let updates, let window { follow(updates, window) } }
        }
        dress(window, headed: headed)
    }
    private static func dress(_ window: NSWindow, headed: Bool) {
        guard window.styleMask.contains(.fullSizeContentView) != headed else { return }
        let top = CGPoint(x: window.frame.minX, y: window.frame.maxY)
        if headed { window.styleMask.insert(.fullSizeContentView) } else { window.styleMask.remove(.fullSizeContentView) }
        window.titlebarAppearsTransparent = headed
        window.titleVisibility = headed ? .hidden : .visible
        // The content sets the window's height, and it grows and shrinks at its foot.
        window.setFrameTopLeftPoint(top)
    }
}

/// Hears the update window close, by its close button or ⌘W, which is Later.
@MainActor
final class UpdateWindowCloser: NSObject, NSWindowDelegate {
    private let updates: SoftwareUpdate
    init(updates: SoftwareUpdate) { self.updates = updates }
    func windowWillClose(_ notification: Notification) { updates.closed() }
}
