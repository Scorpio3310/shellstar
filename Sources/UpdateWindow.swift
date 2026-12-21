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

    static func blocks(_ text: String) -> [Block] {
        var text = text
        let cut = text.count > most
        if cut {
            text = String(text.prefix(most))
            if let end = text.lastIndex(of: "\n") { text = String(text[..<end]) }
        }
        var blocks: [Block] = [], lines: [String] = []
        var kind: (String) -> Block = { .paragraph(inline($0)) }
        func finish() {
            if !lines.isEmpty { blocks.append(kind(lines.joined(separator: " "))) }
            lines = []
        }
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("```") || line.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" }) && line.count >= 3 {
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
        if cut { blocks.append(.paragraph(AttributedString(rest))) }
        return blocks
    }
    /// One line's bold, italics, code and links. A line that is not Markdown is its own text. Only a link to a web
    /// page over https stays a link: one to a file, a share, a setting or a script is plain text, as it is not
    /// something a release's notes have reason to open.
    static func inline(_ text: String) -> AttributedString {
        var found = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        let other = found.runs.compactMap { run in run.link.flatMap { $0.scheme?.lowercased() == "https" ? nil : run.range } }
        for range in other { found[range].link = nil }
        return found
    }
    /// The blocks of the notes that were shown last. The window is drawn again and again as a download goes on, and
    /// the notes stay the same.
    @MainActor private static var last: (notes: String, blocks: [Block])?
    @MainActor static func shown(_ notes: String) -> [Block] {
        if let last, last.notes == notes { return last.blocks }
        let made = blocks(notes)
        last = (notes, made)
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

/// The notes in a scroll view of their own, as a text that can be selected. Only what is scrolled to is laid out.
struct ReleaseNotesView: View {
    let notes: String

    var body: some View {
        let blocks = ReleaseNotes.shown(notes)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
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

/// The Software Update window: what the last look at GitHub found, with what can be done about it. A new version
/// shows the app's icon, what is new, and Install and Relaunch, as macOS's own updates do.
struct UpdateView: View {
    static let width: CGFloat = 560
    static let notesHeight: CGFloat = 230
    let updates: SoftwareUpdate

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().interpolation(.high)
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 14) {
                switch updates.phase {
                case .available(let release): available(release)
                case .idle, .checking: checking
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

    @ViewBuilder private func available(_ release: UpdateRelease) -> some View {
        let line = "\(appName) \(AppVersion.words(release.version)) is out — you have \(AppVersion.words(updates.running))."
        heading("A new version of \(appName) is available",
                updates.releaseSkipped ? line + " You skipped this version. Choose Later to be reminded of it again." : line)
        VStack(alignment: .leading, spacing: 6) {
            Text("Release Notes").font(.callout.weight(.semibold))
            ReleaseNotesView(notes: release.notes)
        }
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
                        .keyboardShortcut(.defaultAction)
                        .help("Downloads \(appName) \(AppVersion.words(release.version)), checks that its developer signed it, and puts it in place of this one. \(appName) quits and opens again.")
                } else {
                    Button("Download") { updates.download() }
                        .keyboardShortcut(.defaultAction)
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
    static func make(updates: SoftwareUpdate, delegate: NSWindowDelegate?) -> NSWindow {
        let controller = NSHostingController(rootView: UpdateView(updates: updates))
        controller.sizingOptions = .preferredContentSize
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable]
        window.title = title
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenNone)
        window.delegate = delegate
        window.center()
        return window
    }
}

/// Hears the update window close, by its close button or ⌘W, which is Later.
@MainActor
final class UpdateWindowCloser: NSObject, NSWindowDelegate {
    private let updates: SoftwareUpdate
    init(updates: SoftwareUpdate) { self.updates = updates }
    func windowWillClose(_ notification: Notification) { updates.closed() }
}
