import AppKit
import SwiftUI

/// When Claude Code deletes which chat, as far as the app has looked, and whether the person has let them go. One for the
/// window: the line on a project's page, its sheet, the row in Settings and Show All all say what is here.
@MainActor @Observable
final class ClaudeKeeper {
    /// Nil until the app has looked.
    private(set) var state: ClaudeKeeping.State?
    private(set) var going: ClaudeKeeping.Going?
    /// The time of the last look, by which the days are counted.
    private(set) var now = Date()
    /// The person has said Don't Keep.
    fileprivate(set) var letGo = false
    /// Once an hour the chats' files are looked through. What the settings say, and whether the first chat still goes, at each look.
    nonisolated static let pause: TimeInterval = 3600
    /// The checks and the pictures give it one of their own.
    @ObservationIgnored var source: ClaudeKeeping.Source
    @ObservationIgnored private var read: Date?
    @ObservationIgnored private var work: Task<Void, Never>?

    init(_ source: ClaudeKeeping.Source, letGo: Bool) { (self.source, self.letGo) = (source, letGo) }

    #if TESTING
    /// For the pictures, which can't wait for a look.
    func say(_ state: ClaudeKeeping.State, _ going: ClaudeKeeping.Going?, now: Date) { (self.state, self.going, self.now) = (state, going, now) }
    #endif

    /// What the line on a page is about. Nil where there is nothing to say, or somebody has decided.
    var line: ClaudeKeeping.Going? { state == .standard && !letGo ? going : nil }

    /// Looks again. `anyway` reads the chats' files also when that was a moment ago, or nobody asks for a line.
    func look(_ places: [ClaudeKeeping.Place], records: [ViewChat], anyway: Bool = false) async {
        guard source.looks else { return }
        // One after the other: the sheet may ask while the page's look is under way.
        while let work { await work.value }
        let source = source, now = source.now(), known = going, asks = !letGo
        let due = read.map { now.timeIntervalSince($0) >= Self.pause || now < $0 } ?? true
        let task = Task { [weak self] in
            let found = await Task.detached(priority: .utility) { () -> (ClaudeKeeping.State, ClaudeKeeping.Going?, Bool) in
                let state = ClaudeKeeping.state(source.places())
                guard anyway || asks && state == .standard else { return (state, nil, false) }
                guard anyway || due || known.map({ !$0.stands }) ?? false else { return (state, known, false) }
                return (state, ClaudeKeeping.going(places, records: records, root: source.root(), now: now, calendar: source.calendar), true)
            }.value
            guard let self else { return }
            if found.2 { read = now } else if found.1 == nil { read = nil }
            if state != found.0 { state = found.0 }
            if going != found.1 { going = found.1 }
            if self.now != now { self.now = now }
            work = nil
        }
        work = task
        await task.value
    }
}

extension ClaudeKeeping {
    /// Where the app looks, and by which clock. The checks and the pictures hand in their own, and never read this Mac's.
    struct Source: Sendable {
        var looks: Bool = {
            #if TESTING
            false
            #else
            true
            #endif
        }()
        var places: @Sendable () -> Places = { .here }
        var root: @Sendable () -> URL = { Sessions.root }
        var now: @Sendable () -> Date = { Date() }
        var calendar = Calendar.current
    }
}

extension PickerState {
    /// The folders whose chats the app lists: the projects', the open chats' and those of the Chat view's record.
    private var keepingPlaces: [ClaudeKeeping.Place] {
        var seen = Set<String>()
        return (projects.map(\.path) + terminals.chats.map(\.folder) + viewChatRecord().map(\.folder) + [LooseChats.folder]).filter { seen.insert($0).inserted }
            .map { ClaudeKeeping.Place(folder: $0, name: LooseChats.is($0) ? "Chats" : Project(path: $0).name) }
    }
    /// Looks when Claude Code deletes a chat. Nothing is written.
    func lookAtKeeping(anyway: Bool = false) async {
        guard keeper.source.looks else { return }
        await keeper.look(keepingPlaces, records: viewChatRecord(), anyway: anyway)
    }
    /// Keep Chats in the sheet: the only way to the line in Claude Code's settings.
    func keepClaudeChats() async -> ClaudeKeeping.Written {
        let file = keeper.source.places().user
        let written = await Task.detached(priority: .userInitiated) { ClaudeKeeping.write(to: file) }.value
        await lookAtKeeping()
        if written == .kept { letClaudeChatsGo(false) }
        return written
    }
    /// Don't Keep in the sheet, which writes nothing at Claude Code's: the line on the pages doesn't come back. Keep Chats and
    /// Reset to Defaults take that back.
    func letClaudeChatsGo(_ on: Bool = true) {
        let previous = keeper.letGo
        guard on != previous else { return }
        keeper.letGo = on
        enqueue { [self] in
            do { try await save { try $0.setLetsClaudeChatsGo(on) } }
            catch {
                keeper.letGo = previous
                notice = error as? LauncherError == .locked ? LauncherError.locked.rawValue : "Could not save your preference."
            }
        }
    }
    /// The projects that delete by a lower number of their own than `than`, in a sentence.
    func ownKeeping(than: Int = ClaudeKeeping.long, still: Bool = true) async -> String? {
        guard keeper.source.looks else { return nil }
        let places = keepingPlaces
        return await Task.detached(priority: .utility) {
            let names = Dictionary(places.map { ($0.folder, $0.name) }) { first, _ in first }
            return ClaudeKeeping.own(ClaudeKeeping.lower(places.map(\.folder), than: than).map { (names[$0.folder] ?? "", $0.days) }, still: still)
        }.value
    }
    /// Shows Claude Code's settings file in the Finder, or the folder it would be in.
    func showClaudeSettings() {
        let file = keeper.source.places().user
        NSWorkspace.shared.activateFileViewerSelecting([fm.fileExists(atPath: file.path) ? file : file.deletingLastPathComponent()])
    }
}
