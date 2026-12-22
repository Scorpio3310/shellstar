import AppKit

// What is typed in the app stays as it is typed. A message holds commands and code, a check is one, and a commit's words go
// into git: no full stop for two spaces, no curly quotes, no long dashes, no capitals, and no word corrected, completed or
// replaced. Spelling is still underlined where a field does that. It holds for every field, so none has to think of it.

@MainActor enum AsTyped {
    /// What the person's System Settings have on for all apps, by AppKit's names.
    static let switches = ["NSAutomaticPeriodSubstitutionEnabled", "NSAutomaticQuoteSubstitutionEnabled", "NSAutomaticDashSubstitutionEnabled",
                           "NSAutomaticCapitalizationEnabled", "NSAutomaticSpellingCorrectionEnabled", "NSAutomaticInlinePredictionEnabled"]
    private static var monitor: Any?

    /// Before the first window. The switches are off for this process alone, and nothing is written: they stand where the
    /// words of a program's start do, which count before everybody's settings.
    static func begin(_ defaults: UserDefaults = .standard) {
        let domain = UserDefaults.argumentDomain
        let words = defaults.volatileDomain(forName: domain).merging(switches.map { ($0, false) }) { $1 }
        defaults.removeVolatileDomain(forName: domain)
        defaults.setVolatileDomain(words, forName: domain)
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { keep(event.window?.firstResponder) }
            return event
        }
    }

    /// Before each key, in the field that gets it: no switch of an app turns off the replacements of System Settings › Keyboard
    /// ("omw"), and in a field that underlines spelling SwiftUI turns corrections on again after every key.
    static func keep(_ responder: NSResponder?) {
        guard let view = responder as? NSTextView, view.isEditable else { return }
        if view.isAutomaticSpellingCorrectionEnabled { view.isAutomaticSpellingCorrectionEnabled = false }
        if view.isAutomaticTextReplacementEnabled { view.isAutomaticTextReplacementEnabled = false }
    }
}
