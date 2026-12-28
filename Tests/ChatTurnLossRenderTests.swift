import AppKit
import SwiftUI

/// The row under a reply with what its time went to, in every case and three widths, with made-up content: SHELLSTAR_RENDER_ONLY=whyslow
/// Tests/render.sh puts them in build/whyslow. The narrow ones say less, and none has a second line.
extension Tests {
    /// Each case of the pictures: what the turn was, and what is known of it.
    private static let lossCases: [(name: String, took: TimeInterval, stop: ChatTurn.Stop, headed: Bool, loss: ChatTurnLoss?)] = [
        ("Read again, after another effort", 161, .endTurn, false, ChatTurnLoss(cause: .read, seconds: 108, change: .effort, tokens: 40_800, engine: "oMLX")),
        ("Ollama had let the model go", 186, .endTurn, false, ChatTurnLoss(cause: .loadedAndRead, seconds: 130, about: true, engine: "Ollama")),
        ("oMLX loaded the model", 109, .endTurn, false, ChatTurnLoss(cause: .loaded, seconds: 72, engine: "oMLX")),
        ("Compacted by itself, under \"Worked for …\"", 724, .endTurn, true, ChatTurnLoss(cause: .compacted, seconds: 100)),
        ("Another chat was first", 48, .endTurn, false, ChatTurnLoss(cause: .waited("the-very-long-name-of-a-shop-with-a-garden"), seconds: 200)),
        ("Stopped while it read", 124, .cancelled, false, ChatTurnLoss(cause: .read, seconds: 118, tokens: 42_900, engine: "oMLX")),
        ("No cause is known", 132, .endTurn, false, nil),
    ]
    /// The rows of those cases, one conversation with a turn for each.
    @MainActor static func lossTalk() -> ChatSessionController {
        let began = Date(timeIntervalSince1970: 1_797_863_520)
        let talk = ChatSessionController(harness: "claude", folder: "/p/coffee-store", model: large) { _ in FakeChatEngine() }
        talk.load(ChatHistory(turns: lossCases.enumerated().map { index, made in
            ChatTurn(id: "t\(index)", items: [ChatItem(id: "u\(index)", content: .user(ChatUserMessage(text: "Go on")))], stop: made.stop,
                     began: began + Double(index) * 900, ended: began + Double(index) * 900 + made.took)
        }))
        for (index, made) in lossCases.enumerated() { talk.meter.figures["t\(index)"] = ChatTurnFigures(firstToken: 40, generation: 38, output: 1204, loss: made.loss) }
        return talk
    }
    @MainActor static func renderLoss(_ store: Store) throws {
        _ = NSApplication.shared
        let state = PickerState(store: store, handoff: { _ in }, chats: { _ in [] }, fetch: { _, _ in Catalog(state: .timeout) }, services: inert), chat = OpenChat.still(folder: "/p/coffee-store", model: large, phase: .running), talk = lossTalk()
        for (end, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            for width in [680.0, 480, 366] {
                let view = VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(lossCases.enumerated()), id: \.offset) { index, made in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(made.name).font(.system(size: 10)).foregroundStyle(.tertiary)
                            ChatReplyFooter(conversation: talk, turn: "t\(index)", words: "Done.", shown: true, headed: made.headed, more: ChatKeepMenu(state: state, chat: chat, conversation: talk, turn: "t\(index)"))
                        }
                    }
                }
                .frame(width: width, alignment: .leading).padding(20).background(ChatColumn.page).environment(\.appearsActive, true)
                let host = NSHostingView(rootView: view), size = host.fittingSize
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: name)
                window.isReleasedWhenClosed = false
                window.contentView = host
                for _ in 0 ..< 3 { host.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1)); window.displayIfNeeded() }
                guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                                 hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return check(false, "A picture has room") }
                rep.size = size
                window.effectiveAppearance.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: rep) }
                let folder = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("build/whyslow")
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("rows-\(Int(width))-\(end).png"))
                window.contentView = nil
                window.close()
            }
        }
    }
    /// One line always: the row is as high as the one that says nothing, at every width.
    @MainActor static func lossHeights() {
        let talk = lossTalk()
        func height(_ index: Int, _ width: CGFloat) -> CGFloat {
            NSHostingView(rootView: ChatReplyFooter(conversation: talk, turn: "t\(index)", words: "Done.", shown: true, headed: lossCases[index].headed).frame(width: width)).fittingSize.height
        }
        let plain = height(lossCases.count - 1, 680)
        let odd = lossCases.indices.flatMap { index in [680, 480, 366, 220].filter { height(index, $0) != plain }.map { "\(lossCases[index].name) at \($0)" } }
        check(plain > 0 && odd.isEmpty, "The row has one line at every width: \(odd)")
    }
}
