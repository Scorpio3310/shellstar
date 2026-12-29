import AppKit

/// What the project page says of a project's instructions, and the Instructions sheet's drafts. The folder's own
/// AGENTS.md is written by Save and by nothing else; CLAUDE.md only when the person chose to move it to AGENTS.md.
@MainActor @Observable
final class InstructionsEditor {
    /// Which instructions the sheet shows.
    enum Scope: Hashable { case project, personal }
    /// For a folder with CLAUDE.md and no AGENTS.md: what becomes of it.
    enum ClaudeChoice: Hashable {
        /// Each harness reads what it reads.
        case leave
        /// Every harness that can is given CLAUDE.md when a chat starts. No file changes.
        case everywhere
        /// Its text moves to AGENTS.md, and CLAUDE.md keeps the line that imports it.
        case move
    }
    /// One project's instructions, as the project page shows them.
    struct Summary: Equatable {
        var files: InstructionFiles
        var readsClaude = false
        var personal = ""
    }

    /// The folder the sheet is for, and the one whose instructions it is (a worktree's are its repository's).
    var path = ""
    var owner = ""
    var scope = Scope.project
    var files = InstructionFiles(folder: "")
    /// AGENTS.md as it was when the sheet opened, and whether it was there.
    var loaded = ""
    var existed = false
    var draft = ""
    var personalLoaded = ""
    var personalDraft = ""
    var readsClaude = false
    var claudeChoice = ClaudeChoice.leave {
        didSet {
            guard claudeChoice != oldValue else { return }
            // Moving shows what AGENTS.md will say: CLAUDE.md's text, which the person may change before Save.
            if claudeChoice == .move && draft.isEmpty { draft = files.claudeText }
            else if oldValue == .move && draft == files.claudeText { draft = "" }
        }
    }
    /// A file that changed on disk since the sheet opened, which Save would write over: it asks first.
    var conflict: String?
    /// What the page says of each project, by folder.
    private(set) var summaries: [String: Summary] = [:]

    func summary(_ path: String) -> Summary? { summaries[path] }
    func remember(_ path: String, _ summary: Summary) { summaries[path] = summary }

    /// What the sheet's Save would leave in the folder: what its list of harnesses is about.
    var preview: InstructionFiles {
        var result = files
        if scope == .project {
            let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty || (claudeChoice == .move && files.claudeOnly) {
                result.anyAgents = true
                result.agentsBytes = draft.utf8.count
            } else if existed {
                result.agentsBytes = draft.utf8.count
            }
        }
        return result
    }
    var previewReadsClaude: Bool { files.claudeOnly && claudeChoice == .everywhere && draft.allSatisfy(\.isWhitespace) }
    /// What the sheet says while new chats open in Terminal, if it promises something there: the words and settings the
    /// app adds as a chat starts are for the chats in its window.
    func inTerminal(_ place: ChatPlace) -> String? {
        guard place == .terminal, ProjectInstructions.harnesses.contains(where: {
            (scope == .personal ? ProjectInstructions.personal($0)
                : ProjectInstructions.reading($0, preview, readsClaude: previewReadsClaude)).state == .bridged
        }) else { return nil }
        return "New chats open in the Terminal app, and \(appName) adds these only to chats in this window. There a harness reads what it "
            + "finds in the folder by itself. Choose This Window for chats in Settings › Chats."
    }
    /// Whether Save would change anything.
    var changed: Bool {
        draft != loaded || personalDraft != personalLoaded
            || (files.claudeOnly && (claudeChoice == .move || (claudeChoice == .everywhere) != readsClaude))
    }
}

extension PickerState {
    /// What the project page shows for a project, read again from its folder and the app's choices for it.
    @discardableResult
    func refreshInstructions(_ path: String) -> InstructionsEditor.Summary? {
        guard path.hasPrefix("/") else { return nil }
        let owner = ProjectInstructions.owner(path)
        let summary = InstructionsEditor.Summary(files: InstructionFiles.scan(path), readsClaude: store.readsClaudeEverywhere(owner),
                                                 personal: store.personalInstructions(owner))
        if instructions.summary(path) != summary { instructions.remember(path, summary) }
        return summary
    }

    /// The Instructions sheet, for a project's folder or a chat's: its AGENTS.md, and the person's own.
    func showInstructions(_ folder: String? = nil, scope: InstructionsEditor.Scope = .project) {
        let target = folder ?? path
        guard target.hasPrefix("/"), let summary = refreshInstructions(target) else { return }
        let editor = instructions
        editor.path = target
        editor.owner = ProjectInstructions.owner(target)
        editor.files = summary.files
        editor.existed = summary.files.agents != nil
        editor.loaded = summary.files.agentsText
        editor.personalLoaded = summary.personal
        editor.personalDraft = summary.personal
        editor.readsClaude = summary.readsClaude
        editor.conflict = nil
        // The choice first: taking back the last sheet's Move would clear a draft that reads like this CLAUDE.md.
        editor.claudeChoice = summary.files.claudeOnly && summary.readsClaude ? .everywhere : .leave
        editor.draft = editor.loaded
        editor.scope = scope
        // A chat's project need not be the one the page shows.
        if selected == nil { touched &+= 1; screen = .instructions } else { show(.instructions) }
    }

    /// Keeps what the sheet says: AGENTS.md in the folder, the choice for CLAUDE.md, and the person's own in the app.
    /// A file that changed on disk since the sheet opened is not written over unless `replacing`.
    func saveInstructions(replacing: Bool = false) {
        let editor = instructions
        guard screen == .instructions, editor.path.hasPrefix("/") else { return }
        let folder = URL(fileURLWithPath: editor.path, isDirectory: true)
        let agents = folder.appendingPathComponent("AGENTS.md").path
        let now = InstructionFiles.scan(editor.path)
        let moving = editor.claudeChoice == .move && editor.files.claudeOnly
        var said: [String] = []
        if moving, let claude = editor.files.claude {
            // A CLAUDE.md that links to another file may be shared with other folders, which the import would break.
            if (try? fm.destinationOfSymbolicLink(atPath: claude)) != nil {
                notice = "\(ContextPanel.name(claude, in: editor.path)) is a link to another file, which other folders may share. Move its text to AGENTS.md by hand."
                return
            }
            // Both files are as the sheet read them, or nothing is written.
            guard replacing || (now.agents == nil && now.claudeText == editor.files.claudeText) else {
                editor.conflict = now.agents != nil ? "AGENTS.md" : URL(fileURLWithPath: claude).lastPathComponent
                return
            }
            do {
                try ProjectInstructions.write(editor.draft, to: agents)
                try ProjectInstructions.write(ProjectInstructions.importLine(claude, folder: editor.path), to: claude)
                said.append("Moved \(ContextPanel.name(claude, in: editor.path)) to AGENTS.md")
            } catch { notice = "Could not write AGENTS.md: \(error.localizedDescription)"; return }
        } else if editor.draft != editor.loaded {
            guard replacing || now.agentsText == editor.loaded && (now.agents != nil) == editor.existed else {
                editor.conflict = "AGENTS.md"
                return
            }
            // A sheet that found no AGENTS.md and was left empty makes none.
            if editor.existed || !editor.draft.allSatisfy(\.isWhitespace) {
                do {
                    try ProjectInstructions.write(editor.draft, to: agents)
                    said.append(editor.existed ? "Saved AGENTS.md" : "Made AGENTS.md")
                } catch { notice = "Could not write AGENTS.md: \(error.localizedDescription)"; return }
            }
        }
        editor.conflict = nil
        let owner = editor.owner, target = editor.path, personal = editor.personalDraft
        let readsClaude = !moving && editor.files.claudeOnly && editor.claudeChoice == .everywhere
            && editor.draft.allSatisfy(\.isWhitespace)
        let choiceChanged = readsClaude != editor.readsClaude, personalChanged = personal != editor.personalLoaded
        if choiceChanged && readsClaude { said.append("Every harness that can reads CLAUDE.md") }
        if personalChanged { said.append(personal.allSatisfy(\.isWhitespace) ? "Removed your instructions" : "Saved your instructions") }
        let asked = touched
        enqueue { [self] in
            do {
                if choiceChanged { try await save { try $0.assign(owner, readsClaude: readsClaude) } }
                if personalChanged { try await save { try $0.assign(owner, personal: personal) } }
            } catch {
                notice = error as? LauncherError == .locked ? LauncherError.locked.rawValue : "Could not save your instructions."
                return
            }
            refreshInstructions(target)
            // Closing the sheet clears the banner, so it says what was saved after.
            if touched == asked && screen == .instructions { show(.projects) }
            if !said.isEmpty { notice = said.joined(separator: ". ") + ". New chats get them." }
        }
    }

    /// AGENTS.md as it is on disk now, in place of the draft: the other way out of a conflict.
    func reloadInstructions() {
        let scope = instructions.scope
        showInstructions(instructions.path, scope: scope)
    }

    /// Shows the folder's AGENTS.md in Finder, or the folder when there is none yet.
    func revealInstructions() {
        let editor = instructions
        let file = editor.scope == .personal ? store.personalFile(editor.owner).path
            : URL(fileURLWithPath: editor.path).appendingPathComponent("AGENTS.md").path
        if fm.fileExists(atPath: file) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file)]) }
        else { NSWorkspace.shared.open(URL(fileURLWithPath: editor.path, isDirectory: true)) }
    }
}
