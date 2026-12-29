import Foundation
import SwiftUI

// First Steps: what somebody new chooses, one step at a time, with a living piece of the app beside each, in a window of their own over
// the main one. What is chosen is saved as Settings and a project's page save it, at once, so that leaving half way loses nothing.
// Who sees them, what is kept of them and how one goes through them is here and in PickerState+FirstSteps.swift; their window is in
// FirstStepsWindow.swift, how they look in FirstStepsView.swift and, for the right side, FirstStepsPane.swift. What they choose for is in
// ChoicePlace.swift. Nothing here installs, loads or sends anything by itself.

/// The steps, in their order. Not all of them come every time: none asks what an earlier answer has decided (`PickerState.firstStepsFlow`).
enum FirstStep: Int, CaseIterable, Sendable {
    case model = 1, place, look, network, begin

    var title: String {
        switch self {
        case .model: "Your harness and model"
        case .place: "Chat or terminal?"
        case .look: "How should it look?"
        case .network: "What may go online?"
        case .begin: "Where to begin?"
        }
    }
    /// What the card in the sidebar calls it: "Next: how it looks."
    var next: String {
        switch self {
        case .model: "your harness and model"
        case .place: "chat or terminal"
        case .look: "how it looks"
        case .network: "what may go online"
        case .begin: "where to begin"
        }
    }
}

/// What the settings folder keeps of them, in `first-steps`: the step one is at, or that they are done, and on a second line the model
/// chosen in them, until the first folder has it.
struct FirstStepsRecord: Equatable {
    /// Nil once they are through or put away.
    var at: FirstStep?
    var model: Model?
    struct Model: Equatable { var engine: EngineKind, id: String }

    var written: String { (at.map { "\($0.rawValue)" } ?? "done") + "\n" + (model.map { $0.engine.rawValue + "\t" + $0.id + "\n" } ?? "") }
    init(at: FirstStep?, model: Model? = nil) { (self.at, self.model) = (at, model) }
    /// A word it doesn't know, as from a later version, reads as done: they never come back by mistake.
    init(written: String) {
        let lines = written.split(whereSeparator: \.isNewline)
        at = lines.first.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }.flatMap(FirstStep.init)
        let parts = lines.dropFirst().first?.split(separator: "\t", maxSplits: 1).map(String.init) ?? []
        if parts.count == 2, let engine = EngineKind(rawValue: parts[0]), printable(parts[1]) { model = Model(engine: engine, id: parts[1]) }
    }
}

extension Store {
    static let firstSteps = "first-steps"
    /// The files that say somebody has used the app, each written by something a person did: a folder opened, a choice made in the
    /// window, in Settings or in the Terminal menu, chats that were open. What the app writes by itself as it starts is not among them.
    static let used: [String] = ["recent-folders", "pinned-folders", "config", "interface", "chats", "new-chats", "harness", engine, engines, harnesses, options,
                                 Store.chats, viewChats, chatSwitches, drafts, fence, "notifications", "stuck-chats", "restore-chats", "harness-updates", appUpdates, appUpdate, updateChannel,
                                 AsterSettings.shows, AsterSettings.agents, AsterSettings.moves, ReadingSettings.file, ThemeFolder.chosen, "font-size", "font-family", "status-bar", statusItems, "menu-bar", "shortcut",
                                 turns, "undo-copies", EndpointSettings.file, ProjectChecks.file, NetworkBook.file, firstSteps,
                                 "network.json", "browser.json", "benchmark", "benchmark-keep", "prompts", "run-later.json", "away.json", "chat-engines.json", "chat-labels.json",
                                 "project-instructions.json", "instructions", "folded-folders", "claude-chats-let-go", "open-chats-unread.json", "chat-view-chats-unread.json"] + EngineKind.allCases.map(Store.models)
    /// Whether nobody has used the app here yet. Asked before the window reads anything: what it finds on the Mac it writes down itself.
    /// Only a place that is known to be empty is a new person's: a folder that can't be looked into, or a link to a disk that isn't there,
    /// says nothing, and somebody who has used the app for months never gets these by an update.
    var isNew: Bool {
        var info = stat()
        // The names alone count, also of what can't be read itself.
        func there(_ url: URL) -> Bool? { lstat(url.path, &info) == 0 ? true : errno == ENOENT ? false : nil }
        guard let found = there(dir) else { return false }
        if found { return (try? fm.contentsOfDirectory(atPath: dir.path)).map(Set(Store.used).isDisjoint) ?? false }
        // It isn't there. What it would be in may be a link that leads nowhere.
        var above = dir.deletingLastPathComponent()
        while above.path != "/" {
            guard let found = there(above) else { return false }
            if found { return stat(above.path, &info) == 0 }
            above.deleteLastPathComponent()
        }
        return true
    }

    /// Nil: nothing was ever written of them.
    var firstSteps: FirstStepsRecord? {
        (try? String(contentsOf: file(Store.firstSteps), encoding: .utf8)).map(FirstStepsRecord.init(written:))
    }
    func setFirstSteps(_ record: FirstStepsRecord) throws {
        try locked { try Data(record.written.utf8).write(to: file(Store.firstSteps), options: .atomic) }
    }
}

/// What the app knows of the steps while it runs.
@MainActor @Observable final class FirstStepsDesk {
    /// Whether somebody new sees them by themselves. Not in the checks, whose windows begin with nothing too, unless they ask for it, nor
    /// in the demo. `SHELLSTAR_FIRST_STEPS=0` leaves them out, `=1` has them.
    static var wanted: Bool = {
        if let word = env[variable], !word.isEmpty { return word != "0" }
        #if TESTING
        return false
        #else
        return true
        #endif
    }()
    static let variable = "SHELLSTAR_FIRST_STEPS"

    /// The step that is open, or at which they were left. Nil once they are through or put away, and for who was never new.
    var at: FirstStep?
    /// Their window is there: it comes with this, and goes with it.
    var open = false { didSet { if open != oldValue { open ? show() : close() } } }
    /// Puts their window up, or brings it forward, and takes it away. And brings the main window forward, for what the last step begins
    /// there. The app delegate's; without one, as in most checks, there are no windows.
    @ObservationIgnored var show: () -> Void = {}
    @ObservationIgnored var close: () -> Void = {}
    @ObservationIgnored var leads: () -> Void = {}
    /// Whether their window, or what hangs on it, has the keyboard.
    @ObservationIgnored var keyed: () -> Bool = { false }
    /// The person asked for them again: they show what is set, change nothing by themselves, and leave no card behind.
    var again = false
    /// The harness and the engine that were chosen here since they were last kept for new projects. What is chosen meanwhile in Settings, or
    /// on the page of the chats without a project, isn't theirs to keep.
    @ObservationIgnored var chose: (harness: String?, engine: EngineKind?)
    /// The last step is being taken: the folder that is opened now is its answer.
    @ObservationIgnored var ending = false

    /// The panels of the first step, and the list of all models over it. The main window's page has its own.
    let panels = ChoicePanels()
    var browser: FirstBrowser?
    /// What went wrong with something that was asked for here.
    var notice = ""

    // While the main window is on another engine than the chats without a project, or on another folder, it knows nothing of theirs.
    /// The harnesses each of those engines finds, and whether it is not on this Mac at all.
    struct Looked {
        var listed: [Harness]?
        var absent: Bool
    }
    var looked: [String: Looked] = [:]
    /// The model that is kept for those chats on each engine, and the one from the Terminal menu's file, which is oMLX's.
    var saved: [EngineKind: String] = [:]
    var fallback = ""
    /// Claude Code's settings files that send those chats elsewhere.
    var overrides: [ClaudeOverride] = []
    @ObservationIgnored var reading: Task<Void, Never>?

    /// The row that stands first in each of the two lists: what was chosen as they opened, or since then in the app's own panel. A click
    /// on a row moves nothing.
    var topHarness: String?
    var topModel: [EngineKind: String] = [:]
    /// The order the models were first shown in, so that no row jumps while one is loaded, comes or goes.
    @ObservationIgnored var order: [EngineKind: [String]] = [:]
    /// The chosen model that the engine has no more.
    var gone: String?
    /// The harness whose command was copied. It is looked for until it is there.
    var awaited: String?
    /// Settings › Engine was opened from here for the address of a server: once it is there, that is the engine.
    @ObservationIgnored var awaitsServer = false
    /// The harnesses on this Mac while there is no engine to say it.
    var found: [Harness]?
    enum Begin { case chat, folder }
    var begins = Begin.chat
    /// What Aster does beside the step on how it looks, until another is asked for.
    var acts = AsterScene.hello
    /// The model the first folder gets. In the settings folder too.
    @ObservationIgnored var model: FirstStepsRecord.Model?
    /// Asks for a folder. The checks answer for the person.
    @ObservationIgnored var ask: @MainActor (PickerState) -> Void = { $0.chooseFolder() }

    /// What a repeat, or a new beginning, starts with.
    func clear() {
        (topHarness, topModel, order, gone, awaited, begins, acts, ending) = (nil, [:], [:], nil, nil, .chat, .hello, false)
        (chose, awaitsServer, notice) = ((nil, nil), false, "")
    }
}

/// The two lists of the first step.
enum FirstStepsLists {
    /// How many rows each has. The rest is in the app's own panel.
    static let most = 3

    /// The models of an engine in the order of the rows. `first`: the one that stands before all. `known`: how they stood before, which
    /// stays; one that is new comes after its like. At first those in memory, then what can be had, then the cloud's, then what can't.
    static func models(_ catalog: Catalog, first: String?, known: [String]) -> [Model] {
        func rank(_ model: Model) -> Int { model.blocked || !catalog.fits(model) ? 3 : model.cloud ? 2 : model.loaded ? 0 : 1 }
        let places = Dictionary(known.enumerated().map { ($1, $0) }) { first, _ in first }
        return catalog.models.enumerated().sorted { a, b in
            if (a.element.id == first) != (b.element.id == first) { return a.element.id == first }
            return switch (places[a.element.id], places[b.element.id]) {
            case (let one?, let other?): one < other
            case (nil, nil): (rank(a.element), a.offset) < (rank(b.element), b.offset)
            case (let one, _): one != nil
            }
        }.map(\.element)
    }
    static func harnesses(_ usable: [Harness], first: String?) -> [Harness] {
        usable.filter { $0.id == first } + usable.filter { $0.id != first }
    }
    /// The app's own choice: one that is loaded, else the first that fits. Never one too large or too small, and never one that runs on
    /// another computer (`LooseChats.model`).
    static func own(_ catalog: Catalog) -> Model? {
        LooseChats.model(in: catalog, last: []).flatMap { catalog.fits($0) ? $0 : nil }
    }
    /// Why a model can't be had, in its row. Nil where it can.
    static func reason(_ model: Model, in catalog: Catalog, for harness: Harness) -> String? {
        if model.blocked {
            guard let floor = harness.minimum, let limit = model.limit, limit < floor else { return model.reason.isEmpty ? "Can’t be used with \(harness.name)" : model.reason }
            return "Needs a context of \(Catalog.size(floor)), this one has \(Catalog.size(limit))"
        }
        return catalog.fits(model) ? nil : "Too large for this Mac’s memory"
    }
    /// What choosing it means.
    static func meaning(_ model: Model) -> String {
        if model.cloud { return "In the cloud: what you write leaves this Mac" }
        if model.loaded { return "In memory, answers at once" }
        if model.loading { return "Loading…" }
        return model.served ? "Answers when it is asked" : "Loads when you send"
    }
    /// What a harness that isn't there needs first, by how it is installed.
    static func needs(_ harness: Harness) -> String {
        let model = harness.minimum.map { "a model with a context of \(Catalog.size($0))" }
        if harness.install.hasPrefix("npm ") { return "Needs Node.js" + (model.map { ", and " + $0 } ?? "") + "." }
        if harness.install.hasPrefix("uv ") { return "Needs uv" + (model.map { ", and " + $0 } ?? "") + "." }
        return model.map { "Needs " + $0 + "." } ?? "Its installer needs nothing else."
    }
}
