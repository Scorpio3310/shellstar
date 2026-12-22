import AppKit
import SwiftUI

/// The sheets that show what a check printed: Keep as Benchmark Task, Check After Each Turn, the merge's Run Check and a
/// kept task that is tried again. In a window as small as it gets, and with a long output, the reason is whole, nothing
/// lies on anything else, and the buttons are in the sheet. Measured in windows that are never shown.
/// SHELLSTAR_TEST_ONLY=sheetroom runs these alone.
extension Tests {
    /// Sixty lines, some of them wider than the sheet.
    static let longCheckOutput = (1 ... 58).map { $0 % 9 == 0 ? " ✓ src/lib/cart.test.ts > takes the code off \($0) times, " + String(repeating: "and once more ", count: 12) : " ✓ src/lib/cart.test.ts > case \($0)" }
        .joined(separator: "\n") + "\n × src/lib/codes.test.ts > refuses codes that have ended\n Tests  1 failed | 58 passed (59)"

    static func sheetRooms() async throws {
        enhancedAccessibility(true)
        defer { enhancedAccessibility(false) }
        let why = OwnRefusal("Not kept: the check doesn't pass in the benchmark", "Its sandbox has no network. And the copy leaves out .env and 2 more.", output: longCheckOutput)
        let test = ProjectCheck(command: "npm test", tries: 3), failed = CheckRun(test, state: .failed(1), took: 12, output: longCheckOutput)
        // Under the toolbar of the smallest window and of the standard one; and with no window to ask.
        for room in [LauncherLayout.minimum.height - 52, LauncherLayout.standard.height - 52, CGFloat.infinity] {
            let editor = KeepTaskEditor(project: "/p/coffee-store", title: "Refuse codes that have ended", check: test, earlier: true, port: .init(
                words: { _ in "Fix it." }, changed: { _ in [] }, needs: { [] }, size: { _ in 0 }, keep: { _, _, _ in .stopped }, count: { 1 }))
            editor.show(.refused(why))
            try await sheetFits("Keep", KeepTaskSheet(editor: editor, room: room), room, says: [why.title, why.text], buttons: ["Back", "Close"])

            let check = CheckEditor(path: "/p/coffee-store", saved: test, port: .init(trusted: { true }, fence: { .open }, runner: CheckRunner(environment: [:])))
            check.show(failed)
            try await sheetFits("Check", CheckSheet(editor: check, project: "coffee-store", room: room), room, says: ["1 failed in 12 s", "Stop After", CheckSheet.title], buttons: ["Try Now", "Remove", "Cancel", "Save"])

            // A task tried again, as the benchmark's window has it.
            try await sheetFits("Try Again", SheetRoom(height: room) { OwnTrialView(phase: .refused(why), again: true).padding(18) }.frame(width: KeepTaskSheet.width), room,
                                says: [why.title, why.text], buttons: ["Close"])

            // After a merge, in the merge's own sheet.
            let shop = GitPlace(top: "/p/coffee-store", data: "/p/coffee-store/.git", common: "/p/coffee-store/.git")
            var chat = GitChat(folder: "/p/coffee-store-fix")
            chat.named = "coffee-store"
            chat.runCheck = { _ in
                let merged = CheckEditor(path: shop.top, saved: test, port: .init(trusted: { true }, fence: { .open }, runner: CheckRunner(environment: [:])))
                merged.show(failed)
                return merged
            }
            let merge = MergeModel(chat, work: GitWork(tool: "/usr/bin/false", shell: ChatShell(path: "/bin/sh", flags: []), environment: [:]))
            merge.show(.done(GitMergeTry(from: shop, into: shop, branch: "fix", target: "main", tip: "3f2a91c", base: "81c0d2e", commits: 1, files: 1, finding: .clean(tree: "")), before: "81c0d2e"))
            try await sheetFits("Merge", MergeSheet(model: merge, room: room), room, says: ["1 failed in 12 s"], buttons: ["Run Check", "Done"], first: "Run Check")
        }

        // A short output is no box with empty lines, and nothing to open.
        let short = NSHostingView(rootView: ChatOutputView(output: "1 failed", tail: true, yields: true).frame(width: 500)).fittingSize.height
        check(short < 72, "One line has a box of one line: \(short)")
        // In the chat it is as it was.
        let column = [longCheckOutput, "1 failed"].map { NSHostingView(rootView: ChatOutputView(output: $0, tail: true).frame(width: 500)).fittingSize.height }
        check(column[0] > 240 && column[0] < 290 && column[1] < 72, "In a chat the box is as tall as before: \(column)")
    }

    /// `sheet` folded, opened and folded again: all of `says` and `buttons` whole, inside, and on nothing else.
    private static func sheetFits(_ name: String, _ sheet: some View, _ room: CGFloat, says: [String], buttons: [String], first: String? = nil) async throws {
        let hosting = NSHostingView(rootView: sheet)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: hosting.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        defer { window.contentView = nil; window.close() }
        // As a sheet's window does, it takes the size of what is in it.
        func fit() async throws {
            try await settle(window)
            window.setContentSize(hosting.fittingSize)
            try await settle(window)
        }
        try await fit()
        if let first {
            check(elements(window).first { $0.role == "AXButton" && $0.text == first }?.press() == true, "\(name): \(first) is there")
            try await fit()
        }
        func look(_ state: String, _ fold: String) -> CGFloat {
            let all = elements(window), bounds = window.frame.insetBy(dx: -0.5, dy: -0.5), at = "\(name), \(state), \(room) points"
            check(window.frame.height <= room + 0.5, "\(at): the sheet is no taller than its window: \(window.frame.height)")
            var found: [(name: String, frame: NSRect)] = []
            for words in says {
                let place = all.first { $0.role != "AXButton" && $0.text.contains(words) && $0.frame.height > 0 }
                check(place != nil, "\(at): it says \(words)")
                // Both parts of a reason may be one element.
                if let place, !found.contains(where: { $0.frame == place.frame }) { found.append((words, place.frame)) }
            }
            for button in buttons + [fold] {
                let place = all.first { $0.role == "AXButton" && ($0.text == button || button.hasSuffix("…") && $0.text.hasPrefix(button.dropLast())) }
                check(place?.enabled == true, "\(at): \(button) is there")
                if let place { found.append((button, place.frame)) }
            }
            let boxes = hosting.descendants.compactMap { $0 as? NSScrollView }.filter { $0.documentView.map { $0.frame.height > 60 } == true }
                .map { window.convertToScreen($0.convert($0.bounds, to: nil)) }
            check(boxes.count == 1 && boxes.allSatisfy { $0.height >= 62 }, "\(at): the output is there, three lines of it at least: \(boxes)")
            found += boxes.map { ("the output", $0) }
            for (index, one) in found.enumerated() {
                check(bounds.contains(one.frame), "\(at): \(one.name) is in the sheet: \(one.frame) in \(window.frame)")
                for other in found[(index + 1)...] {
                    let common = one.frame.intersection(other.frame)
                    check(common.isNull || common.width < 1 || common.height < 1, "\(at): \(one.name) and \(other.name) lie on each other: \(one.frame), \(other.frame)")
                }
            }
            return boxes.first?.height ?? 0
        }
        func turn(_ button: String) async throws {
            check(elements(window).first { $0.role == "AXButton" && $0.text.hasPrefix(button) }?.press() == true, "\(name): \(button) can be pressed")
            try await fit()
        }
        let folded = look("folded", "Show All 60 Lines")
        try await turn("Show All")
        let opened = look("opened", "Show Less")
        check(room < 500 ? opened >= folded : opened > folded + 100, "\(name), \(room) points: Show All makes the box taller where there is room: \(folded), \(opened)")
        try await turn("Show Less")
        check(abs(look("folded again", "Show All 60 Lines") - folded) < 1, "\(name): Show Less makes it as it was")
    }
}
