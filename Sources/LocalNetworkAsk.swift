import Foundation
import Network
import Synchronization

/// macOS lets an app, and every program it runs, reach the local network only with the person's yes. It asks at the first
/// attempt, and refuses that one at once, before anybody has answered. A socket learns no more of it than of a device that is
/// switched off, so Apple's Network framework is asked, which knows (`localNetworkDenied`).
enum LocalNetworkAsk {
    static let settings = "System Settings › Privacy & Security › Local Network"
    /// For the person, in the row of the device. It holds while macOS asks and after a no, which can't be told apart.
    static let words = "macOS doesn’t let \(appName) reach your local network yet. Allow it where macOS asks, or in \(settings)."
    /// For the program that asked.
    static func told(_ host: String) -> String {
        "macOS doesn't let \(appName) reach the local network yet, so \(host) was not asked. The person has to allow it, where macOS asks or in \(settings). Then try again."
    }

    /// Whether macOS is what kept a connection to a device from being made. Blocks for at most `seconds`. Only after a try of the
    /// program's own has failed: it is one more try, of which nothing is sent. The checks never ask, as macOS would ask the person.
    static func holds(_ address: String, _ port: Int, within seconds: Double = 2) -> Bool {
        guard let number = UInt16(exactly: port), let port = NWEndpoint.Port(rawValue: number) else { return false }
        let connection = NWConnection(host: NWEndpoint.Host(address), port: port, using: .tcp)
        let known = DispatchSemaphore(value: 0), held = HeldFlag()
        connection.stateUpdateHandler = { [weak connection] state in
            switch state {
            case .waiting(let error):
                if connection?.currentPath?.unsatisfiedReason == .localNetworkDenied { held.value.withLock { $0 = true } } else if error != .posix(.ECONNREFUSED) { return }
            case .ready, .failed, .cancelled: break
            default: return
            }
            known.signal()
        }
        connection.start(queue: .global(qos: .userInitiated))
        _ = known.wait(timeout: .now() + seconds)
        connection.cancel()
        return held.value.withLock { $0 }
    }
    private final class HeldFlag: Sendable { let value = Mutex(false) }
}
