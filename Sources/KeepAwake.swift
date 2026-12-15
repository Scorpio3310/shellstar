import Foundation
import IOKit.pwr_mgt

/// Keeps the Mac from going to sleep by itself while a chat that asked for it runs. This is what
/// `caffeinate -i` does: the display may still turn off, and a notebook still sleeps when its lid is
/// closed. macOS drops the hold when the app ends, however it ends.
@MainActor
final class KeepAwake {
    /// What `pmset -g assertions` and Activity Monitor say is keeping the Mac awake.
    static let reason = "Shellstar: a chat is set to keep the Mac awake"
    private let reason: String
    private var assertion: IOPMAssertionID?

    init(reason: String = KeepAwake.reason) { self.reason = reason }

    var holding: Bool { assertion != nil }

    /// Takes the hold or lets it go. Returns whether the Mac is held awake after the call.
    @discardableResult
    func hold(_ on: Bool) -> Bool {
        if on, assertion == nil {
            var id = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                                     IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                     reason as CFString, &id)
            if result == kIOReturnSuccess { assertion = id }
        } else if !on, let id = assertion {
            IOPMAssertionRelease(id)
            assertion = nil
        }
        return holding
    }
}
