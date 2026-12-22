import Foundation

// Stand-ins, until the rules behind them are here: blocking one site while the rest is open, and the local network.
extension NetworkHub {
    /// The sites blocked for a chat while the rest is open.
    var sites: [UUID: Set<String>] { [:] }
    /// The name to offer Block for This Chat for. Nil: not offered.
    func canBlock(_ flow: NetFlow) -> String? { nil }
    func block(_ chat: UUID, site: String) {}
    func unblock(_ chat: UUID, site: String) {}
    /// Whether the chat may reach the devices on this Mac's network. Nil: there is no choice of its own.
    func lan(_ chat: UUID) -> Bool? { nil }
    func setLAN(_ chat: UUID, _ on: Bool) {}
}
