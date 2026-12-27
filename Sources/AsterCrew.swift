import Foundation

/// The subagents at work, as Aster needs them: it shows five at the most, and the others as a number.
struct AsterCrew: Equatable, Sendable {
    /// `through` is one that has finished and waves before it goes: only a place in the row is ever so.
    enum State: Sendable { case works, asks, failed, through }
    struct Agent: Equatable, Sendable, Identifiable {
        /// The same from its start to its end.
        let id: String
        var state: State
    }
    /// First come, first. One that has finished, or that the person stopped, isn't in it.
    var agents: [Agent] = []
    /// Those that have finished well, as far as the chat knows: one of them waves as it goes.
    var through: Set<String> = []
    /// Set to work and not begun: a workflow runs only so many at once. They count, and have no figure.
    var waiting = 0

    var asks: Bool { agents.contains { $0.state == .asks } }
    var works: Bool { waiting > 0 || agents.contains { $0.state != .failed } }

    /// A workflow of which only numbers are known: as many figures as work.
    mutating func add(workflow id: String, working: Int, waiting more: Int) {
        for number in 0 ..< max(0, working) { agents.append(Agent(id: "\(id)#\(number)", state: .works)) }
        waiting += max(0, more)
    }
}

/// The small ones beside the big star. Places stick: one that goes leaves its place to the next, and the others don't move.
struct AsterRow: Equatable, Sendable {
    static let places = 5
    /// The row changes once in this time at the most, and one stays for as long at least. The number changes no faster either.
    static let least = Duration.milliseconds(1200)
    /// Those that are there at one look come together, one so long after the other.
    static let apart = Duration.milliseconds(160)
    /// The first of them may come as a shooting star, and stands there after so long.
    static let falling = Duration.milliseconds(750)
    /// How long one that failed stays.
    static let mourned = Duration.milliseconds(5600)
    /// How long one that has finished waves before it goes.
    static let waving = Duration.milliseconds(1750)
    /// And where it throws its spark to the big one: until that has caught it.
    static let giving = Duration.milliseconds(2830)

    typealias Moment = ContinuousClock.Instant
    struct Place: Equatable, Sendable {
        var id: String
        var state: AsterCrew.State
        /// When it came, and since when it does what it does.
        fileprivate(set) var since: Moment
        fileprivate(set) var turned: Moment
        fileprivate var failed: Moment?
        fileprivate var waves: Moment?
        /// It throws its spark as it goes; and it came as a shooting star.
        fileprivate(set) var gives = false, fell = false
    }
    /// From the big star to the left.
    private(set) var shown: [Place?] = Array(repeating: nil, count: places)
    /// How many more are at work: "+N" at the far left. Nought for no number.
    private(set) var more = 0
    /// Those that failed and have gone, or had failed before anybody looked.
    private var gone: Set<String> = []
    private var moved: Moment?, counted: Moment?
    private var begun = false

    /// Where "+N" stands: after the last one.
    var end: Int { (shown.lastIndex { $0 != nil } ?? -1) + 1 }

    /// Takes in how the subagents are now. Returns when to look again if nothing changes until then. `waves`: one that has finished
    /// waves before it goes. Not where another one wants its place.
    /// `gives`: it throws its spark to the big one as well. `falls`: the next one comes as a shooting star.
    mutating func look(_ crew: AsterCrew, waves: Bool = true, gives: Bool = false, falls: Bool = false, now: Moment) -> Moment? {
        let first = !begun
        begun = true
        let states = Dictionary(crew.agents.map { ($0.id, $0.state) }) { $1 }
        if first { gone = Set(crew.agents.filter { $0.state == .failed }.map(\.id)) }
        gone.formIntersection(states.keys)
        var again: Moment?
        func wake(_ at: Moment) { again = again.map { min($0, at) } ?? at }

        // How the ones shown are: at once.
        for index in shown.indices {
            guard var place = shown[index], let state = states[place.id] else { continue }
            if state == .failed, place.state != .failed { place.failed = now }
            if state != place.state { place.turned = now }
            (place.state, place.waves, place.gives) = (state, nil, false)
            shown[index] = place
        }
        // One from behind the number that asks or has failed takes the place of the last quiet one. They look alike, so nothing
        // moves: the one that stands there has its sign now.
        func hidden() -> [AsterCrew.Agent] {
            let here = Set(shown.compactMap { $0?.id })
            return crew.agents.filter { !here.contains($0.id) && !gone.contains($0.id) }
        }
        if !shown.contains(where: { $0 == nil }) {
            let calls = hidden().filter { $0.state == .asks } + hidden().filter { $0.state == .failed }
            for agent in calls {
                guard let last = shown.lastIndex(where: { $0?.state == .works && states[$0?.id ?? ""] == .works }) else { break }
                shown[last] = Place(id: agent.id, state: agent.state, since: shown[last]?.since ?? now, turned: now, failed: agent.state == .failed ? now : nil)
            }
        }

        if first {
            // The chat comes into view: they stand there, as if they had come long ago.
            for agent in hidden().prefix(Self.places).enumerated() { shown[agent.offset] = Place(id: agent.element.id, state: agent.element.state, since: now - .seconds(20), turned: now - .seconds(20)) }
            moved = now
        } else {
            /// Somebody waits, and there is no place.
            func wanted() -> Bool { !shown.contains { $0 == nil } && !hidden().isEmpty }
            // Those that wave go once they are done with it, and at once where their place is wanted.
            for index in shown.indices {
                guard let since = shown[index]?.waves else { continue }
                let long = shown[index]!.gives ? Self.giving : Self.waving
                if now >= since + long || wanted() { shown[index] = nil } else { wake(since + long) }
            }
            // Those that are over, the longest shown first.
            func over(_ place: Place) -> Bool { place.waves == nil && (states[place.id] == nil || place.failed.map { now >= $0 + Self.mourned } == true) }
            let leaving = shown.indices.filter { shown[$0].map(over) == true }.sorted { shown[$0]!.since < shown[$1]!.since }
            let free = shown.firstIndex { $0 == nil }, next = hidden().first
            if !leaving.isEmpty || free != nil && next != nil {
                let may = moved.map { $0 + Self.least } ?? now
                if let one = leaving.first(where: { now >= shown[$0]!.since + Self.least }), now >= may {
                    if shown[one]!.state == .failed { gone.insert(shown[one]!.id) }
                    if waves, crew.through.contains(shown[one]!.id), !wanted() {
                        (shown[one]!.state, shown[one]!.waves, shown[one]!.turned, shown[one]!.gives) = (.through, now, now, gives)
                        wake(now + (gives ? Self.giving : Self.waving))
                    } else {
                        shown[one] = nil
                    }
                    moved = now
                } else if free != nil, next != nil, now >= may {
                    let come = hidden()
                    for (nth, place) in shown.indices.filter({ shown[$0] == nil }).enumerated() where nth < come.count {
                        let one = come[nth], since = now + (falls ? Self.falling : .zero) + Self.apart * nth
                        shown[place] = Place(id: one.id, state: one.state, since: since, turned: since, failed: one.state == .failed ? now : nil, fell: falls && nth == 0)
                    }
                    moved = now
                }
                // Another one may be waiting to come or go.
                let left = shown.indices.contains { shown[$0].map(over) == true }, comes = shown.contains { $0 == nil } && !hidden().isEmpty
                if left || comes { wake(max((moved ?? now) + Self.least, now + .milliseconds(50))) }
            }
        }
        for place in shown { if let failed = place?.failed, now < failed + Self.mourned { wake(failed + Self.mourned) } }

        // Those with a place free for them are on their way, and don't count.
        let lost = shown.count { $0?.state == .failed }, working = crew.agents.count { $0.state != .failed }
        let wanted = crew.waiting + max(0, working - (Self.places - lost))
        if wanted != more {
            if first || counted.map({ now >= $0 + Self.least }) ?? true { (more, counted) = (wanted, now) } else if let counted { wake(counted + Self.least) }
        }
        return again
    }
    /// Nobody could see them for a while: the next look puts them straight to how they are then.
    mutating func away() { self = AsterRow() }
}

extension AsterCrew {
    /// From the chat's own list, which its frame in the column has as well (`ChatAgents`). One that has not begun has no star, and
    /// one of which nobody knows whether it still works has none either.
    /// `asking`: the calls under which a question waits. Of an agent that is known by its call alone the list doesn't say that it
    /// asks, as with Pi.
    init(_ list: [ChatAgent], asking: Set<String> = []) {
        for agent in list {
            if let many = agent.many, agent.live {
                add(workflow: agent.id, working: many.working, waiting: many.waiting)
                // Which of them asks isn't known.
                if agent.asks, let first = agents.firstIndex(where: { $0.id == agent.id + "#0" }) { agents[first].state = .asks }
            } else if agent.state == .working {
                agents.append(Agent(id: agent.id, state: agent.asks || agent.id == agent.call && asking.contains(agent.call) ? .asks : .works))
            } else if agent.state == .failed {
                agents.append(Agent(id: agent.id, state: .failed))
            } else if agent.state == .done, agent.many == nil {
                through.insert(agent.id)
            }
        }
    }
    static func asking(in turn: ChatTurn?) -> Set<String> {
        Set((turn?.items ?? []).compactMap { item in
            switch item.content {
            case .approval(let approval) where approval.pending: item.parent
            case .question(let question) where question.pending: item.parent
            default: nil
            }
        })
    }
}
