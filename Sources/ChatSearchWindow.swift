import SwiftUI

// Search Inside Chats in the window: what the app tells it, how a row is opened, and what the arrows do among its rows.
// What it finds is `ChatSearch`, and what it draws ChatSearchViews.swift.

extension PickerState {
    /// Gives the search what it asks of the app, and goes on with an index that is there. Called once the projects have
    /// been read. The checks' `inside` has no records to look in, and does nothing.
    func beginSearch() {
        inside.source = ChatSearch.Source(folders: { [weak self] in self?.projects.map(\.path) ?? [] },
                                          views: { [weak self] in self?.viewChatRecord() ?? [] },
                                          named: { [weak self] words in self?.projects.contains { $0.name.localizedCaseInsensitiveContains(words) } ?? false },
                                          called: { [weak self] in self?.labels.label($0)?.name }, hidden: { [weak self] in self?.labels.hidden ?? [] })
        inside.begin()
        holdSearch()
        roll.source = ChatRoll.Source(projects: { [weak self] in self?.projects.map { ($0.path, $0.pinned) } ?? [] }, views: { [weak self] in self?.viewChatRecord() ?? [] })
        beginTrail()
    }
    /// The index is not made while a chat works: the disk and the memory are the model's then.
    private func holdSearch() {
        let working = withObservationTracking { terminals.chats.contains { $0.activity == .working } } onChange: { [weak self] in
            Task { @MainActor in self?.holdSearch() }
        }
        inside.hold(working)
    }
    /// A turn ended in a chat of the window: what was said in it can be found a moment later.
    func turnSaid(in chat: OpenChat) {
        guard let session = chat.conversationID else { return }
        inside.ended(harness: chat.tool, session: session, folder: chat.folder, title: SidebarWords.given(chat) ?? "")
    }

    /// Reset to Defaults: off, as at first, and with it goes the index.
    func endSearch() {
        guard inside.on else { return }
        Task {
            await inside.turnOff()
            if inside.stuck { settingsSay(ChatSearchSetting.failed) }
        }
    }

    /// Opens a row: the conversation where the words were said, with the find bar on them. One that the window has is
    /// shown as it is, in its terminal without the place. No harness starts until a message is sent.
    func open(found hit: ChatHit) {
        Task {
            guard await inside.stillThere(hit) else { return }
            let away = await isAway(hit.harness, hit.session, folder: hit.folder)
            inside.closeAll()
            if let known = terminals.chats.last(where: { $0.tool == hit.harness && $0.conversationID == hit.session }) {
                show(known, focus: true)
            } else if away {
                return show(away: hit.name, of: hit.harness, in: hit.folder)
            } else {
                guard let project = projects.first(where: { $0.path == hit.folder }) else { return }
                select(project)
                reopen(Chat(id: hit.session, title: hit.title, time: hit.time, harness: hit.harness))
            }
            guard let shown = terminals.shown, shown.tool == hit.harness, shown.conversationID == hit.session else { return }
            shown.conversation?.look(for: hit.snippet.find, at: hit.place)
        }
    }

    /// What the sidebar's list has selected: a row of In Chats while the keyboard is there. Nothing while a worktree is on
    /// show that has no row: its project's row is drawn as chosen for it (`sidebarSelection`), and a click on a row that the
    /// list has selected already would say nothing, where the project's page is asked for.
    var listSelection: String? {
        if !inside.hits.isEmpty, let hit = inside.chosen { return ChatHit.tag(hit) }
        guard terminals.shownID != nil || laterTask != nil || sidebarSelection == path else { return nil }
        return sidebarSelection
    }
    /// The arrows, where the rows of In Chats are under the projects. True when they took the step. Up from the first of
    /// them is `above`, the last row of the projects and their chats.
    func stepInside(_ step: Int, above: (SidebarRow) -> Void) -> Bool {
        let last = sidebarRows.last(where: \.selectable)
        if inside.chosen != nil {
            if inside.move(step) { return true }
            if let last { above(last) } else { _ = inside.move(1) }
            return true
        }
        guard step > 0, !inside.hits.isEmpty, last == nil || last?.id == sidebarSelection else { return false }
        return inside.move(step)
    }
}

extension ChatSessionController {
    /// Opens the find bar on the words. The column goes to `place` once the turns are there.
    func look(for words: String, at place: ChatSpot) {
        sought = place
        fromSearch = true
        guard !words.isEmpty else { return }
        find.query = words
        find.open()
    }
    /// The block a search found the words in, and the find bar's match there. The column folds the work of a turn that is
    /// over, and the find bar opens it for its own match only: a place in it without one, as a file that was changed, is
    /// opened here.
    func open(at spot: ChatSpot, matches: [ChatFindMatch]) -> (block: String, match: Int?)? {
        func column(_ work: ChatWork.Shown) -> [ChatBlock.Placed] { ChatBlock.placed(turns, folder: folder, reverted: reverted, kept: blocks) { _ in work } }
        let every = column(.whole)
        guard let found = ChatFinding.spot(spot, in: every.map(\.block), matches: matches) else { return nil }
        if let turn = every.first(where: { $0.id == found.block })?.turn, !column(.folded).contains(where: { $0.id == found.block }) { folds.unfold(turn) }
        return found
    }
}

/// Under a conversation that a search opened: it is there to be read, and nothing runs.
struct ChatRestingLine: View {
    let harness: String

    var body: some View {
        Label("\(harness) starts when you send a message", systemImage: "clock.arrow.circlepath")
            .font(.callout).foregroundStyle(ChatInk.secondary)
    }
}

/// In the composer's place while the chat's folder is not there.
struct ChatFolderGone: View {
    let folder: String
    let look: () -> Void

    var body: some View {
        ChatBanner(symbol: "externaldrive.badge.exclamationmark", title: "The folder is gone",
                   text: "You can read this chat. To go on with it, put the folder back: \(shortened(folder))", actions: { Button("Look Again", action: look) })
    }
}

/// Beside the list, when the words are in no project's name but were said in chats.
struct ChatSearchBeside: View {
    let found: String
    let clear: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(found, systemImage: "text.bubble")
        } description: {
            Text("Choose one in the sidebar, or press Return.")
        } actions: {
            Button("Clear Search", action: clear)
        }
    }
}
