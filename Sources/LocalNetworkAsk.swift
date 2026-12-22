import dnssd
import Foundation
import Network
import Synchronization

/// macOS lets an app, and every program it runs, reach the local network only with the person's yes. It asks at the first
/// attempt, and refuses that one at once, before anybody has answered. A socket learns no more of it than of a device that is
/// switched off, so Apple's Network framework is asked, which knows (`localNetworkDenied`). It refuses to look a `.local` name up
/// as well, which comes back as a name that nobody has: there the DNS service knows (`kDNSServiceErr_PolicyDenied`).
enum LocalNetworkAsk {
    static let settings = "System Settings › Privacy & Security › Local Network"
    /// For the person, in the row of the device. It holds while macOS asks and after a no, which can't be told apart.
    static let words = "macOS doesn’t let \(appName) reach your local network yet. Allow it where macOS asks, or in \(settings)."
    /// For the program that asked.
    static func told(_ host: String) -> String {
        "macOS doesn't let \(appName) reach the local network yet, so \(host) was not asked. The person has to allow it, where macOS asks or in \(settings). Then try again."
    }

    /// For the program that asked for a name in `.local` that no device answers to.
    static func missing(_ host: String) -> String { "\(host) was not found on the local network." }

    /// Whether macOS is what kept a connection to a device from being made, or its name from being found. Blocks for at most `seconds`. Only after a try of the
    /// program's own has failed: it is one more try, of which nothing is sent. The checks never ask, as macOS would ask the person.
    static func holds(_ address: String, _ port: Int, within seconds: Double = 2) -> Bool {
        if case .name(let name) = NetSite.host(address) { return hides(name, within: seconds) }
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

    /// Whether macOS refuses to look a name up. A name that it does look up is answered, or by nobody.
    private static func hides(_ name: String, within seconds: Double) -> Bool {
        final class Answer { var error: DNSServiceErrorType? }
        let answer = Answer(), denied = DNSServiceErrorType(kDNSServiceErr_PolicyDenied)
        var asked: DNSServiceRef?
        let made = DNSServiceGetAddrInfo(&asked, 0, 0, DNSServiceProtocol(kDNSServiceProtocol_IPv4 | kDNSServiceProtocol_IPv6), name, { _, _, _, error, _, _, _, context in
            if let context { Unmanaged<Answer>.fromOpaque(context).takeUnretainedValue().error = error }
        }, Unmanaged.passUnretained(answer).toOpaque())
        guard made == kDNSServiceErr_NoError, let asked else { return made == denied }
        defer { DNSServiceRefDeallocate(asked) }
        let end = ContinuousClock.now + .milliseconds(Int(seconds * 1000)), socket = DNSServiceRefSockFD(asked)
        // The answer comes on this thread, in `DNSServiceProcessResult`.
        while answer.error == nil, ContinuousClock.now < end, Wire.wait(socket, Int16(POLLIN), (end - ContinuousClock.now) / .seconds(1)) {
            guard DNSServiceProcessResult(asked) == kDNSServiceErr_NoError else { break }
        }
        return withExtendedLifetime(answer) { answer.error == denied }
    }
}
