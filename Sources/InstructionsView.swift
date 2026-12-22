import SwiftUI
import AppKit

/// The symbol for what a harness makes of a project's instructions: reads them, is given them by the app, misses them,
/// cannot have them.
struct InstructionGlyph: View {
    let state: InstructionState
    var size: CGFloat = 12
    var body: some View {
        Group {
            switch state {
            case .reads: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .bridged: Image(systemName: "link.circle.fill").foregroundStyle(Color.accentColor)
            case .misses: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            case .cannot: Image(systemName: "minus.circle").foregroundStyle(.tertiary)
            case .none: Image(systemName: "circle").foregroundStyle(.tertiary)
            }
        }
        .font(.system(size: size))
        .accessibilityHidden(true)
    }
}

/// The project page's row, under Launch Options: which file the harnesses read, how long it is, a sign when some of
/// them miss it, and Edit…, which opens the sheet.
struct InstructionsRow: View {
    let state: PickerState

    /// What the row says, with the sign before it and the help over it.
    struct Line: Equatable {
        var text: String
        var sign: InstructionState?
        var help: String
        var empty: Bool
        /// A line under the row's title, for a sign: who misses the instructions, or who is given them.
        var note: String?
    }

    static func line(_ summary: InstructionsEditor.Summary) -> Line {
        let files = summary.files
        let personal = ProjectInstructions.lines(summary.personal)
        let mine = personal == 0 ? nil : (personal == 1 ? "1 line for you" : "\(personal) lines for you")
        var text: String?, sign: InstructionState?
        var help: [String] = []
        if files.agents != nil && files.claude != nil {
            text = "AGENTS.md + CLAUDE.md"
            sign = .bridged
            help.append("Claude Code reads both files in the chats \(appName) starts, and the other harnesses read AGENTS.md")
        } else if files.agents != nil {
            text = "AGENTS.md · " + ProjectInstructions.lineCount(files.agentsText)
            help.append("AGENTS.md in this folder, which every harness reads but OpenClaw")
        } else if let claude = files.claude {
            let name = URL(fileURLWithPath: claude).lastPathComponent
            text = name + " · " + ProjectInstructions.lineCount(files.claudeText)
            help.append("\(name) in this folder")
        } else if !files.empty {
            text = "From a Folder Above"
            help.append("Instructions in a folder above this one, in the same repository")
        } else if mine == nil {
            help.append("Instructions every agent reads in this project, written once. \(appName) saves them as AGENTS.md")
        }
        var note: String?
        if sign == .bridged { note = "Claude Code reads both in the chats \(appName) starts" }
        let missing = ProjectInstructions.missing(files, readsClaude: summary.readsClaude)
        if !missing.isEmpty {
            sign = .misses
            let verb = missing.count == 1 ? " doesn't" : " don't"
            note = Self.list(missing) + verb + (files.claudeOnly ? " read CLAUDE.md" : " see all of it")
            help.append(Self.list(missing) + verb + " see what it says")
        } else if summary.readsClaude && files.claudeOnly {
            sign = .bridged
            help.append("\(appName) gives it to every harness that can")
        }
        if mine != nil { help.append("Your own instructions, kept in \(appName), go to every harness that takes them") }
        let said = [text, mine].compactMap { $0 }.joined(separator: " + ")
        return Line(text: said.isEmpty ? "None" : said, sign: sign, help: help.joined(separator: ". ") + ".", empty: said.isEmpty, note: note)
    }

    /// "Codex, Qwen Code and Goose".
    static func list(_ names: [String]) -> String {
        guard let last = names.last else { return "" }
        return names.count == 1 ? last : names.dropLast().joined(separator: ", ") + " and " + last
    }

    var body: some View {
        let summary = state.instructions.summary(state.path)
        let line = summary.map { Self.line($0) }
        LabeledContent {
            HStack(spacing: 8) {
                if let line {
                    HStack(spacing: 5) {
                        if let sign = line.sign { InstructionGlyph(state: sign, size: 12) }
                        Text(line.text).lineLimit(1).truncationMode(.middle)
                    }
                }
                Button(line?.empty ?? true ? "Add…" : "Edit…") { state.showInstructions() }
                    .controlSize(.small).padding(.vertical, -2)
                    .help("Write what every agent should know about this project, once")
            }
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Instructions")
                    if let note = line?.note {
                        Text(note).font(.subheadline).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } icon: {
                Image(systemName: "doc.text")
            }
        }
        .help(line?.help ?? "")
        // Read again when the project changes, and when the window comes back to it.
        .task(id: state.path) { state.refreshInstructions(state.path) }
    }
}

/// Every harness, and what it makes of the instructions the sheet shows.
struct InstructionsReadBy: View {
    let editor: InstructionsEditor
    /// Two columns across the sheet, with what the signs mean, where there is no editor beside it.
    var wide = false
    var body: some View {
        let tools = ProjectInstructions.harnesses
        VStack(alignment: .leading, spacing: 5) {
            if !wide {
                Text(editor.scope == .personal ? "Given To" : "Read By")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            }
            if wide {
                let half = (tools.count + 1) / 2
                HStack(alignment: .top, spacing: 16) {
                    column(Array(tools.prefix(half))).frame(maxWidth: .infinity, alignment: .leading)
                    column(Array(tools.dropFirst(half))).frame(maxWidth: .infinity, alignment: .leading)
                }
                legend.padding(.top, 6)
            } else {
                // In a window too short for the sheet, the list scrolls beside the editor.
                ScrollView(.vertical) { column(tools).frame(maxWidth: .infinity, alignment: .leading) }
                    .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(width: wide ? nil : 210, alignment: .leading)
    }

    private func column(_ tools: [String]) -> some View {
        let files = editor.preview, readsClaude = editor.previewReadsClaude
        return VStack(alignment: .leading, spacing: 5) {
            ForEach(tools, id: \.self) { tool in
                let reading = editor.scope == .personal ? ProjectInstructions.personal(tool)
                    : ProjectInstructions.reading(tool, files, readsClaude: readsClaude)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    InstructionGlyph(state: reading.state, size: 12)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(Harness.named(tool).name)
                            .foregroundStyle(reading.state == .cannot ? .tertiary : .primary)
                        // A reason only where it says more than the rest do.
                        if !reading.why.isEmpty && !(editor.scope == .personal && reading.state == .bridged) {
                            Text(reading.why).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                                .help(reading.why)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 12) {
            ForEach([(InstructionState.reads, "reads it"), (.bridged, "\(appName) adds it when the chat starts"),
                     (.misses, "does not read it"), (.cannot, "cannot")], id: \.1) { state, text in
                HStack(spacing: 4) {
                    InstructionGlyph(state: state, size: 10)
                    Text(text)
                }
            }
        }
        .font(.caption).foregroundStyle(.secondary)
    }
}

/// Where a project's instructions are written: In the Project, the folder's AGENTS.md, which git keeps and everyone on
/// the project gets; Just for Me, the person's own, which the app keeps and gives the harness when a chat starts.
struct InstructionsSheet: View {
    @Bindable var state: PickerState

    var body: some View {
        let editor = state.instructions
        let project = editor.scope == .project
        let text = project ? editor.draft : editor.personalDraft
        // Where CLAUDE.md stays as it is, what the harnesses read is its text.
        let counted = project && editor.files.claudeOnly && editor.claudeChoice != .move ? editor.files.claudeText : text
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Instructions for \(URL(fileURLWithPath: editor.path).lastPathComponent)").font(.title2.bold())
                    .lineLimit(1).truncationMode(.middle)
                Text("What every agent should know about this project. A harness reads them when a chat starts.")
                    .font(.callout).foregroundStyle(.secondary)
            }.padding([.top, .horizontal], 18)
            VStack(alignment: .leading, spacing: 10) {
                Picker("Scope", selection: Binding(get: { editor.scope }, set: { editor.scope = $0 })) {
                    Text("In the Project").tag(InstructionsEditor.Scope.project)
                    Text("Just for Me").tag(InstructionsEditor.Scope.personal)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Text(caption(editor))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let note = editor.inTerminal(state.chatPlace) { trap("Not given to chats in Terminal", note) }
                if project && editor.files.claudeOnly { claudeChoice(editor) }
                if project, let file = editor.files.override { trap("AGENTS.override.md is here too", ContextPanel.name(file, in: editor.path)
                    + " is what Codex, Pi and Hermes Agent read in place of AGENTS.md.") }
                if project, let file = editor.files.hermes { trap("Hermes Agent reads \(URL(fileURLWithPath: file).lastPathComponent)",
                    "While it is there, Hermes Agent reads none of the other files.") }
                if project, editor.preview.agentsBytes > ProjectInstructions.codexLimit {
                    trap("Longer than Codex reads", "Codex reads the first 32 KB of a project's instructions and leaves out the rest.")
                }
                if let file = editor.conflict { conflict(file) }
                // A folder with CLAUDE.md alone has nothing to edit until its text moves to AGENTS.md.
                if project && editor.files.claudeOnly && editor.claudeChoice != .move {
                    InstructionsReadBy(editor: editor, wide: true).padding(.top, 4)
                } else {
                HStack(alignment: .top, spacing: 16) {
                    PlainTextEditor(text: Binding(get: { project ? editor.draft : editor.personalDraft },
                                                  set: { if project { editor.draft = $0 } else { editor.personalDraft = $0 } }),
                                    label: project ? "AGENTS.md" : "Your own instructions")
                        .padding(6)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.separator))
                        .overlay(alignment: .topLeading) {
                            if text.isEmpty {
                                Text(project ? "What every agent should know about this project: how to build and test it, its rules."
                                     : "What you want of every agent here, such as the language to answer in.")
                                    .foregroundStyle(.tertiary).padding(.horizontal, 11).padding(.vertical, 6).allowsHitTesting(false)
                            }
                        }
                        .frame(maxHeight: .infinity)
                        .accessibilityLabel(project ? "AGENTS.md" : "Your own instructions")
                    InstructionsReadBy(editor: editor)
                }
                // As tall as the list of eleven with their reasons, and less in a short window.
                .frame(minHeight: 220, idealHeight: 390, maxHeight: 390)
                }
            }
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 16)
            Divider()
            HStack {
                Text(counted.allSatisfy(\.isWhitespace) ? "Nothing yet"
                     : "\(ProjectInstructions.lineCount(counted)) · ~\(ProjectInstructions.tokens(counted).formatted()) tokens in every chat")
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    .help("A harness reads them at the start of every chat, before anything else: with a local model, that much more to read each time.")
                Spacer()
                if project {
                    Button("Show in Finder") { state.revealInstructions() }.help("Shows AGENTS.md in Finder, or the folder while there is none")
                }
                Button("Cancel") { state.show(.projects) }.keyboardShortcut(.cancelAction)
                Button("Save") { state.saveInstructions() }.keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(!editor.changed)
            }.padding(16)
        }
        .frame(width: 660)
    }

    private func caption(_ editor: InstructionsEditor) -> String {
        if editor.scope == .personal {
            return "Kept in \(appName), never in the folder or in git. \(appName) gives them to the harness when it starts a chat here, after the project's own."
        }
        if editor.files.claudeOnly && editor.claudeChoice != .move {
            return "Nothing is written in the folder unless you choose to move CLAUDE.md to AGENTS.md and press Save."
        }
        return "Saved in \(shortened(URL(fileURLWithPath: editor.path).appendingPathComponent("AGENTS.md").path)), "
            + "so git keeps it and the whole team gets it. New chats read it."
    }

    /// The two ways out of a folder that has CLAUDE.md and no AGENTS.md, and the one that leaves it.
    private func claudeChoice(_ editor: InstructionsEditor) -> some View {
        let name = editor.files.claude.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "CLAUDE.md"
        let moved = editor.files.claude.map { ProjectInstructions.importLine($0, folder: editor.path).trimmingCharacters(in: .newlines) } ?? "@AGENTS.md"
        let missing = ProjectInstructions.missing(editor.files, readsClaude: false)
        return VStack(alignment: .leading, spacing: 6) {
            Label { Text("This folder has \(name), not AGENTS.md") } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                .font(.callout.weight(.semibold))
            if !missing.isEmpty {
                Text(InstructionsRow.list(missing) + (missing.count == 1 ? " doesn't" : " don't") + " read it.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Picker("CLAUDE.md", selection: Binding(get: { editor.claudeChoice }, set: { editor.claudeChoice = $0 })) {
                Text("Read it in every harness that can. No file changes.").tag(InstructionsEditor.ClaudeChoice.everywhere)
                Text("Move it to AGENTS.md. \(name) keeps one line, \(moved).").tag(InstructionsEditor.ClaudeChoice.move)
                Text("Leave it to the harnesses that read it.").tag(InstructionsEditor.ClaudeChoice.leave)
            }
            .pickerStyle(.radioGroup).labelsHidden().font(.callout)
            if editor.claudeChoice == .move {
                Text("Save writes AGENTS.md with the text below, and \(name) becomes the line that has Claude Code read it there.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.orange.opacity(0.28)))
    }

    private func trap(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label { Text(title) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                .font(.callout.weight(.semibold))
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func conflict(_ file: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Label { Text("\(file) changed on disk since this sheet opened.") } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            .font(.callout)
            Spacer()
            Button("Use Theirs") { state.reloadInstructions() }.controlSize(.small)
                .help("Shows \(file) as it is now, without your changes")
            Button("Replace") { state.saveInstructions(replacing: true) }.controlSize(.small)
                .help("Writes your text over \(file)")
        }
    }
}

/// A text editor that keeps what is typed as it is typed: no smart dashes or quotes, no replacements and no spelling
/// corrections, which would turn a command's `--flag` into `—flag` in a file the agents read. Monospaced, as the file is.
struct PlainTextEditor: NSViewRepresentable {
    @Binding var text: String
    var label: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        Self.plain(view)
        view.drawsBackground = false
        view.font = NSFont.monospacedSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .regular)
        view.textContainerInset = NSSize(width: 0, height: 2)
        view.string = text
        view.delegate = context.coordinator
        view.setAccessibilityLabel(label)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let view = scroll.documentView as? NSTextView else { return }
        // Only what changed elsewhere, as a file read again: the selection stays while the person types.
        if view.string != text, !view.hasMarkedText() { view.string = text }
        view.setAccessibilityLabel(label)
    }

    /// Plain text, typed as it is.
    static func plain(_ view: NSTextView) {
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        view.smartInsertDeleteEnabled = false
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            text.wrappedValue = view.string
        }
    }
}
