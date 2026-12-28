import Foundation

/// Asks the engine of a chat what it does while one of its turns waits for the model: every few seconds, also where nobody looks, as
/// a turn in another project would otherwise have no known cause for having been slow (see ChatTurnLoss.swift). Never while the model
/// writes or a tool runs, and not where the line at the foot of the turn has just asked (`ChatPhaseLine`). A look that fails or comes
/// late says nothing: the time that nobody saw is missing in what is said, and never added.
@MainActor final class ChatTurnWatch {
    /// What the app can ask of the engine behind the chat's model. Nothing on another computer, and of a cloud model.
    struct Asks {
        var sight: ChatEngineSight
        /// What it does now, where it says so.
        var activity: @Sendable () async -> EngineTurnActivity? = { nil }
        /// Whether it has the model in memory. Nil where it doesn't say.
        var holds: @Sendable () async -> Bool? = { nil }
        /// Another chat of the app, or the benchmark, is at work on it.
        var crowded: @MainActor () -> Bool = { false }
    }
    let meter: ChatTurnMeter
    var asks: @MainActor () -> Asks? = { nil } {
        didSet {
            meter.sight = { [weak self] in self?.asks()?.sight }
            meter.crowded = { [weak self] in self?.asks()?.crowded() ?? false }
        }
    }
    /// A call of the turn is at work: what the engine reads meanwhile is not this chat's.
    var runs: @MainActor () -> Bool = { false }
    /// How long a turn has waited before the engine is asked, and how long between two looks.
    var pause: TimeInterval = 5
    /// The line has asked within this.
    var line: TimeInterval = 2
    /// The model was asked nothing for this long: the engine may have let it go.
    var rest: TimeInterval = 60

    private var looking: Task<Void, Never>?
    private var looked = Date.distantPast
    /// The wait that is known, and the one after whose answer the model was looked for.
    private var known = 0
    private var asked = 0

    init(_ meter: ChatTurnMeter) { self.meter = meter }

    /// A message goes to the harness: whether the engine has the model now. Nothing waits for the answer.
    func goes() {
        meter.goes()
        guard let asks = asks(), asks.sight.way == .counted else { return }
        let holds = asks.holds, meter = meter
        Task { if await holds() == false { meter.absent() } }
    }
    /// Something was heard of the turn.
    func follow() {
        if let wait = meter.losses.wait {
            if wait.number != known {
                known = wait.number
                // After a long command as well: a model may have gone meanwhile.
                if meter.idle >= rest, let asks = asks(), asks.sight.way == .counted {
                    let holds = asks.holds, meter = meter, number = wait.number
                    Task { if await holds() == false { meter.absent(in: number) } }
                }
            }
            look()
        }
        // It was not there, and has answered: it came in between, by the name it was asked for.
        if let last = meter.losses.answered, last.absent, last.number != asked, let asks = asks() {
            asked = last.number
            let holds = asks.holds, meter = meter
            Task { if await holds() == true { meter.came(in: last.number) } }
        }
    }

    private func look() {
        guard looking == nil, asks() != nil else { return }
        looking = Task { [weak self] in
            while let left = self?.left() {
                if left > 0 { try? await Task.sleep(for: .seconds(left), tolerance: .milliseconds(200)) } else { await self?.once() }
            }
        }
    }
    /// The seconds until the next look. Nil once nothing waits any more.
    private func left() -> TimeInterval? {
        guard let wait = meter.losses.wait else { looking = nil; return nil }
        return max(0, max(meter.wall(wait.began), looked).addingTimeInterval(pause).timeIntervalSinceNow)
    }
    private func once() async {
        looked = Date()
        guard !runs(), let asks = asks() else { return }
        meter.beside()
        guard asks.sight.way == .measured, meter.heardAt.map({ Date().timeIntervalSince($0) >= line }) ?? true else { return }
        let said = await asks.activity()
        meter.looked(said)
    }
}
