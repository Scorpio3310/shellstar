import SwiftUI
import AppKit

// The sheet of Merge Back…, and the question of Remove Worktree…. What they do to the repository is in GitMerge.swift and
// GitRemove.swift.

@MainActor @Observable final class MergeModel: Identifiable {
    enum Phase: Equatable {
        case trying
        case tried(GitMergeTry)
        case merging(GitMergeTry)
        /// `before`: where the branch was.
        case done(GitMergeTry, before: String)
        /// It can't even be tried.
        case stuck(String)
    }
    enum Problem: Equatable {
        case hook(String, [String])
        case words(String)
        /// The folder could not be put back as it was, and this brings the rest back in a terminal.
        case half(String?)
    }

    let chat: GitChat
    let work: GitWork
    private(set) var phase = Phase.trying
    private(set) var problem: Problem?
    private(set) var copied = false

    static let moved = "Something has changed since it was tried, so it was tried again."

    init(_ chat: GitChat, work: GitWork) {
        self.chat = chat
        self.work = work
    }

    var tried: GitMergeTry? {
        switch phase {
        case .tried(let tried), .merging(let tried), .done(let tried, _): tried
        case .trying, .stuck: nil
        }
    }
    var busy: Bool { if case .merging = phase { true } else { false } }
    var title: String { tried.map { "Merge \(GitPath.shown($0.branch)) into \(GitPath.shown($0.target))" } ?? "Merge Back" }
    /// "3 commits with 5 files go into main, which coffee-store has open. Nothing is pushed."
    var says: String? {
        guard let tried, case .clean = tried.finding else { return nil }
        if case .done = phase { return nil }
        let commits = tried.commits == 1 ? "1 commit" : "\(tried.commits) commits", files = tried.files == 1 ? "1 file" : "\(tried.files) files"
        return "\(commits) with \(files) \(tried.commits == 1 ? "goes" : "go") into \(GitPath.shown(tried.target)), which \(GitPath.shown(tried.into.name)) has open. Nothing is pushed."
    }
    /// "Not in git, and staying in the worktree: .env.local."
    var left: String? {
        guard case .tried(let tried) = phase, !tried.left.isEmpty else { return nil }
        return "Not in git, and staying in the worktree: \(MergeSheet.names(tried.left))."
    }
    var ready: Bool { if case .tried(let tried) = phase, case .clean = tried.finding, !chat.working(chat.folder) { true } else { false } }

    private var working: @Sendable (String) async -> Bool {
        let working = chat.working
        return { await working($0) }
    }

    /// Tries it. No file of the person's changes by that.
    func load() async {
        phase = .trying
        problem = nil
        guard let place = await work.place(chat.folder) else {
            phase = .stuck(GitDesk.nowhere)
            return
        }
        do { phase = .tried(try await work.tryMerge(place, working: working)) } catch { phase = .stuck(error.text) }
    }

    func merge() async {
        guard ready, case .tried(let tried) = phase else { return }
        phase = .merging(tried)
        problem = nil
        copied = false
        switch await work.merge(tried, working: working) {
        case .done(let before):
            phase = .done(tried, before: before)
            chat.note(.merged(tried.target))
        case .moved(let now):
            phase = .tried(now)
            // Another finding speaks for itself.
            if case .clean = now.finding { problem = .words(Self.moved) }
        case .conflicts(let paths):
            var now = tried
            now.finding = .conflicts(paths)
            phase = .tried(now)
        case .refused(let hook, let output):
            phase = .tried(tried)
            problem = .hook(hook, output)
        case .failed(let words):
            phase = .tried(tried)
            problem = .words(words)
        case .half(let words, let command):
            phase = .stuck(words)
            problem = .half(command)
        }
    }

    /// Asks the chat to settle the conflict, in its own worktree. Whether it was sent, and not copied for the terminal.
    func hand(over board: NSPasteboard = .general) -> Bool {
        guard let tried, case .conflicts = tried.finding else { return false }
        copied = !chat.hand(GitWork.request(tried.branch, tried.target), over: board)
        return !copied
    }
    /// What a hook of the repository's said, for the chat.
    func handHook(over board: NSPasteboard = .general) -> Bool {
        guard case .hook(let hook, let output) = problem else { return false }
        copied = !chat.hand(Self.told(hook, output), over: board)
        return !copied
    }
    static func told(_ hook: String, _ output: [String]) -> String {
        "The repository's \(hook) hook refused to merge this branch. Fix what it says, and leave the merge to me.\n\n" + output.map { "    " + $0 }.joined(separator: "\n")
    }

    /// Puts the model in a state for a picture.
    func show(_ phase: Phase, problem: Problem? = nil, copied: Bool = false) { (self.phase, self.problem, self.copied) = (phase, problem, copied) }
}

// MARK: The sheet

struct MergeSheet: View {
    @Bindable var model: MergeModel
    /// How tall it may be: as the window it hangs in.
    var room = CGFloat.infinity
    var commit: () -> Void = {}
    var remove: () -> Void = {}
    /// The project's check in the folder that was merged into, once it was asked for.
    @State private var check: CheckEditor?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetRoom(height: room) { content }
            // A merge that has begun is seen to its end.
            .interactiveDismissDisabled(model.busy)
    }
    private var content: some View {
        GitSheetFrame(title: model.title, project: model.chat.project) {
            if let says = model.says { Text(says).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            GitBox { row }
            if let left = model.left { Text(left).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            switch model.problem {
            case .hook(let hook, let output):
                GitProblemCard(title: "The repository's \(hook) hook refused", text: "Nothing was merged. \(GitPath.shown(model.tried?.into.name ?? "")) is as it was.", output: output) {
                    Button("Copy") { GitDesk.copy(output) }
                } trailing: {
                    if model.copied { Text(GitDesk.pasted).foregroundStyle(ChatInk.secondary) }
                    Button("Send to Chat") { if model.handHook() { dismiss() } }.buttonStyle(.borderedProminent)
                }
            case .words(let words): GitBox { GitStateRow(tone: .warning, text: words) }
            case .half(let command?):
                GitBox {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(command).font(.system(.callout, design: .monospaced)).lineLimit(6).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button("Copy") { GitDesk.copy([command]) }.controlSize(.small)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                }
            case .half(nil), nil: EmptyView()
            }
        } foot: {
            Spacer()
            if model.busy { ProgressView().controlSize(.small) }
            if finished {
                Button("Done") { dismiss() }.closesSheet { dismiss() }
            } else {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(model.busy)
                Button("Merge") { Task { await model.merge() } }
                    .modifier(GitMainButton(on: !hooked)).disabled(!model.ready)
            }
        }
    }
    private var hooked: Bool { if case .hook = model.problem { true } else { false } }
    private var finished: Bool { if case .done = model.phase { true } else { false } }

    @ViewBuilder private var row: some View {
        switch model.phase {
        case .trying:
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini).frame(width: 16)
                Text("Trying it…")
            }
            .font(.callout).padding(.horizontal, 10).padding(.vertical, 8)
        case .stuck(let words): GitStateRow(tone: model.problem == nil ? .plain : .bad, text: words)
        case .done(let tried, let before):
            VStack(alignment: .leading, spacing: 0) {
                GitStateRow(tone: .good, text: "Merged into \(GitPath.shown(tried.target)), which was at \(before) before.") {
                    if let run = model.chat.runCheck {
                        if check?.trying == true { Button("Stop") { check?.stopTrying() } } else { Button("Run Check") { check = run(tried.into.folder) } }
                    }
                    Button("Remove Worktree…", action: remove)
                }
                if let check, check.asking != nil || check.result != nil {
                    Divider().padding(.leading, 10)
                    CheckAnswer(editor: check).padding(.horizontal, 10).padding(.vertical, 8)
                }
            }
            .onDisappear { check?.close() }
        case .tried(let tried), .merging(let tried): finding(tried)
        }
    }
    @ViewBuilder private func finding(_ tried: GitMergeTry) -> some View {
        let shop = GitPath.shown(tried.into.name)
        switch tried.finding {
        case .clean: GitStateRow(tone: .good, text: "Tried it: no conflicts.")
        case .conflicts(let paths):
            GitStateRow(tone: .warning, text: "Both sides changed \(Self.names(paths))." + (model.copied ? " " + GitDesk.pasted : "")) {
                Button("Let the Chat Merge") { if model.hand() { dismiss() } }.disabled(model.chat.working(model.chat.folder))
            }
        case .uncommitted(let paths): GitStateRow(tone: .warning, text: "\(Self.names(paths)) \(paths.count == 1 ? "is" : "are") not committed.") { Button("Commit…", action: commit) }
        case .inTheWay(let paths):
            GitStateRow(tone: .warning, text: "Your own changes to \(Self.names(paths)) in \(shop) are in the way.") {
                Button("Show in Finder") { model.chat.reveal(paths.prefix(20).map { URL(fileURLWithPath: tried.into.file($0)) }) }
            }
        case .working: GitStateRow(text: "A chat is working in \(shop). Merge when it is done.")
        case .merged:
            GitStateRow(tone: .good, text: "Everything in \(GitPath.shown(tried.branch)) is in \(GitPath.shown(tried.target)) already.") { Button("Remove Worktree…", action: remove) }
        case .obstacle(let words): GitStateRow(text: words)
        }
    }
    /// The names of files, with their folders only where two would be called the same.
    nonisolated static func names(_ paths: [GitPath]) -> String {
        let shown = paths.prefix(6), short = Set(shown.map(\.name))
        let names = shown.map { short.count == shown.count ? GitPath.shown($0.name) : $0.shown }
        return paths.count > names.count ? names.joined(separator: ", ") + " and \(paths.count - names.count) more" : ChatRevert.list(names)
    }
}

// MARK: Remove Worktree…

@MainActor @Observable final class RemoveModel: Identifiable {
    enum Phase: Equatable {
        case looking
        /// The question, for what was looked at.
        case asking(GitRemoval)
        case removing
        /// It is not offered, or it did not go. The first is the title.
        case told(String, String)
        case done
    }
    let chat: GitChat
    let work: GitWork
    private(set) var phase = Phase.looking

    static let refused = "The worktree can't be removed"
    static let stays = "The worktree was removed"

    init(_ chat: GitChat, work: GitWork) {
        self.chat = chat
        self.work = work
    }

    private var working: @Sendable (String) async -> Bool {
        let chat = chat
        // A chat that may be at work counts as one that is: only the click before can be told more.
        return { path in
            if await chat.working(path) { return true }
            return await chat.silent(path) != nil
        }
    }
    var title: String {
        switch phase {
        case .asking(let look): look.question
        case .told(let title, _): title
        case .looking, .removing, .done: ""
        }
    }
    var text: String {
        switch phase {
        case .asking(let look): [look.says, look.warning, conversations(look.place.top)].compactMap(\.self).joined(separator: "\n\n")
        case .told(_, let words): words
        case .looking, .removing, .done: ""
        }
    }
    /// Two chats may share the folder: then both are named.
    func conversations(_ folder: String) -> String {
        let chats = chat.chats(folder)
        guard chats.count > 1 else { return "The conversation stays in \(chats.first?.harness ?? "the harness")'s records, but can't go on in this folder." }
        let names = chats.prefix(6).map { "\u{201C}" + GitPath.shown($0.title) + "\u{201D}" }
        let all = chats.count > names.count ? names.joined(separator: ", ") + " and \(chats.count - names.count) more" : ChatRevert.list(names)
        let harnesses = Set(chats.map(\.harness))
        return "The conversations \(all) stay in \(harnesses.count == 1 ? harnesses.first! + "'s" : "their harnesses'") records, but can't go on in this folder."
    }

    func load() async {
        phase = .looking
        guard let place = await work.place(chat.folder) else {
            phase = .told(Self.refused, GitDesk.nowhere)
            return
        }
        if let harness = chat.silent(place.top) {
            phase = .told(Self.refused, GitRemoval.silent(harness))
            return
        }
        do { show(try await work.look(place, listed: chat.listed(chat.folder), working: working)) } catch { phase = .told(Self.refused, error.text) }
    }
    func show(_ look: GitRemoval) { phase = look.reason.map { .told(Self.refused, $0) } ?? .asking(look) }

    func remove() async {
        guard case .asking(let look) = phase else { return }
        phase = .removing
        let chat = chat, folder = chat.folder
        let end = await work.remove(look, listed: { await chat.listed(folder) }, working: working, end: { await chat.end($0) }, forget: { _ in await chat.forget(folder) })
        switch end {
        case .done(nil): phase = .done
        // The question said so already.
        case .done(let kept?): phase = look.squashed ? .done : .told(Self.stays, kept)
        // Asked again, with what is there now.
        case .changed(let now): show(now)
        case .failed(let words): phase = .told(Self.refused, words)
        }
    }
}

/// The question as an alert of the system's. Cancel is what Return and Escape do.
struct RemoveQuestion: ViewModifier {
    let model: RemoveModel?
    let close: () -> Void

    func body(content: Content) -> some View {
        content.alert(model?.title ?? "", isPresented: Binding(get: { shown }, set: { _ in }), presenting: model) { model in
            if case .asking = model.phase {
                Button("Cancel", role: .cancel, action: close).keyboardShortcut(.defaultAction)
                Button("Move to Trash", role: .destructive) {
                    Task {
                        await model.remove()
                        if model.phase == .done { close() }
                    }
                }
            } else { Button("OK", role: .cancel, action: close) }
        } message: { Text($0.text) }
    }
    private var shown: Bool {
        switch model?.phase {
        case .asking, .told: true
        default: false
        }
    }
}
