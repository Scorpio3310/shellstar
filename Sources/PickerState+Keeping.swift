import AppKit
import SwiftUI

/// When Claude Code deletes which chat, as far as the app has looked, and whether the person has let them go. One for the
/// window: the line on a project's page, its sheet, the row in Settings and Show All all say what is here.
@MainActor @Observable
final class ClaudeKeeper {
    /// Nil until the app has looked.
    private(set) var state: ClaudeKeeping.State?
    private(set) var going: ClaudeKeeping.Going?
    /// The projects whose own settings have a lower number than the one that holds elsewhere, the lowest first.
    private(set) var own: [ClaudeKeeping.Own] = []
    /// The time of the last look, by which the days are counted.
    private(set) var now = Date()
    /// The person has said Don't Keep.
    fileprivate(set) var letGo = false
    /// Once an hour the chats' files are looked through. What the settings say, and whether the first chat still goes, at each look.
    nonisolated static let pause: TimeInterval = 3600
    /// The checks and the pictures give it one of their own.
    @ObservationIgnored var source: ClaudeKeeping.Source
    @ObservationIgnored private var read: Date?
    /// What the chats were last looked through by.
    @ObservationIgnored private var limits: [ClaudeKeeping.Limit] = []
    /// What a look brings. `read`: whether the chats' files were looked through, and nil where nobody asked for them.
    private struct Found: Sendable { var state: ClaudeKeeping.State, own: [ClaudeKeeping.Own], limits: [ClaudeKeeping.Limit], going: ClaudeKeeping.Going?, read: Bool? }
    @ObservationIgnored private var work: Task<Void, Never>?

    init(_ source: ClaudeKeeping.Source, letGo: Bool) { (self.source, self.letGo) = (source, letGo) }

    #if TESTING
    /// For the pictures, which can't wait for a look.
    func say(_ state: ClaudeKeeping.State, _ going: ClaudeKeeping.Going?, own: [ClaudeKeeping.Own] = [], now: Date) { (self.state, self.going, self.own, self.now) = (state, going, own, now) }
    #endif

    /// What the line on a page is about. Nil where there is nothing to say, or the person has said Don't Keep.
    var line: ClaudeKeeping.Going? { letGo ? nil : going }

    /// Looks again. `anyway` reads the chats' files also when that was a moment ago, or nobody asks for a line.
    func look(_ places: [ClaudeKeeping.Place], records: [ViewChat], anyway: Bool = false) async {
        guard source.looks else { return }
        // One after the other: the sheet may ask while the page's look is under way.
        while let work { await work.value }
        let source = source, now = source.now(), known = going, had = limits, asks = !letGo
        let due = read.map { now.timeIntervalSince($0) >= Self.pause || now < $0 } ?? true
        let task = Task { [weak self] in
            let found = await Task.detached(priority: .utility) { () -> Found in
                let state = ClaudeKeeping.state(source.places())
                let own = ClaudeKeeping.general(state).map { ClaudeKeeping.lower(places, than: $0) } ?? [], limits = ClaudeKeeping.limits(state, own)
                guard anyway || asks, !limits.isEmpty else { return Found(state: state, own: own, limits: limits, going: nil, read: nil) }
                // Another number, a first chat that was gone on with, or one that any run takes from now on.
                let stale = limits != had || known.map { !$0.stands || $0.turn.map { $0 <= now } ?? false } ?? false
                guard anyway || due || stale else { return Found(state: state, own: own, limits: limits, going: known, read: false) }
                return Found(state: state, own: own, limits: limits, going: ClaudeKeeping.going(places, records: records, root: source.root(), now: now, calendar: source.calendar, limits: limits), read: true)
            }.value
            guard let self else { return }
            if found.read == true { read = now } else if found.read == nil { read = nil }
            limits = found.limits
            if state != found.state { state = found.state }
            if own != found.own { own = found.own }
            if going != found.going { going = found.going }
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
    /// What the line on the page is about. It waits while the app says something of the last step there: one line at a time, so
    /// that the chats under it stay where they are.
    var keepingLine: ClaudeKeeping.Going? { screen == .projects && !notice.isEmpty ? nil : keeper.line }
    /// The words after keeping. While a project's own number still takes chats they go by themselves: the line has to come back.
    func sayKept(_ words: String, for time: Duration = .seconds(10)) {
        notice = words
        guard words == ClaudeKeeping.keptButTheirs else { return }
        Task {
            try? await Task.sleep(for: time)
            if notice == words { notice = "" }
        }
    }
    /// Keep Chats in the sheet: the only way to the line in Claude Code's settings.
    func keepClaudeChats() async -> ClaudeKeeping.Written {
        let file = keeper.source.places().user
        let written = await Task.detached(priority: .userInitiated) { ClaudeKeeping.write(to: file) }.value
        // Before the look: what a project's own number still takes is said again.
        if written == .kept { letClaudeChatsGo(false) }
        await lookAtKeeping()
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
    /// The projects that will still delete by a lower number of their own than Keep Chats writes, in a sentence.
    func ownKeeping() async -> String? {
        guard keeper.source.looks else { return nil }
        let places = keepingPlaces
        return await Task.detached(priority: .utility) { ClaudeKeeping.own(ClaudeKeeping.lower(places).map { ($0.place.name, $0.days) }) }.value
    }
    /// Shows Claude Code's settings file in the Finder, or a project's, or the folder it would be in.
    func showClaudeSettings(_ theirs: URL? = nil) {
        let file = theirs ?? keeper.source.places().user
        NSWorkspace.shared.activateFileViewerSelecting([fm.fileExists(atPath: file.path) ? file : file.deletingLastPathComponent()])
    }
}
