import SwiftUI
import AppKit

// The status bar under a chat, and the inks it shares with the whole window (`ChatInk`).
extension Tests {
    /// SHELLSTAR_TEST_ONLY=statusbar runs these alone.
    @MainActor static func statusBarChecks(_ temp: URL) async throws {
        inkChecks()
        composerChecks()
    }

    /// What the bar says, the composer leaves out.
    @MainActor private static func composerChecks() {
        let badges = [ModelProfile.Badge.Kind.vision, .thinking, .tools, .window].map { ModelProfile.Badge(kind: $0, text: "", help: "") }
        let blind = [ModelProfile.Badge(kind: .blind, text: "", help: "")]
        check(ChatModelMenu.telling(blind + badges, counted: true, small: false).map(\.kind) == [.blind]
              && ChatModelMenu.telling(badges, counted: false, small: false).map(\.kind) == [.window]
              && ChatModelMenu.telling(badges, counted: true, small: true).map(\.kind) == [.window],
              "Beside the model's name its window stands only where the bar does not say it, or where it is too small")
    }

    /// Every ink reads on every ground it stands on.
    @MainActor private static func inkChecks() {
        /// A colour as it is drawn in an appearance, over another where it lets some of it through.
        func drawn(_ colour: NSColor, _ name: NSAppearance.Name, over ground: [CGFloat] = [1, 1, 1]) -> [CGFloat] {
            var parts: [CGFloat] = ground
            NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
                guard let plain = colour.usingColorSpace(.sRGB) else { return }
                let own = [plain.redComponent, plain.greenComponent, plain.blueComponent], alpha = plain.alphaComponent
                parts = zip(own, ground).map { $0 * alpha + $1 * (1 - alpha) }
            }
            return parts
        }
        func contrast(_ one: [CGFloat], _ other: [CGFloat]) -> CGFloat {
            func light(_ parts: [CGFloat]) -> CGFloat {
                zip(parts, [0.2126, 0.7152, 0.0722]).reduce(0) { $0 + ($1.0 <= 0.04045 ? $1.0 / 12.92 : pow(($1.0 + 0.055) / 1.055, 2.4)) * $1.1 }
            }
            let levels = [light(one), light(other)].sorted()
            return (levels[1] + 0.05) / (levels[0] + 0.05)
        }
        let grounds: [(String, NSColor)] = [("page", .textBackgroundColor), ("well", ChatColumn.wellColor), ("card", NSColor(ChatColumn.card)),
                                            ("card that asks", NSColor(ChatColumn.askingGround)), ("popover", NSColor(ChatLift.ground))]
        let inks: [(String, NSColor)] = [("secondary", ChatInk.secondaryColor), ("warning", ChatInk.warningColor), ("critical", ChatInk.criticalColor)]
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let weak = inks.flatMap { ink in
                grounds.compactMap { ground -> String? in
                    let under = drawn(ground.1, name, over: drawn(.textBackgroundColor, name))
                    let ratio = contrast(drawn(ink.1, name, over: under), under)
                    return ratio < 4.5 ? "\(ink.0) on \(ground.0) \(ratio)" : nil
                }
            }
            check(weak.isEmpty, "The grey, the warning colour and the red read on every ground in \(name == .aqua ? "light" : "dark")"
                  + (weak.isEmpty ? "" : ": \(weak)"))
        }
    }
}
