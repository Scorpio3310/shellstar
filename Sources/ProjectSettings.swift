import SwiftUI

// What a project gives each of its chats, and one sets once: Keep to This Folder, Network, Instructions, Check After Each Turn
// and Launch Options. Each has its place in the tray under the field of the project's page (ProjectTray.swift), which says in
// words what is set.

/// What the tray says of one of them.
struct ProjectSetting: Equatable, Identifiable {
    enum Kind: String, Equatable { case fence, network, instructions, check, options }
    /// How a check went the last time, which stands in its sign's place.
    enum Sign: Equatable { case running, passed, failed }
    var kind: Kind
    /// What the setting is called: over its popover or in its window, and by VoiceOver.
    var title: String
    var symbol: String
    var sign: Sign?
    /// What is so, in the tray's words.
    var text: String
    /// The same where there is less room.
    var short: String?
    /// Something is set: in the page's ink. What is off is quiet.
    var set = false
    /// What stands in the way, or what else there is to know.
    var note: String?
    /// It doesn't hold, or it failed: in orange.
    var warns = false
    var help = ""
    var id: Kind { kind }

    /// The tooltip: what there is to know first, and then what it is. The help of the instructions says itself whom they miss.
    var tip: String { kind == .instructions ? help : Self.sentences([note, help]) }
    /// VoiceOver says a note after the words, as it can't point at a tooltip.
    var value: String { Self.sentences([text, note]) }
    static func sentences(_ parts: [String?]) -> String {
        let parts = parts.compactMap { $0 }.filter { !$0.isEmpty }
        return parts.enumerated().map { $0.offset < parts.count - 1 && !".?!".contains($0.element.last ?? ".") ? $0.element + "." : $0.element }.joined(separator: " ")
    }

    /// For the selected project, in the tray's order: what a chat can reach, and then what it works with. The chats without a
    /// project have no folder of the person's for instructions and a check to be about.
    @MainActor static func all(_ state: PickerState) -> [ProjectSetting] {
        let path = state.path, loose = LooseChats.is(path), terminal = state.chatPlace == .terminal
        let fence = fence(name: state.harness.name, availability: Fence.availability(state.tool), setting: state.fence(for: path), terminal: terminal)
        if loose { return [fence, options(state.optionsText, name: state.harness.name)] }
        let known = state.networks.of(path)
        return [fence, network(known.network, doubted: known.doubted, blocked: known.network.blocked ?? state.network.newChat.blocked, terminal: terminal),
                instructions(state.instructions.summary(path), tool: state.tool), check(state.check(for: path), word: state.checkWord), options(state.optionsText, name: state.harness.name)]
    }

    private static let inTerminal = "Chats that open in Terminal can’t be kept to a folder"
    /// `name`: the harness's. `terminal`: new chats open in Terminal.
    static func fence(name: String, availability: Fence.Availability, setting: Fence.Setting, terminal: Bool = false) -> ProjectSetting {
        var row = ProjectSetting(kind: .fence, title: "Keep to This Folder", symbol: setting.on ? Fence.lockSymbol : Fence.lockSymbol + ".open",
                                 text: setting.choice == .off ? "Files anywhere" : setting.choice == .keep ? "This folder only" : "This folder only, doesn’t ask", set: setting.on,
                                 help: setting.on ? "Chats change files only in this folder and in temporary folders" : "Chats can read and change whatever you can")
        switch availability {
        case .gateway(let why), .pending(let why):
            // A lock would say what isn't so. With the project's yes no chat of this harness starts here: that is in the way.
            (row.symbol, row.text, row.set, row.help) = (Fence.lockSymbol + ".open", "Folder can’t be kept", false, why)
            if setting.on { (row.note, row.warns) = (terminal ? inTerminal : "\(name) starts no chat here while Keep to This Folder is on", true) }
        case .firstStart(let what): if setting.on { (row.note, row.warns) = (what, true) }
        case .available: if setting.on, terminal { (row.note, row.warns) = (inTerminal, true) }
        }
        return row
    }
    /// `blocked`: new chats start with Block Internet, by the project's word or by Settings'.
    @MainActor static func network(_ network: ProjectNetwork, doubted: Bool = false, blocked: Bool, terminal: Bool = false) -> ProjectSetting {
        let off = network.off.sorted(), stands = network.list.map { SiteStand($0, always: true, keeping: .kept) }
        var row = ProjectSetting(kind: .network, title: "Network", symbol: "arrow.up.arrow.down.circle",
                                 text: blocked ? "Internet blocked" : off.isEmpty ? "Internet allowed" : off.count == 1 ? "1 site blocked" : "\(off.count) sites blocked", set: blocked || !off.isEmpty,
                                 help: blocked || off.isEmpty ? NetworkWords.project(blocked: blocked, lan: network.lan == true, allowed: stands.count(where: \.allowed), shares: stands.contains(where: \.shares))
                                     : "New chats can’t reach " + InstructionsRow.list(off.count > 3 ? off.prefix(2) + ["\(off.count - 2) more"] : off))
        if doubted { (row.note, row.warns) = (NetworkWords.doubt.title, true) }
        else if terminal, blocked || !off.isEmpty { (row.note, row.warns) = ("Chats that open in Terminal can’t be kept off the internet or a site", true) }
        return row
    }
    /// Nil before the folder was read: then nothing is said of what is in it. `tool`: the project's harness. It is orange only where
    /// that one doesn't get them: a CLAUDE.md alone always misses some other, and nothing is wrong for who works with Claude Code.
    static func instructions(_ summary: InstructionsEditor.Summary?, tool: String = Harness.standard) -> ProjectSetting {
        var row = ProjectSetting(kind: .instructions, title: "Instructions", symbol: "doc.text", text: "Instructions")
        guard let summary else { return row }
        let line = InstructionsRow.line(summary), count = lines(summary)
        row.text = count > 0 ? (count == 1 ? "1 line" : "\(count) lines") + " of instructions" : summary.files.aboveOnly ? "Instructions from above" : "No instructions"
        row.short = count > 0 ? (count == 1 ? "1 line" : "\(count) lines") : nil
        row.set = count > 0 || summary.files.aboveOnly
        row.warns = ProjectInstructions.reading(tool, summary.files, readsClaude: summary.readsClaude).state == .misses
        if row.warns { row.note = line.note }
        row.help = line.empty ? line.help : sentences([line.text, line.help])
        return row
    }
    /// How many lines a chat is given: the project's and the person's own. A CLAUDE.md that only names AGENTS.md, or is that same
    /// file by a link, adds none.
    static func lines(_ summary: InstructionsEditor.Summary) -> Int {
        let files = summary.files, claude = files.agents == nil ? files.claudeText : files.claudeText == files.agentsText ? "" : files.claudeText.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { line in let word = line.trimmingCharacters(in: .whitespaces); return !(word.hasPrefix("@") && word.hasSuffix("AGENTS.md")) }.joined(separator: "\n")
        return [files.agentsText, claude, summary.personal].map(ProjectInstructions.lines).reduce(0, +)
    }
    /// Off is a check that was removed. `word`: how it went the last time, until a file changes again.
    static func check(_ check: ProjectCheck?, word: ProjectCheckWord? = nil) -> ProjectSetting {
        let runs = check?.on == true
        var row = ProjectSetting(kind: .check, title: CheckSheet.title, symbol: "checkmark.seal", text: check.map { $0.on ? $0.command : "Check off" } ?? "No check", set: runs,
                                 note: runs && check.map { $0.tries > 0 } == true ? "Sends failures back by itself" : nil,
                                 help: runs ? "Runs this command after each turn that changed files" : "A command, such as npm test, that says after each turn whether the project still works")
        if runs, let word {
            row.text = word.text
            (row.sign, row.warns) = switch word.state { case .running: (.running, false); case .passed: (.passed, false); case .failed: (.failed, true) }
        }
        return row
    }
    /// `name`: the harness's, whose options they are.
    static func options(_ text: String, name: String) -> ProjectSetting {
        let count = options(text)
        return ProjectSetting(kind: .options, title: "Launch Options", symbol: "slider.horizontal.3", text: count == 0 ? "No launch options" : count == 1 ? "1 launch option" : "\(count) launch options",
                              short: count == 0 ? "No options" : count == 1 ? "1 option" : "\(count) options", set: count > 0,
                              help: count == 0 ? "Extra arguments for \(name) in this project, such as a permission mode" : "\(name) starts in this project with: \(text)")
    }
    /// How many options a line has: its words that begin with a dash, or all of them where none does.
    static func options(_ text: String) -> Int {
        let words = (try? LaunchOptions.words(text)) ?? text.split(separator: " ").map(String.init), named = words.count { $0.hasPrefix("-") && $0 != "-" && $0 != "--" }
        return named > 0 ? named : words.count
    }
}

extension InstructionFiles {
    /// None in the folder itself, and some in one above it in the same repository.
    var aboveOnly: Bool { !empty && agents == nil && claude == nil }
}
