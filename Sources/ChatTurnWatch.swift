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
    }
    let meter: ChatTurnMeter
    var asks: @MainActor () -> Asks? = { nil } { didSet { meter.sight = { [weak self] in self?.asks()?.sight } } }
    /// A call of the turn is at work: what the engine reads meanwhile is not this chat's.
    var runs: @MainActor () -> Bool = { false }
    /// How long a turn has waited before the engine is asked, and how long between two looks.
    var pause: TimeInterval = 5
    /// The line has asked within this.
    var line: TimeInterval = 2

    private var looking: Task<Void, Never>?
    private var looked = Date.distantPast

    init(_ meter: ChatTurnMeter) { self.meter = meter }

    /// Something was heard of the turn.
    func follow() {
        guard looking == nil, meter.losses.wait != nil, asks()?.sight.way == .measured else { return }
        looking = Task { [weak self] in
            while let left = self?.left() {
                if left > 0 { try? await Task.sleep(for: .seconds(left), tolerance: .milliseconds(200)) } else { await self?.once() }
            }
        }
    }
    /// The seconds until the next look. Nil once nothing waits any more.
    private func left() -> TimeInterval? {
        guard let wait = meter.losses.wait else { looking = nil; return nil }
        return max(0, max(wait.began, looked).addingTimeInterval(pause).timeIntervalSinceNow)
    }
    private func once() async {
        looked = Date()
        guard !runs(), let asks = asks() else { return }
        guard asks.sight.way == .measured, meter.heardAt.map({ Date().timeIntervalSince($0) >= line }) ?? true else { return }
        let said = await asks.activity()
        meter.looked(said)
    }
}
