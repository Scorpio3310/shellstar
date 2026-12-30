import SwiftUI
import AppKit

// The window's sidebar is one list, two levels deep: the projects, each with the open chats in its folder under it, as
// Finder lists a folder's files. Pinned projects come first, then the others by when a chat was last started in them.
// A project moves only when a chat starts in it or it is opened as a new folder: a chat that changes, closes or ends
// moves nothing, so that no row jumps under the pointer. What the list shows is worked out here, so that the keys, the
// menus and the checks see the same rows as the person does. The rows themselves are drawn in SidebarView.swift.

/// A project in the sidebar and the open chats under it.
struct SidebarGroup: Identifiable {
    let project: Project
    /// Not in the list of projects: the folder of open chats that was removed from the history, or never written to it.
    /// Its row is there for its chats, and cannot be selected.
    let unlisted: Bool
    /// The open chats under it, newest first.
    let chats: [OpenChat]
    /// The chats the list shows under it: all of them, or while it is folded, those that need the person and the one shown.
    /// While searching, the ones that match.
    let shown: [OpenChat]
    /// Folded by the person, and nothing is being searched for.
    let folded: Bool
    /// The chats without a project: always first, with a symbol of their own and no pin.
    var loose: Bool { LooseChats.is(project.path) }
    var id: String { project.path }
    /// Its tasks that wait on the list Run Later, in the list's order, under its chats. Folded away with them.
    var tasks: [LaterTask] = []
    /// Nothing stands under it, so there is nothing to fold.
    var empty: Bool { chats.isEmpty && tasks.isEmpty }
    /// How many of its chats and tasks the folded row leaves out. Its row says the number.
    var hidden: Int { folded ? chats.count - shown.count + tasks.count : 0 }
    /// What goes on in the chats the folded row leaves out, as far as somebody would look for it: one at work, one that
    /// has finished unseen.
    @MainActor var hiddenMoods: [SidebarMood] {
        guard folded else { return [] }
        let kept = Set(shown.map(\.id)), moods = Set(chats.filter { !kept.contains($0.id) }.map(SidebarMood.of))
        return [.working, .done].filter(moods.contains)
    }
}

/// A row of the sidebar: a project, or an open chat under its project.
enum SidebarRow: Identifiable {
    case project(SidebarGroup)
    case chat(OpenChat, SidebarGroup)
    /// A task that waits on the list Run Later.
    case task(LaterTask, SidebarGroup)

    /// What the list's selection calls the row: a project by its path, which starts with a slash, and a chat by its id.
    var id: String {
        switch self {
        case .project(let group): group.project.path
        case .chat(let chat, _): Self.tag(chat.id)
        case .task(let task, _): Self.tag(later: task.id)
        }
    }
    static func tag(later id: LaterTask.ID) -> String { "later:" + id.uuidString }
    static func tag(_ id: OpenChat.ID) -> String { "chat:" + id.uuidString }
    var group: SidebarGroup {
        switch self {
        case .project(let group), .chat(_, let group), .task(_, let group): group
        }
    }
    var chat: OpenChat? { if case .chat(let chat, _) = self { chat } else { nil } }
    var task: LaterTask? { if case .task(let task, _) = self { task } else { nil } }
    /// A project that is not listed has no page to show.
    var selectable: Bool { chat != nil || task != nil || !group.unlisted }
}

/// The first and the last row of the sidebar in view, by their ids.
struct SidebarSpan: Equatable {
    let first: String
    let last: String
}

/// How a chat is doing, as its mark says it. The order is how much it asks of the person: the last asks the most.
enum SidebarMood: Int, Comparable {
    /// Listed again from the last run, with nothing behind it.
    case dormant
    /// Its program has ended, well or by a key the person pressed.
    case ended
    case starting
    /// Its program runs and is not at work: idle, or done and seen, or a program that says nothing about itself.
    case running
    /// Its message waits for the engine, which another chat has.
    case held
    case working
    /// Its turn has finished while nobody looked.
    case done
    /// It is at work, and may be going in circles: the same failing step again and again, or one reply for minutes.
    case stuck
    /// It waits for the person: an approval, a question, a sign-in, or a bell.
    case waiting
    /// It stopped by itself: its turn ended in an error, or its program quit with one.
    case stopped

    static func < (a: SidebarMood, b: SidebarMood) -> Bool { a.rawValue < b.rawValue }
    /// What a folded project still shows.
    var needs: Bool { self == .waiting || self == .stopped }
    /// It wants the person to do something: what the bell counts, and what has a second line that says what and for how long.
    var calls: Bool { needs || self == .stuck }
    /// No program runs in it.
    var over: Bool { self == .dormant || self == .ended }

    @MainActor static func of(_ chat: OpenChat) -> SidebarMood {
        if chat.stopped { return .stopped }
        // A turn that finished while nobody looked marks the chat as a call does. Its words are the harness's "is done".
        if chat.attention {
            if chat.call?.stuck == true { return .stuck }
            return chat.call == ChatCall.done.said(of: chat.harness.name) ? .done : .waiting
        }
        if chat.running, case .waiting = chat.activity { return .waiting }
        // The Chat view asks whether to trust the folder before its harness starts.
        if chat.conversation?.folderTrust != nil { return .waiting }
        if chat.stuck != nil { return .stuck }
        if chat.conversation?.held != nil { return .held }
        if chat.dormant { return .dormant }
        if chat.over { return .ended }
        if chat.phase == .starting { return .starting }
        return chat.activity == .working || chat.conversation?.onItsWay == true ? .working : .running
    }
}

/// What the sidebar's rows say about a chat.
enum SidebarWords {
    /// What the chat is called: its program's title for its terminal, or the conversation it went on with. Claude Code
    /// leads its title with a mark that turns while it works, and other harnesses with a dot: the row's own mark says
    /// that already.
    @MainActor static func title(_ chat: OpenChat) -> String {
        if let own = own(chat) { return own }
        if chat.mode == .update { return chat.over ? "\(chat.harness.name) update" : "Updating \(chat.harness.name)" }
        // Its first message waits for the harness to start: it is about that already.
        if let first = chat.conversation?.way?.one.asked ?? chat.conversation?.queued.first?.text, let line = OpenChat.firstLine(first) { return TerminalText.plain(line) }
        // Listed again after a quit, and its harness has no title for it: which harness it is says more than that.
        return chat.dormant ? "\(chat.harness.name) chat" : chat.mode.label
    }
    /// What the chat is called: the person's own name for it, else the one its harness gave it.
    @MainActor static func own(_ chat: OpenChat) -> String? { chat.chatMode.called?(chat) ?? given(chat) }
    /// The chat's own title, without its program's mark: nil while it has none, and the row says what kind of chat it is.
    /// What is written down of the chat goes by this one, and never by the person's name (see ChatLabels.swift).
    @MainActor static func given(_ chat: OpenChat) -> String? {
        for own in [chat.title, chat.topic] where !own.isEmpty && !OpenChat.namesOnly(chat.name, own) {
            let text = String(unmarked(own, harness: chat.tool, project: chat.name).drop(while: mark))
            if !text.isEmpty && !namesProgram(chat, text) && !untitled(text, harness: chat.tool) { return text }
        }
        return nil
    }
    /// A title without what its program leads every title with: OpenCode's terminal says "OC | " before its
    /// conversation's. Codex says "[ ! ] Action Required" before it while it asks, with the sign blinking: the row's mark
    /// says that. After it Codex says the project's name, "Create file | shop", which the row is under already.
    static func unmarked(_ title: String, harness: String, project: String = "") -> Substring {
        switch harness {
        case "opencode": return title.hasPrefix("OC | ") ? title.dropFirst(5) : Substring(title)
        case "codex":
            let text = title.prefixMatch(of: /\[ . \] Action Required(?: \| )?/).map { title[$0.range.upperBound...] } ?? Substring(title)
            return !project.isEmpty && text.hasSuffix(" | " + project) ? text.dropLast(project.count + 3) : text
        default: return Substring(title)
        }
    }
    /// The name a harness gives a conversation until it has one: OpenCode's "New session - " and the time it began.
    static func untitled(_ title: String, harness: String) -> Bool {
        harness == "opencode" && title.hasPrefix("New session - ")
    }
    /// A mark a program leads its title with: a sign, such as Claude Code's turning one, or a dot. A bracket, a quote or a
    /// slash is the conversation's own first word, as in "[think] Say hi".
    static func mark(_ character: Character) -> Bool {
        character.isWhitespace || (character.isSymbol && !character.isCurrencySymbol) || "·•‧∙⋅*".contains(character)
    }
    /// Whether a terminal's title says no more than which program runs in it, as Claude Code's "✳ Claude Code" until the
    /// first message, or a bare "codex". The row names the harness on its right already: until the conversation has a
    /// title of its own, the chat is a new one.
    @MainActor static func namesProgram(_ chat: OpenChat, _ title: String) -> Bool {
        let harness = chat.harness
        var rest = title
        if let folder = rest.range(of: chat.name), !chat.name.isEmpty { rest.removeSubrange(folder) }
        let words = rest.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        return ([harness.name, harness.short, harness.id] + harness.update.prefix(1)).contains {
            $0.caseInsensitiveCompare(words) == .orderedSame
        }
    }
    /// How it is doing, in its program's words: what it waits for, or why it stopped. The tooltip has these.
    @MainActor static func words(_ chat: OpenChat) -> String {
        switch SidebarMood.of(chat) {
        case .stopped: said((chat.attention ? chat.call : nil) ?? chat.trouble ?? chat.stop, of: chat)
        case .waiting: said((chat.attention ? chat.call : nil) ?? chat.waiting, of: chat)
        case .stuck: chat.stuck.map(StuckWords.line) ?? (chat.call?.line ?? chat.status)
        case .done: "Done"
        case .held: chat.conversation?.held?.line ?? "Running"
        case .working: "Working"
        case .running:
            chat.crowded ? OpenChat.crowdedLine : chat.activity == .done ? "Done" : chat.activity == .idle ? "Idle" : "Running"
        case .starting: "Starting"
        case .ended: chat.outcome
        case .dormant: "Not running"
        }
    }
    /// "npm test gave no answer" begins with a command, and keeps it as it is typed.
    @MainActor private static func said(_ call: ChatCall?, of chat: OpenChat) -> String {
        guard let call else { return capitalized(chat.status) }
        return call.command && call.text.isEmpty ? call.line : capitalized(call.line)
    }
    /// The second line of a chat that waits or stopped. The harness is named on the right of the row already, so
    /// "Codex stopped (exit code 1)" says "Stopped (exit code 1)" there, and "Pi is waiting for you" "Waiting for you".
    @MainActor static func line(_ chat: OpenChat) -> String {
        named(words(chat), chat.harness.name)
    }
    private static func named(_ words: String, _ harness: String) -> String {
        guard words.hasPrefix(harness + " ") else { return words }
        let rest = words.dropFirst(harness.count + 1)
        return capitalized(String(rest.hasPrefix("is ") ? rest.dropFirst(3) : rest))
    }
    /// What a row says of a chat that needs the person. A permission is put as the question it is, "Run npm test?" for
    /// "approve Bash: npm test": the row is narrow, and its bell says already that the chat asks.
    @MainActor static func ask(_ chat: OpenChat) -> String {
        guard SidebarMood.of(chat) == .waiting, let call = (chat.attention ? chat.call : nil) ?? chat.waiting,
              call.headline.hasSuffix(" asks for permission"), !call.text.isEmpty else { return stopped(chat) }
        return question(call.text, in: chat.folder)
    }
    /// Why it stopped, or what else calls for the person, in the few words a row has room for.
    @MainActor private static func stopped(_ chat: OpenChat) -> String {
        if chat.over, let conversation = chat.conversation {
            if let setup = conversation.setup { return refused(setup.title, chat.harness.name) }
            if conversation.unfollowed != nil { return "Chat view can’t follow it" }
        }
        if let call = (chat.attention ? chat.call : nil) ?? chat.trouble ?? chat.stop, call.stopped, call.headline.hasSuffix(" needs you to sign in") {
            return "Needs you to sign in"
        }
        return brief(line(chat))
    }
    /// Why its program was not started, from the title of the card that says it.
    static func refused(_ title: String, _ harness: String) -> String { brief(named(title, harness)) }
    /// The app's own sentences in fewer words that say the same, so that a row 242 points wide has them whole: its card, its
    /// tooltip and its notification keep the sentence. Anything else is as its program said it, but for a limit, whose
    /// sentence begins with the same words each time and has when it is over at its end.
    static func brief(_ line: String) -> String {
        if let short = sentences[line] { return short }
        if let limit = line.wholeMatch(of: /You(?:['’]ve| have) (?:hit|reached) your (.*?limit)\b(.*)/) {
            return capitalized(String(limit.1)) + limit.2.replacing(/\ \([A-Za-z_\/]+\)/, with: "").replacing(" · resets ", with: " until ").replacing(" at ", with: ", ")
        }
        // An update's row is called after its harness: "The Codex update stopped (exit code 1)".
        var words = line
        if let update = words.prefixMatch(of: /The .+ update (?=stopped|crashed|could not)/) { words = capitalized(String(words[update.range.upperBound...])) }
        for (long, short) in phrases { words = words.replacing(long, with: short) }
        return words
    }
    private static let sentences = [
        TurnError.memoryAborted: "Short of memory", TurnError.memoryExceeded: "Too long for memory",
        ChatProblem.cut.title(""): "Hit the length limit", ChatProblem.refused.title(""): "The model refused",
        ChatProblem.tooLarge("").title(""): "Context is full"]
    private static let phrases = [
        ("ould not be started (code ", "ould not start ("), ("ould not be started", "ould not start"), ("(ended by a signal)", "by a signal"),
        ("Custom Endpoint ", "Endpoint "), (" did not answer in time", " did not answer"), (" answered with an error", " had an error"),
        (" had an error (", " error ("), (" refused the request (", " refused ("), ("Your shell didn’t start the chat", "Your shell didn’t start it")]
    static func question(_ text: String, in folder: String) -> String {
        var words = capitalized(text)
        let approve = "approve "
        if text.hasPrefix(approve) {
            // The tool, and what it would do. A tool that is not known keeps its name.
            let rest = text.dropFirst(approve.count)
            guard let colon = rest.range(of: ": "), let verb = verbs[rest[..<colon.lowerBound].lowercased()] else { return words }
            var what = String(rest[colon.upperBound...])
            // A file in the project by its place there. The end of a path tells files apart, and the end is what is cut.
            let place = folder.hasSuffix("/") ? folder : folder + "/"
            switch verb {
            case "Run":
                // Claude Code goes to the project's folder first, where it is already.
                for path in [folder, "'\(folder)'", "\"\(folder)\""] where what.hasPrefix("cd \(path) && ") { what = String(what.dropFirst(path.count + 7)) }
            case "Fetch":
                if what.hasPrefix("https://") { what = String(what.dropFirst(8)) }
            default:
                // Deep in the project a file's name says more than the way to it.
                if what.hasPrefix(place) { what = String(what.dropFirst(place.count)) }
                if what.count > 18, !what.hasPrefix("/"), !what.hasPrefix("~"), !what.hasPrefix(".."), let name = what.split(separator: "/").last { what = String(name) }
            }
            guard !what.isEmpty else { return words }
            words = verb + " " + what
        }
        return words.hasSuffix("?") || words.hasSuffix("…") ? words : words + "?"
    }
    /// The harnesses' names for the tools that ask most often.
    private static let verbs: [String: String] = {
        let names = ["Run": ["bash", "shell", "sh", "powershell", "terminal", "exec", "exec_command", "execute", "execute_command",
                             "run_command", "run_shell_command", "run_terminal_cmd", "local_shell"],
                     "Edit": ["edit", "multiedit", "notebookedit", "edit_file", "apply_patch", "patch", "str_replace", "search_replace"],
                     "Write": ["write", "write_file", "create", "create_file"],
                     "Read": ["read", "read_file"],
                     "Fetch": ["webfetch", "web_fetch", "fetch"]]
        return Dictionary(uniqueKeysWithValues: names.flatMap { verb, tools in tools.map { ($0, verb) } })
    }()
    /// At the right of a chat whose message waits for the engine. Its tooltip says for which chat.
    static let inLine = "In line"
    /// "approve Bash: npm test" reads as the start of a line.
    /// A name with a capital of its own further on, such as oMLX, stays as it is written.
    static func capitalized(_ text: String) -> String {
        text.prefix { !$0.isWhitespace }.dropFirst().contains(where: \.isUppercase) ? text : text.prefix(1).uppercased() + text.dropFirst()
    }
}

/// A folder that is a linked worktree: the folder of the repository it was made from, and the branch it is on.
struct SidebarWorktree: Equatable {
    let origin: String
    let branch: String

    /// What each folder turned out to be. A worktree stays one for as long as the window runs.
    @MainActor private static var known: [String: SidebarWorktree?] = [:]

    @MainActor static func of(_ folder: String) -> SidebarWorktree? {
        if let found = known[folder] { return found }
        let found = read(folder)
        // A folder that is not there yet, or not now, is asked again: a new worktree, or a disk that comes back.
        if found != nil || fm.fileExists(atPath: folder) { known[folder] = found }
        return found
    }

    /// A linked worktree has a file named `.git`, not a folder, which names where git keeps its data in the repository's
    /// `.git/worktrees`. That names the repository's own `.git` in its `commondir`. A submodule has no `commondir`.
    ///
    /// The origin is the repository's real path. git writes real paths, /private/var where the folder was opened as
    /// /var, and Foundation's standard form of a path takes the /private off again: neither is how the list may have it.
    /// `PickerState.sidebarPlace` compares it with the real path of each project.
    static func read(_ folder: String) -> SidebarWorktree? {
        guard let (top, data) = Git.place(for: folder) else { return nil }
        var isFolder: ObjCBool = false
        guard fm.fileExists(atPath: top.appendingPathComponent(".git").path, isDirectory: &isFolder), !isFolder.boolValue,
              let common = try? String(contentsOf: data.appendingPathComponent("commondir"), encoding: .utf8),
              let line = common.split(whereSeparator: \.isNewline).first else { return nil }
        let shared = URL(fileURLWithPath: String(line), relativeTo: data).standardizedFileURL
        guard shared.lastPathComponent == ".git", let head = Git.repository(folder) else { return nil }
        // A project in a subfolder of its repository is the same subfolder of the worktree.
        let here = real(folder), root = real(top.path)
        let inner = here.hasPrefix(root + "/") ? String(here.dropFirst(root.count)) : ""
        let origin = real(shared.deletingLastPathComponent().path) + inner
        return origin == here ? nil : SidebarWorktree(origin: origin, branch: head.branch)
    }

    /// The real paths of folders, as far as they have been asked for. A folder's links do not change while the window runs.
    @MainActor private static var reals: [String: String] = [:]
    /// The path with every link in it followed. A folder that is not there is its own path.
    @MainActor static func realPath(_ path: String) -> String {
        if let known = reals[path] { return known }
        let found = real(path)
        if fm.fileExists(atPath: path) { reals[path] = found }
        return found
    }
    static func real(_ path: String) -> String {
        guard let pointer = realpath(path, nil) else { return path }
        defer { free(pointer) }
        return String(cString: pointer)
    }
}

extension PickerState {
    /// How many projects without open chats the list shows besides the pinned ones. The others are found by searching,
    /// and in File › Open Recent.
    static let idleProjects = 5

    /// Where a folder's chats are listed: under the repository a linked worktree was made from, when that is listed,
    /// else under the folder itself. A worktree that was pinned is a project of its own.
    func sidebarPlace(of folder: String) -> String {
        // Asked for every project whenever the list is drawn: what is no worktree is known without going through them.
        guard let origin = SidebarWorktree.of(folder)?.origin, !projects.contains(where: { $0.path == folder && $0.pinned }) else { return folder }
        if projects.contains(where: { $0.path == origin }) { return origin }
        // The repository may be listed by a path with a link in it, as /var is one to /private/var.
        return projects.first { SidebarWorktree.realPath($0.path) == origin }?.path ?? folder
    }

    /// Every remembered folder, the pinned ones too, newest first: by when a chat last started in it.
    var recentFolders: [Project] { ranked(projects) }

    /// The projects in the order of `placed`: one it does not know yet comes first, in the order given.
    private func ranked(_ items: [Project]) -> [Project] {
        let rank = Dictionary(placed.enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        return items.enumerated().sorted { a, b in
            switch (rank[a.element.path], rank[b.element.path]) {
            case (nil, nil): a.offset < b.offset
            case (nil, _): true
            case (_, nil): false
            case let (x?, y?): x < y
            }
        }.map(\.element)
    }

    /// The sidebar's projects in their order, each with its chats, as the list shows them now.
    var sidebar: [SidebarGroup] {
        let query = filter, shownID = terminals.shownID
        // The chats without a project have their row before there are any. A search finds it once there are, or while its page shows.
        let made = projects.contains { LooseChats.is($0.path) }
        let projects = made || !query.isEmpty && !unmade ? projects : [Project(path: LooseChats.folder)] + projects
        let listed = Set(projects.map(\.path))
        // The chats under each place, newest first, and the places of chats whose folder is not listed.
        var under: [String: [OpenChat]] = [:], unlisted: [Project] = []
        for chat in terminals.chats.reversed() {
            let place = sidebarPlace(of: chat.folder)
            if !listed.contains(place) && under[place] == nil { unlisted.append(Project(path: place)) }
            under[place, default: []].append(chat)
        }
        var later: [String: [LaterTask]] = [:]
        for task in self.later.list.waiting {
            let place = sidebarPlace(of: task.folder)
            if !listed.contains(place) && under[place] == nil && later[place] == nil { unlisted.append(Project(path: place)) }
            later[place, default: []].append(task)
        }
        // The chats without a project first, above the pinned projects.
        let loose = (projects + unlisted).filter { LooseChats.is($0.path) }, first = Set(loose.map(\.path))
        let order = loose + projects.filter { $0.pinned && !first.contains($0.path) }
            + ranked((projects.filter { !$0.pinned } + unlisted).filter { !first.contains($0.path) })
        let unlistedPaths = Set(unlisted.map(\.path))
        // The project page that is shown. A project stays in the list while it is selected, whatever else would leave it out.
        let selectedPath = shownID == nil ? path : nil
        func found(_ project: Project) -> Bool {
            project.name.localizedCaseInsensitiveContains(query) || shortened(project.path).localizedCaseInsensitiveContains(query)
        }
        func found(_ chat: OpenChat) -> Bool {
            [SidebarWords.title(chat), SidebarWorktree.of(chat.folder)?.branch ?? ""].contains { $0.localizedCaseInsensitiveContains(query) }
        }
        var groups: [SidebarGroup] = [], idle = 0
        for project in order {
            let chats = under[project.path] ?? [], tasks = later[project.path] ?? [], isUnlisted = unlistedPaths.contains(project.path)
            // A linked worktree's chats are under its repository, and so its own folder is not listed beside it, also while
            // it is selected, before a chat has started in it: the repository's row is selected for it then.
            let worktree = !isUnlisted && sidebarPlace(of: project.path) != project.path
            if !query.isEmpty {
                // A search lists a project that it finds by its name or path with all its chats, and the chats it finds by
                // their title or branch under their project. A worktree's folder is found as well.
                if found(project) { groups.append(SidebarGroup(project: project, unlisted: isUnlisted, chats: chats, shown: chats, folded: false, tasks: tasks)) }
                else if case let matched = chats.filter(found), case let named = tasks.filter({ $0.name.localizedCaseInsensitiveContains(query) }), !matched.isEmpty || !named.isEmpty {
                    groups.append(SidebarGroup(project: project, unlisted: isUnlisted, chats: chats, shown: matched, folded: false, tasks: named))
                }
                continue
            }
            // Pinned projects are always there, and so is one whose chats were closed in this window: it keeps its place.
            // Of the others without chats, the newest few. The one selected counts among them, so that selecting
            // another row never brings one in or takes one out.
            if worktree && chats.isEmpty && tasks.isEmpty { continue }
            if chats.isEmpty && tasks.isEmpty && !project.pinned && !stays.contains(project.path) && !first.contains(project.path) {
                idle += 1
                if idle > Self.idleProjects && project.path != selectedPath { continue }
            }
            let isFolded = !(chats.isEmpty && tasks.isEmpty) && folded.contains(project.path)
            let shown = isFolded ? chats.filter { SidebarMood.of($0).calls || $0.id == shownID } : chats
            groups.append(SidebarGroup(project: project, unlisted: isUnlisted, chats: chats, shown: shown, folded: isFolded, tasks: tasks))
        }
        return groups
    }

    /// Whether a chat's row names its harness: only when it isn't the one its project uses, which the project's page says.
    /// A folder that is not listed has no page.
    func namesHarness(_ chat: OpenChat, in group: SidebarGroup) -> Bool {
        group.unlisted || chat.tool != harness(in: group.project.path).id
    }

    /// The rows of the list, top to bottom.
    var sidebarRows: [SidebarRow] { Self.rows(of: sidebar) }
    static func rows(of groups: [SidebarGroup]) -> [SidebarRow] {
        groups.flatMap { group in [SidebarRow.project(group)] + group.shown.map { SidebarRow.chat($0, group) } + (group.folded ? [] : group.tasks.map { SidebarRow.task($0, group) }) }
    }
    /// What the list has selected: the chat that is shown, else the project. A linked worktree's folder has no row of
    /// its own outside a search, as its chats are under its repository: the repository's row is selected for it.
    var sidebarSelection: String? {
        if let shown = terminals.shownID { return SidebarRow.tag(shown) }
        if let task = laterTask { return SidebarRow.tag(later: task.id) }
        guard !path.isEmpty else { return nil }
        return filter.isEmpty ? sidebarPlace(of: path) : path
    }

    // MARK: The order

    /// The list's order for projects it has not placed yet: first those the history has, newest first, and later each new
    /// one above the rest. Called whenever the history has been read.
    func arrange() {
        if !arranged {
            arranged = true
            placed = projects.enumerated().sorted { a, b in
                a.element.time != b.element.time ? a.element.time > b.element.time : a.offset < b.offset
            }.map(\.element.path)
            readFolded()
            return
        }
        let known = Set(placed), fresh = projects.map(\.path).filter { !known.contains($0) }
        if !fresh.isEmpty { placed.insert(contentsOf: fresh, at: 0) }
    }
    /// A chat started in this folder: its project goes to the top of those that are not pinned. A worktree's repository
    /// goes there too, as its chats are listed under it.
    func started(in folder: String) {
        let place = sidebarPlace(of: folder)
        bringForward(place == folder ? [folder] : [place, folder])
    }
    /// Puts these folders at the top of the order, in the order given.
    func bringForward(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        var next = placed
        next.removeAll { paths.contains($0) }
        next.insert(contentsOf: paths, at: 0)
        if next != placed { placed = next }
    }

    // MARK: Folding

    /// Folds a project's chats away, or shows them again. With `every`, every project that has chats: Option-click.
    func fold(_ path: String, _ on: Bool, every: Bool = false) {
        var next = folded
        if every {
            if on { next.formUnion(sidebar.filter { !$0.empty }.map(\.project.path)) } else { next.removeAll() }
        } else if on {
            next.insert(path)
        } else {
            next.remove(path)
        }
        guard next != folded else { return }
        folded = next
        saveFolded()
    }
    /// The left and right arrows over the list: left selects a chat's project, folds a project that is open, or with
    /// Option folds every project; right opens a folded project, or with Option every one. False when there was
    /// nothing to do, and the key goes on to the list.
    func step(left: Bool, every: Bool) -> Bool {
        let rows = sidebarRows
        guard inside.chosen == nil, let current = sidebarSelection, let row = rows.first(where: { $0.id == current }) else { return false }
        if every {
            let any = rows.contains { !$0.group.empty && ($0.group.folded != left) }
            fold(row.group.project.path, left, every: true)
            return any
        }
        if left, row.chat != nil || row.task != nil {
            guard !row.group.unlisted else { return false }
            visit(row.group.project, click: false)
            return true
        }
        guard !row.group.empty, row.group.folded != left else { return false }
        fold(row.group.project.path, left)
        return true
    }

    // MARK: Closing

    /// The chats under a project whose program has ended, and those from the last run that were not started again.
    func finishedChats(in path: String) -> [OpenChat] {
        terminals.chats.filter { ($0.over || $0.dormant) && sidebarPlace(of: $0.folder) == path }
    }
    /// Close Finished Chats in a project's menu. A chat whose program runs is never among them.
    func closeFinished(in path: String) {
        for chat in finishedChats(in: path) where chat.over { requestClose(chat) }
    }

    // MARK: Open Recent

    /// File › Open Recent: the project is selected and its page shown. A search that would hide it is cleared.
    func openRecent(_ path: String) {
        guard closeRequest == nil, let project = projects.first(where: { $0.path == path }) else { return }
        search = ""
        select(project)
    }

    // MARK: The rows in view

    /// Which rows of the sidebar are in view, by their place in the list as it is now.
    var sidebarInView: Range<Int>? { Self.inView(sidebarSpan, rows: sidebarRows) }
    /// The rows from the first in view to the last, found by what they are. A row that came or went above them moves
    /// them along before the list has measured again, and a span whose ends are gone says nothing.
    static func inView(_ span: SidebarSpan?, rows: [SidebarRow]) -> Range<Int>? {
        guard let span, let first = rows.firstIndex(where: { $0.id == span.first }),
              let last = rows.firstIndex(where: { $0.id == span.last }), first <= last else { return nil }
        return first ..< last + 1
    }

    // MARK: Kept between starts

    private func readFolded() {
        let read = store.folded()
        if read != folded { folded = read }
    }
    private func saveFolded() {
        let list = folded.sorted()
        enqueue { [self] in
            // Which projects are folded is a convenience. A save that fails costs only that, and says nothing.
            try? await save { try $0.setFolded(list) }
        }
    }
}
