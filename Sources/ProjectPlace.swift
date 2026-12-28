import SwiftUI

// Where a project's next chat works: in its folder, in a new worktree, or in one that is there. It is chosen under the field of
// the project's page, and holds for the message that is written there: nothing is made and nothing moves before that is sent.

enum ProjectPlace: Equatable {
    /// The project's own folder.
    case here
    /// A worktree that is made as the message is sent. `name`: what the person called its branch. Without one it is named after
    /// the message, and `spare` where that has no words to go by.
    case new(name: String?, spare: String)
    /// A worktree of the repository that is there, by the project's folder in it.
    case tree(String)

    var isNew: Bool { if case .new = self { true } else { false } }
    /// The line says the branch of the project's own folder and what is not committed in it, so Change Branch and Commit… are
    /// that folder's. With another worktree chosen they would move a folder that nobody looks at.
    var saysFolder: Bool { if case .tree = self { false } else { true } }
}

/// Another worktree of the project's repository, and the repository's own folder where the project is a worktree itself.
struct ProjectTree: Equatable, Identifiable, Sendable {
    /// The project's folder in it.
    var path: String
    /// Nil: no branch is checked out there.
    var branch: String?
    var changes: Int?
    var id: String { path }
    var name: String { branch ?? (path as NSString).lastPathComponent }
}

/// A branch's name from what is asked for: "Fix the total when two codes are used." is fix-total-two-codes.
enum BranchWords {
    /// Words that say nothing of what it is about.
    private static let small = Set(("a an the this that these those it its is are was were be been am do does did has have had and or but if when while then than "
        + "to of in on at for from by with into onto as so up out about over under i we you my our your me us can could should would will shall may might must "
        + "please just now also there here not no every each some any all lets let make").split(separator: " ").map(String.init))
    static let most = 4, longest = 40

    static func name(_ words: String) -> String? {
        guard let line = words.split(whereSeparator: \.isNewline).lazy.map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty }) else { return nil }
        var parts: [String] = []
        for (index, word) in line.split(separator: " ").enumerated() {
            // "/review" is a command, and "@src/cart.ts" a file: its name says enough.
            if index == 0, word.hasPrefix("/") { continue }
            let word = word.hasPrefix("@") || word.contains("/") ? ((String(word) as NSString).lastPathComponent as NSString).deletingPathExtension : String(word)
            let plain = word.replacing("'", with: "").replacing("’", with: "")
            let latin = plain.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false) ?? plain
            parts += latin.lowercased().split { !$0.isASCII || !($0.isLetter || $0.isNumber) }.map(String.init)
        }
        let telling = parts.filter { !small.contains($0) }
        var name = ""
        for part in (telling.isEmpty ? parts : telling).prefix(most) {
            let next = name.isEmpty ? String(part.prefix(longest)) : name + "-" + part
            if next.count > longest { break }
            name = next
        }
        return Git.names(branch: name) ? name : nil
    }
}

extension Git {
    /// The repository's other worktrees, with the project's folder in each, and its own folder first where the project is a
    /// worktree itself. One whose folder is gone is not among them.
    @concurrent static func trees(_ path: String) async -> [ProjectTree] {
        guard let place = GitPlace.of(path), let all = try? await GitWork().worktrees(place, passive: true) else { return [] }
        return all.filter { !$0.bare }.compactMap { tree in
            guard let top = GitPlace.real(tree.path), top != place.top else { return nil }
            let project = place.inner.isEmpty ? top : top + "/" + place.inner.text
            return folder(project) ? ProjectTree(path: project, branch: tree.branch) : nil
        }
    }
}

extension Git {
    /// The branches a folder can change to, the last worked on first: not the one it is on, nor one that another worktree has.
    @concurrent static func branches(_ path: String) async -> [String] {
        guard let place = GitPlace.of(path) else { return [] }
        let said = await GitWork().ask(["for-each-ref", "--sort=-committerdate", "--format=%(refname:lstrip=2)%00%(worktreepath)%00", "refs/heads"], place, passive: true)
        guard said.ok else { return [] }
        let fields = said.fields.map { $0.text.trimmingCharacters(in: .newlines) }
        return stride(from: 0, to: fields.count - 1, by: 2).filter { fields[$0 + 1].isEmpty }.map { fields[$0] }
    }
    /// `git switch`, run as the worktree's step is: the repository's hooks and its file watcher stay off, and nothing is fetched.
    /// git takes changes that are not committed along, and changes nothing where one of them would be lost.
    @concurrent static func change(_ path: String, to branch: String, fence: GitWork.Fence? = nil, work: GitWork = GitWork()) async -> String? {
        guard names(branch: branch), let place = GitPlace.of(path) else { return LauncherError.invalid.rawValue }
        var work = work
        if let fence { work.fence = fence }
        return await GitQueue.shared.alone(place) { [work] in
            let answer = await work.run(["-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false", "-c", "submodule.recurse=false", "-C", place.top, "switch", "--no-guess", branch],
                                        variables: ["GIT_NO_LAZY_FETCH": "1"], fenced: [place.top, place.common])
            if answer.ok { return nil }
            if String(decoding: answer.said, as: UTF8.self).contains("would be overwritten") { return "Changes that are not committed are in the way of \(branch). Commit them first." }
            return answer.fault("git could not change the branch.")
        }
    }
}

extension PickerState {
    /// Where the selected project's next chat works.
    var place: ProjectPlace {
        get { drafts.places[path] ?? .here }
        set { drafts.places[path] = newValue == .here ? nil : newValue }
    }
    /// What the new worktree's branch is called as things are now. Nil while none is to be made.
    var branchToCome: String? {
        guard case .new(let name, let spare) = place else { return nil }
        return name ?? BranchWords.name(draft?.conversation?.draft ?? "") ?? spare
    }
    /// The worktree as it would be made now. A name that came from the words gets a number where it is taken; one of the
    /// person's own is said to be.
    func plannedWorktree() -> Result<WorktreePlan, WorktreePlan.Fault> {
        guard case .new(let own, let spare) = place, let first = branchToCome else { return .failure(.init(text: "This worktree cannot be made.")) }
        var fault: WorktreePlan.Fault?
        for name in own == nil ? [first] + (2 ... 9).map({ "\(first)-\($0)" }) + [spare] : [first] {
            do { return .success(try services.plan(path, name)) } catch { fault = fault ?? error as? WorktreePlan.Fault }
        }
        return .failure(fault ?? .init(text: "This worktree cannot be made."))
    }
    /// New Chat in a New Worktree: the project's page, with one to be made.
    func placeInNewWorktree() {
        if !place.isNew { place = .new(name: nil, spare: Git.suggestion()) }
        drafts.focus = path
    }
    /// The project's worktrees for the menu, and then how much is not committed in each: git takes its time over that.
    func lookAtTrees() async {
        let folder = path
        guard repository != nil, !LooseChats.is(folder) else { return }
        let branches = await services.branches(folder)
        if drafts.branches[folder] != branches { drafts.branches[folder] = branches }
        var trees = await services.trees(folder)
        // git gives real paths. A worktree that is listed already goes by the path it has here, which may lead over a link.
        let known = Dictionary((projects.map(\.path) + terminals.chats.map(\.folder)).map { (SidebarWorktree.realPath($0), $0) }, uniquingKeysWith: { first, _ in first })
        for index in trees.indices { trees[index].path = known[SidebarWorktree.realPath(trees[index].path)] ?? trees[index].path }
        for index in trees.indices { trees[index].changes = drafts.trees[folder]?.first { $0.path == trees[index].path }?.changes }
        if drafts.trees[folder] != trees { drafts.trees[folder] = trees }
        // One that was chosen and is gone leaves the chat where it would have been.
        if case .tree(let chosen) = drafts.places[folder], !trees.contains(where: { $0.path == chosen }) { drafts.places[folder] = nil }
        for tree in trees.prefix(8) {
            let count = await services.changes(tree.path)
            guard !Task.isCancelled, let index = drafts.trees[folder]?.firstIndex(where: { $0.path == tree.path }) else { return }
            if drafts.trees[folder]?[index].changes != count { drafts.trees[folder]?[index].changes = count }
        }
    }

    /// Return on the page where the chat is to work elsewhere: the worktree is made first, or is there. What the project chose
    /// goes along, and so do the words (`beginInWorktree`). What stands in the way is said, and the words stay in the field.
    func beginElsewhere() {
        guard !worktreeBusy else { return }
        worktreeFault = ""
        switch place {
        case .here: break
        case .tree(let tree):
            let origin = path
            guard folder(tree) else { return worktreeFault = "This worktree’s folder is not there any more." }
            worktreeBusy = true
            Task {
                await handOver(origin, to: tree)
                worktreeBusy = false
                goThere(tree, from: origin)
            }
        case .new:
            switch plannedWorktree() {
            case .success(let plan): makeWorktree(plan)
            case .failure(let fault): worktreeFault = fault.text
            }
        }
    }
    /// The worktree is there, and the person still looks at the page it was asked on.
    func goThere(_ folder: String, from origin: String) {
        guard path == origin, terminals.shown == nil, screen == .projects else {
            // Someone has moved on since. The folder joins the list, and the words wait for it on the page.
            if drafted(origin) { drafts.places[origin] = .tree(folder) } else { drafts.places[origin] = nil }
            return worktreeReady(folder)
        }
        drafts.places[origin] = nil
        let words = drafted(origin)
        choose(folder)
        if words { return beginInWorktree(of: origin) }
        // A terminal opens empty.
        settleDraft()
        if takesWords, let draft { begin(draft) } else { launch("new") }
    }

    /// Why the project's folder can't change its branch now. A chat at work in it would go on in other files.
    var branchHeld: String? {
        guard let git = gitHere else { return "" }
        return self.git.pending(in: path) != nil ? GitPending.reason : git.working(path) ? GitDesk.wait : nil
    }
    func changeBranch(_ branch: String) {
        guard !worktreeBusy, branchHeld == nil, let git = gitHere else { return }
        let services = services, origin = path, fence = git.fence()
        worktreeFault = ""
        worktreeBusy = true
        Task {
            let said = await services.change(origin, branch, fence)
            worktreeBusy = false
            if let said { if path == origin { worktreeFault = said } else { notice = said } }
            filesMoved()
        }
    }

    /// Commit… on the page: every file that is not committed, none of them ticked. No chat of the app's made them, as far as
    /// the page knows.
    func commitHere() { if let git = gitHere { self.git.commit(git) } }
    var gitHere: GitChat? {
        guard selected != nil, !LooseChats.is(path), place.saysFolder else { return nil }
        return gitChat(in: path, source: draft)
    }
}

/// At the end of the tray: where the chat works, with what is not committed there. A click opens the choice.
struct ProjectPlaceMenu: View {
    let state: PickerState
    let repository: Repository
    /// Without the name of the branch that is to be made, where the other places need the room: its help has it.
    var short = false

    /// The sign of a worktree everywhere, and that of a branch.
    static let tree = "square.on.square", branch = "arrow.triangle.branch"

    var body: some View {
        let place = state.place, trees = state.drafts.trees[state.path] ?? [], held = state.git.pending(in: state.path) == nil ? nil : GitOffer.under(GitPending.reason)
        Menu {
            Section("This chat works in") {
                MenuSwitch(title: "This folder", symbol: Self.branch, note: Self.words(repository.branch, repository.changes, detached: repository.detached), on: chosen(.here, place))
                MenuSwitch(title: "A new worktree", symbol: Self.tree, note: held ?? "A copy with its own branch, so chats don’t collide",
                           on: Binding(get: { place.isNew }, set: { if $0 { state.placeInNewWorktree() } }), off: !state.enabled(.worktreeChat))
                if place.isNew { Button("Name Its Branch…") { state.show(.worktree) } }
            }
            if !trees.isEmpty {
                Section("Worktrees of \(Self.origin(state))") {
                    ForEach(trees) { tree in MenuSwitch(title: tree.name, symbol: Self.tree, note: state.goesOn(in: tree), on: chosen(.tree(tree.path), place)) }
                }
            }
            Section {
                let branches = state.drafts.branches[state.path] ?? []
                if !branches.isEmpty, place.saysFolder {
                    if let why = state.branchHeld { MenuButton(title: "Change Branch", note: GitOffer.under(why), off: true) {} } else {
                        Menu("Change Branch") {
                            ForEach(branches.prefix(Self.mostBranches), id: \.self) { branch in Button(branch) { state.changeBranch(branch) } }
                            if branches.count > Self.mostBranches { Text("\(branches.count - Self.mostBranches) older ones are not listed") }
                        }
                    }
                }
                if let git = state.gitHere, let changes = repository.changes, changes > 0 {
                    let why = state.git.offer(git)?.commit
                    MenuButton(title: Self.commit(changes), note: why.map(GitOffer.under), off: why != nil) { state.commitHere() }
                }
            }
        } label: {
            label
        }
        .menuStyle(.button).buttonStyle(ProjectChoiceStyle()).menuIndicator(.hidden).fixedSize()
        .help(help(place))
        .accessibilityLabel("Where the chat works").accessibilityValue(value(place, trees))
    }

    private func chosen(_ this: ProjectPlace, _ now: ProjectPlace) -> Binding<Bool> {
        Binding(get: { this == now }, set: { if $0 { state.place = this; state.drafts.focus = state.path } })
    }
    /// What the button says: a name that gives way in its middle where it is long, and what stands whole beside it.
    struct Said: Equatable {
        var symbol: String
        /// Before the name, in the blue of what was chosen otherwise than usual.
        var new: String?
        var name: String?
        /// As one word with the name, "main · 2 changes".
        var after: String?
        var width: CGFloat {
            typealias Room = ProjectTrayRoom
            return Room.around + (new.map(Room.wide) ?? 0) + (new != nil && name != nil ? Room.gap : 0) + (name.map { min(Room.wide($0), ProjectPlaceMenu.widest) } ?? 0) + (after.map { Room.gap - 1.5 + Room.wide($0) } ?? 0)
        }
    }
    /// "main · 2 changes", the new worktree with its name, or the one that was chosen.
    static func said(_ state: PickerState, _ repository: Repository, short: Bool = false) -> Said {
        func count(_ changes: Int?) -> String? { changes.flatMap { $0 > 0 ? "· " + Self.changes($0) : nil } }
        switch state.place {
        case .here: return Said(symbol: branch, name: repository.branch, after: count(repository.changes))
        case .new: return Said(symbol: tree, new: "New worktree", name: short ? nil : state.branchToCome)
        case .tree(let path):
            let chosen = state.drafts.trees[state.path]?.first { $0.path == path }
            return Said(symbol: tree, name: chosen?.name ?? (path as NSString).lastPathComponent, after: count(chosen?.changes))
        }
    }
    private var label: some View {
        let said = Self.said(state, repository, short: short)
        return HStack(spacing: ProjectTrayRoom.gap) {
            Image(systemName: said.symbol).imageScale(.small).foregroundStyle(said.new == nil ? AnyShapeStyle(.primary) : AnyShapeStyle(ChatInk.chosen)).frame(width: ProjectTrayRoom.sign)
            if let new = said.new { Text(new).foregroundStyle(ChatInk.chosen).fixedSize() }
            if let name = said.name { Text(name).lineLimit(1).truncationMode(.middle).frame(maxWidth: Self.widest).fixedSize() }
            // The name alone gives way.
            if let after = said.after { Text(after).fixedSize().padding(.leading, -1.5) }
        }
        .font(.system(size: ProjectLineType.size)).foregroundStyle(.primary)
        .padding(.horizontal, ProjectTrayRoom.edge).frame(height: ProjectTrayRoom.tall).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
    static let widest: CGFloat = 170, mostBranches = 40

    private static func origin(_ state: PickerState) -> String { ((SidebarWorktree.of(state.path)?.origin ?? state.path) as NSString).lastPathComponent }
    private func value(_ place: ProjectPlace, _ trees: [ProjectTree]) -> String {
        switch place {
        case .here: Self.words(repository.branch, repository.changes, detached: repository.detached)
        case .new: "New worktree \(state.branchToCome ?? ""), from \(repository.branch)"
        case .tree(let path): "Worktree " + (trees.first { $0.path == path }?.name ?? (path as NSString).lastPathComponent)
        }
    }
    private func help(_ place: ProjectPlace) -> String {
        switch place {
        case .here: "Where the chat works"
        case .new: "\(state.branchToCome ?? "The worktree") is made from \(repository.branch) when you send the message. Changes that are not committed stay in this folder"
        case .tree(let path): shortened(path)
        }
    }
    static func changes(_ count: Int) -> String { count == 1 ? "1 change" : "\(count) changes" }
    static func commit(_ count: Int) -> String { count == 1 ? "Commit 1 Change…" : "Commit \(count) Changes…" }
    /// "main · 2 changes not committed"
    static func words(_ branch: String, _ changes: Int?, detached: Bool = false) -> String {
        let name = detached ? "commit " + branch : branch
        return switch changes {
        case nil: name
        case 0: name + " · nothing to commit"
        case let count?: name + " · \(Self.changes(count)) not committed"
        }
    }
}

extension PickerState {
    /// What a worktree is there for: the chat in it and how that is doing, and what is not committed.
    func goesOn(in tree: ProjectTree) -> String {
        let chats = terminals.chats.filter { $0.folder == tree.path && $0.mode != .update }
        let chat = chats.first { SidebarMood.of($0).calls } ?? chats.first { SidebarMood.of($0) == .working } ?? chats.first
        var words: [String] = []
        if let chat {
            words.append(SidebarWords.title(chat))
            switch SidebarMood.of(chat) {
            case .waiting: words.append("waits for you")
            case .stopped, .stuck: words.append("needs you")
            case .working, .held, .starting: words.append("at work")
            case .done, .running, .ended, .dormant: break
            }
        } else { words.append("No open chat") }
        if let changes = tree.changes { words.append(changes == 0 ? "nothing to commit" : ProjectPlaceMenu.changes(changes)) }
        return words.joined(separator: " · ")
    }
}
