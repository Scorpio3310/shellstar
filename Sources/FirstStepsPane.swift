import AppKit
import SwiftUI

// The living piece of the app beside the First Steps: made up, and drawn with the app's own cards, rows, colours and star. Nobody types
// into it, and it runs neither a harness nor a model. What is chosen at the left shows in it at once.

struct FirstStepsPane: View {
    let state: PickerState
    let step: FirstStep
    @State private var high: CGFloat = 0

    var body: some View {
        Group {
            switch step {
            case .model, .place: FirstExample(state: state, place: step == .model ? .chat : state.firstPlace, capsule: step == .place)
            case .look: FirstReply(state: state)
            case .network: FirstNetworkPage(state: state)
            case .begin: FirstWindow(state: state)
            }
        }
        .environment(\.firstCell, FirstAsterView.cell(in: high))
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { high = $0 }
    }
}

extension EnvironmentValues {
    /// How large a cell of Aster is in the example (`FirstAsterView.cell`).
    @Entry var firstCell: CGFloat = 1
}

private extension View {
    /// In the column that a chat has in the app: no wider than there, in the middle, with the same room at its sides. In a wide window or
    /// in full screen the example would else go from one edge to the other, as no chat does.
    func firstColumn(margin: CGFloat = ChatColumn.margin) -> some View {
        frame(maxWidth: ChatColumn.width, alignment: .leading).padding(.horizontal, margin).frame(maxWidth: .infinity)
    }
}

/// The names that the example has in its field: what is chosen, or while that is missing what is suggested.
@MainActor struct FirstNames {
    var harness: String, model: String
    /// In memory, as the sign before its name says it in every field.
    var loaded = true
    /// `real`: as the window has them that comes next. Without a model there is none in it then, and no light of one.
    init(_ state: PickerState, real: Bool = false) {
        harness = state.harness.name
        if real, state.chosen.map(\.blocked) != false {
            (model, loaded) = ("Choose a Model", false)
            return
        }
        let chosen = state.chosen.flatMap { $0.blocked ? nil : $0.id }
        if chosen != nil { loaded = state.chosen?.loaded == true || state.chosen?.served == true }
        model = LooseChats.short(chosen ?? state.firstModel?.model?.name ?? FirstStepsLists.own(state.catalog)?.id ?? "Gemma-4-12B")
    }
}

/// Over the example, as over a chat: its name and where it works.
private struct FirstBar<End: View>: View {
    @ViewBuilder var end: End
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text("The total is a cent too high").fontWeight(.semibold)
                Text("coffee-store · main").font(.system(size: 11)).foregroundStyle(ChatInk.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            Text("Example").font(.system(size: 10.5)).foregroundStyle(ChatInk.secondary).padding(.horizontal, 7).padding(.vertical, 2)
                .overlay(Capsule(style: .circular).strokeBorder(.primary.opacity(0.18)))
            end
        }
        .font(.system(size: 13)).padding(.horizontal, 17).frame(height: FirstStepsView.head)
        .overlay(alignment: .bottom) { Rectangle().fill(ChatColumn.line).frame(height: 1) }
    }
}

/// Two words in a capsule, one of them chosen, as the bar over a chat has them. Here they only show.
private struct FirstCapsule: View {
    let words: [(symbol: String?, word: String)], chosen: Int
    var body: some View {
        HStack(spacing: 0) {
            ForEach(words.indices, id: \.self) { at in
                HStack(spacing: 5) {
                    if let symbol = words[at].symbol { Image(systemName: symbol) }
                    Text(words[at].word)
                }
                .font(.system(size: 12, weight: at == chosen ? .semibold : .regular)).foregroundStyle(at == chosen ? AnyShapeStyle(.primary) : AnyShapeStyle(ChatInk.secondary))
                .padding(.horizontal, 11).frame(height: 24)
                .background { if at == chosen { Capsule().fill(.primary.opacity(0.12)) } }
            }
        }
        .padding(2).overlay(Capsule(style: .circular).strokeBorder(.primary.opacity(0.18), lineWidth: 0.5)).fixedSize()
        .accessibilityElement(children: .ignore).accessibilityLabel(words[chosen].word)
    }
}

/// The field under the example, with what is chosen in it.
private struct FirstField: View {
    let names: FirstNames
    var hint: String, works = false
    @ViewBuilder private var sign: some View { if names.loaded { Circle().fill(.green) } else { Circle().strokeBorder(ChatInk.secondary, lineWidth: 1.2) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(hint).font(.system(size: 14)).foregroundStyle(ChatInk.secondary).padding(.horizontal, 14).padding(.top, 11).padding(.bottom, 9)
            HStack(spacing: 13) {
                Image(systemName: "plus")
                HStack(spacing: 5) { Image(systemName: "terminal").foregroundStyle(ChatInk.secondary); Text(names.harness) }
                HStack(spacing: 6) { sign.frame(width: 7, height: 7); Text(names.model).truncationMode(.middle) }
                Spacer(minLength: 0)
                Image(systemName: works ? "stop.fill" : "arrow.up").font(.system(size: works ? 9 : 13, weight: .bold))
                    .foregroundStyle(works ? AnyShapeStyle(ChatColumn.page) : AnyShapeStyle(.tertiary)).frame(width: 26, height: 26)
                    .background(works ? AnyShapeStyle(.primary) : AnyShapeStyle(ChatColumn.well), in: Circle())
            }
            .font(.system(size: 12.5)).padding(.leading, 14).padding(.trailing, 9).padding(.bottom, 9)
        }
        .lineLimit(1).chatLifted(radius: ChatRadius.composer)
        .accessibilityHidden(true)
    }
}

/// Aster on the field, at its right.
private struct FirstStar: View {
    let state: PickerState
    let scene: AsterScene
    @Environment(\.firstCell) private var cell
    var body: some View {
        FirstAster(scene: scene, moves: state.asterMoves, cell: cell).frame(width: CGFloat(AsterArt.wide) * cell, height: CGFloat(AsterArt.high) * cell)
            .opacity(state.aster ? 1 : 0).padding(.trailing, AsterPlace.end).frame(maxWidth: .infinity, alignment: .trailing).firstColumn().accessibilityHidden(true)
    }
}

// MARK: - 1 and 2: a chat with what is chosen

/// It reads, changes a file and asks, once, and waits as the app does. Deny and Allow Once go on from there.
struct FirstExample: View {
    enum Phase: Int { case reads, edits, asks, denied, runs, done }
    let state: PickerState
    let place: ChatSurface
    var capsule = false
    @State private var phase = Phase.reads
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.chatType) private var type

    var body: some View {
        let names = FirstNames(state)
        VStack(spacing: 0) {
            FirstBar { if capsule { FirstCapsule(words: [(nil, "Chat"), (nil, "Terminal")], chosen: place == .chat ? 0 : 1) } }
            if place == .chat { chat(names) } else { FirstTerminal(names: names, phase: phase) { phase = $0 } }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Example of a chat")
        // Once from the start for each harness. A picture of a chat that stands still stands at its question.
        .task(id: state.tool) {
            guard !still, state.asterMoves || !state.aster else { return phase = .asks }
            phase = .reads
            for (next, wait) in [(Phase.edits, 2.4), (.asks, 2.6)] {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                phase = next
            }
        }
        .task(id: phase == .runs) {
            guard phase == .runs else { return }
            try? await Task.sleep(for: .seconds(2.6))
            if !Task.isCancelled, phase == .runs { phase = .done }
        }
    }

    private func chat(_ names: FirstNames) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    Text("The total is a cent too high. Find out why and fix it.").font(type.wordsFont).lineSpacing(3)
                        .padding(.horizontal, 13).padding(.vertical, 8).background(ChatColumn.bubble, in: RoundedRectangle(cornerRadius: ChatRadius.bubble))
                        .padding(.leading, 60).frame(maxWidth: .infinity, alignment: .trailing)
                    say("I’ll look at how the cart adds up.")
                    if phase == .reads {
                        ChatStepLine(symbol: "doc.text", opens: false) { Text("Reading src/cart.js") }
                    } else {
                        ChatStepLine(symbol: "pencil", opens: false) {
                            HStack(spacing: 6) { Text("Read 2 files, edited cart.js"); Text("+1").foregroundStyle(ChatColumn.added); Text("−2").foregroundStyle(ChatColumn.removed) }.lineLimit(1)
                        }
                    }
                    switch phase {
                    case .reads, .edits: EmptyView()
                    case .asks: card
                    case .denied: say("I left the test out. The total is rounded once now.")
                    case .runs: ChatStepLine(symbol: "terminal", opens: false) { Text("Running npm test") }
                    case .done:
                        ChatStepLine(symbol: "checkmark", opens: false) { Text("npm test passed") }
                        say("The total is rounded once now, and all 14 tests pass.")
                    }
                }
                .firstColumn().padding(.top, ChatColumn.over).padding(.bottom, 10)
            }
            .scrollBounceBehavior(.basedOnSize).scrollEdgeEffectHidden(true, for: .top).clipped()
            FirstStar(state: state, scene: [.reads: .reads, .edits: .edits, .asks: .asks, .denied: .rest, .runs: .runs, .done: .done][phase] ?? .rest)
            FirstField(names: names, hint: phase == .asks ? "Tell \(names.harness) what to do instead…" : "Add a message for \(names.harness)…", works: phase != .denied && phase != .done).firstColumn().padding(.bottom, 14)
        }
    }
    private func say(_ words: String) -> some View { Text(words).font(type.wordsFont).lineSpacing(4).fixedSize(horizontal: false, vertical: true) }
    private var card: some View {
        ChatAskingCard(symbol: "bell.fill", title: "Run this command?") {
            Text("$ npm test").font(type.codeFont).padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                .background(ChatColumn.well, in: RoundedRectangle(cornerRadius: ChatRadius.well, style: .continuous))
        } leading: {
            Button("Deny") { phase = .denied }
        } trailing: {
            Button("Allow Once") { phase = .runs }.buttonStyle(.borderedProminent)
        }
    }
}

/// The same chat on the harness's own screen, in the terminal's colours and in plain words, as no harness's screen is copied here.
struct FirstTerminal: View {
    let names: FirstNames
    let phase: FirstExample.Phase
    let answer: (FirstExample.Phase) -> Void
    @Environment(\.colorScheme) private var scheme

    /// A line in pieces, each with its place in the palette. Nil: the text's own.
    typealias Line = [(words: String, ink: Int?)]
    static func lines(_ names: FirstNames, _ phase: FirstExample.Phase) -> [Line] {
        let red = 1, green = 2, blue = 4, violet = 5, grey = 8, dot: (String, Int?) = ("• ", violet)
        var lines: [Line] = [[("\(names.harness) · \(names.model) · ~/Sites/coffee-store", grey)], [], [("› ", blue), ("The total is a cent too high. Find out why and fix it.", nil)], [],
                             [dot, ("I’ll look at how the cart adds up.", nil)], [], [dot, ("Read ", nil), ("src/cart.js", blue)]]
        if phase != .reads {
            lines += [[], [dot, ("Edit ", nil), ("src/cart.js", blue)], [("  - const sum = lines.map(roundLine)", red)], [("  - return round(add(sum))", red)], [("  + return round(add(lines))", green)]]
        }
        switch phase {
        case .reads, .edits: break
        case .asks: lines += [[], [("Run npm test?", nil)], [("› 1. Yes", blue)], [("  2. No, and say what to do instead", nil)]]
        case .denied: lines += [[], [dot, ("I left the test out. The total is rounded once now.", nil)]]
        case .runs: lines += [[], [dot, ("Run ", nil), ("npm test", blue)]]
        case .done: lines += [[], [dot, ("Run ", nil), ("npm test", blue)], [("  14 passed", green)], [], [dot, ("The total is rounded once now, and all 14 tests pass.", nil)]]
        }
        return lines
    }

    var body: some View {
        let theme = TerminalTheme.of(dark: scheme == .dark), lines = Self.lines(names, phase)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(lines.indices, id: \.self) { at in
                    let words = lines[at].reduce(Text(at == 0 || lines[at].isEmpty ? " " : "").font(.system(size: 1))) { all, piece in
                        Text("\(all)\(Text(piece.words).foregroundStyle(Color(nsColor: TerminalTheme.color(piece.ink.map { theme.palette[$0] } ?? theme.text))))")
                    }
                    words.fixedSize(horizontal: false, vertical: true).frame(minHeight: 19, alignment: .leading)
                }
                if phase == .asks {
                    HStack(spacing: 8) { Button("Yes") { answer(.runs) }; Button("No") { answer(.denied) } }.controlSize(.small).padding(.top, 12)
                }
            }
            .font(.system(size: 12.5, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 15)
        }
        .scrollBounceBehavior(.basedOnSize).scrollEdgeEffectHidden(true, for: .top).clipped()
        // Not under the bar over it.
        .background(Color(nsColor: TerminalTheme.color(theme.background)), ignoresSafeAreaEdges: [])
        .accessibilityElement(children: .contain).accessibilityLabel("Example of a chat in its terminal")
    }
}

// MARK: - 3: a reply in the style chosen

private struct FirstReply: View {
    let state: PickerState
    @Environment(\.chatType) private var type

    var body: some View {
        let names = FirstNames(state)
        VStack(spacing: 0) {
            FirstBar {}
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    Text("What was it?").font(type.wordsFont).padding(.horizontal, 13).padding(.vertical, 8)
                        .background(ChatColumn.bubble, in: RoundedRectangle(cornerRadius: ChatRadius.bubble)).frame(maxWidth: .infinity, alignment: .trailing)
                    ChatMarkdownView(text: ReadingSettings.sample).environment(\.chatPictured, true)
                }
                .firstColumn().padding(.top, ChatColumn.over).padding(.bottom, 10)
            }
            .scrollBounceBehavior(.basedOnSize).scrollEdgeEffectHidden(true, for: .top).clipped()
            FirstStar(state: state, scene: state.firstSteps.acts)
            FirstField(names: names, hint: "Add a message for \(names.harness)…").firstColumn().padding(.bottom, 14)
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Example of a reply")
    }
}

// MARK: - 4: a chat's Network page

private struct FirstNetworkPage: View {
    let state: PickerState
    /// The site that was stopped, allowed in the example.
    @State private var allowed = false

    var body: some View {
        let held = state.network.newChat.blocked && state.firstOutside != nil, blocked = state.network.newChat.blocked, sites = allowed ? 2 : 1
        // A harness whose chats share one program has no single sites.
        let single = !NetworkGateway.harnesses.contains(state.tool)
        VStack(spacing: 0) {
            HStack {
                FirstCapsule(words: [("globe", "Browser"), ("arrow.up.arrow.down.circle", "Network")], chosen: 1)
                Spacer()
                Text("Example").font(.system(size: 10.5)).foregroundStyle(ChatInk.secondary).padding(.horizontal, 7).padding(.vertical, 2).overlay(Capsule(style: .circular).strokeBorder(.primary.opacity(0.18)))
            }
            .padding(.horizontal, 17).frame(height: FirstStepsView.head).overlay(alignment: .bottom) { Rectangle().fill(ChatColumn.line).frame(height: 1) }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(held ? "No chat starts" : blocked && !single ? "The internet is blocked" : blocked ? sites == 1 ? "Only registry.npmjs.org can be reached" : "Only 2 sites can be reached" : "2 sites were reached").font(.system(size: 16, weight: .semibold))
                    Text(held ? "What you chose can’t be kept off the internet, and with Block Internet on it doesn’t start." : blocked && !single ? "Only this Mac and the model on it can be reached. 1 attempt was stopped." : blocked ? "You allowed \(sites == 1 ? "it" : "them") in coffee-store, until you take \(sites == 1 ? "it" : "them") back." + (sites == 1 ? " 1 attempt was stopped." : "")
                         : NetBytes.both(sent: 3_000, received: 564_000) + "." + (state.firstElsewhere != nil ? "" : state.firstOutside.map { if case .model = $0 { "" } else { " The model runs on this Mac." } } ?? " The model runs on this Mac."))
                        .foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 2).padding(.bottom, 13)
                    VStack(spacing: 0) {
                        NetworkSwitch(title: "Block Internet", line: NetworkWords.block(on: blocked, wait: nil, place: nil, allowed: blocked && single ? sites : 0, harness: state.tool), on: blocked) { _ in }
                        if blocked {
                            Divider().padding(.leading, 12)
                            NetworkSwitch(title: "Local Network", line: NetworkWords.lan(on: false, blocked: true), on: false) { _ in }
                        }
                    }
                    .networkGroup().allowsHitTesting(false)
                    if held {} else if blocked {
                        if single {
                        heading("Your Sites", nil, "")
                        VStack(spacing: 0) {
                            site("registry.npmjs.org", "Allowed · coffee-store", mark: true) {}
                            if allowed { Divider().padding(.leading, 12); site("zod.dev", "Allowed · coffee-store", mark: true) {} }
                        }
                        .networkGroup()
                        }
                        if !allowed {
                            heading("Stopped", "hand.raised", "1 site")
                            VStack(spacing: 0) { site("zod.dev", "\(reader) wanted to read a page") { if single { Button("Allow…") { allowed = true }.controlSize(.small) } } }.networkGroup()
                        }
                    } else {
                        heading("Went Out", "arrow.up.right", "2 sites")
                        VStack(spacing: 0) {
                            site("registry.npmjs.org", "npm view · " + NetBytes.both(sent: 2_000, received: 468_000)) {}
                            Divider().padding(.leading, 12)
                            site("zod.dev", "\(reader) read a page · " + NetBytes.both(sent: 1_000, received: 96_000)) {}
                        }
                        .networkGroup()
                    }
                }
                .font(.system(size: 13)).firstColumn(margin: 18).padding(.vertical, 14)
            }
            .scrollBounceBehavior(.basedOnSize).scrollEdgeEffectHidden(true, for: .top).clipped()
        }
        .onChange(of: blocked) { allowed = false }
        .accessibilityElement(children: .contain).accessibilityLabel("Example of a chat’s Network page")
    }
    private var reader: String { state.tool == Harness.standard ? "WebFetch" : "curl" }

    private func heading(_ title: String, _ symbol: String?, _ count: String) -> some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol) }
            Text(title).fontWeight(.semibold)
            Spacer(minLength: 0)
            Text(count)
        }
        .font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary).padding(.horizontal, 2).padding(.top, 14).padding(.bottom, 6)
    }
    private func site(_ name: String, _ line: String, mark: Bool = false, @ViewBuilder _ end: () -> some View) -> some View {
        HStack(spacing: 9) {
            if mark { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                Text(line).font(.system(size: 11.5)).foregroundStyle(ChatInk.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            end()
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

// MARK: - 5: the window that comes

/// A small picture of the window, with the field to begin in or a folder open.
private struct FirstWindow: View {
    let state: PickerState
    static let size = CGSize(width: 700, height: 520)

    var body: some View {
        let folder = state.firstSteps.begins == .folder
        VStack(spacing: 14) {
            Color.clear.aspectRatio(Self.size.width / Self.size.height, contentMode: .fit).frame(maxWidth: 640)
                .overlay {
                    GeometryReader { room in
                        picture(folder).frame(width: Self.size.width, height: Self.size.height)
                            .scaleEffect(room.size.width / Self.size.width, anchor: .topLeading)
                    }
                }
                .shadow(color: .black.opacity(0.28), radius: 18, y: 8)
            Text(folder ? "Your window, with a made-up folder open." : "Your window, where a new chat begins.").font(.system(size: 12)).foregroundStyle(ChatInk.secondary)
        }
        .padding(.horizontal, 20).frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore).accessibilityLabel(folder ? "A picture of your window, with a made-up folder open and a chat under its name" : "A picture of your window, with Chats chosen and the field to begin in")
    }

    private func row(_ symbol: String, _ name: String, chosen: Bool) -> some View {
        HStack(spacing: 8) { Image(systemName: symbol).frame(width: 16); Text(name).fontWeight(.semibold); Spacer(); if chosen { Image(systemName: "plus") } }
            .foregroundStyle(chosen ? AnyShapeStyle(.primary) : AnyShapeStyle(ChatInk.secondary)).padding(.horizontal, 9).frame(height: 30)
            .background { if chosen { RoundedRectangle(cornerRadius: 7).fill(.primary.opacity(0.1)) } }
    }
    private func picture(_ folder: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous), names = FirstNames(state, real: true)
        let hint = !ChatSurface.begins(state.tool) ? "The first message is written in its terminal" : folder ? "Write a task, / for commands, @ for files" : "Ask anything"
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) { ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 12, height: 12) } }.padding(.leading, 4).frame(height: 48)
                HStack(spacing: 6) { Image(systemName: "magnifyingglass"); Text("Search"); Spacer() }.foregroundStyle(ChatInk.secondary).padding(.horizontal, 9).frame(height: 27)
                    .background(.primary.opacity(0.07), in: Capsule()).padding(.bottom, 9)
                // Where each of the two stands: a plain chat under Chats, and a folder's chats under its name.
                row(LooseChats.symbol, "Chats", chosen: !folder)
                if folder {
                    row("folder", "coffee-store", chosen: true)
                    Text("The total is a cent too high").padding(.leading, 33).frame(height: 28)
                }
                Spacer()
                Label("Open Folder…", systemImage: "plus.circle").foregroundStyle(ChatInk.secondary).padding(.leading, 5).padding(.bottom, 13)
            }
            .padding(.horizontal, 10).frame(width: 200).background(FirstStepsView.ground)
            Rectangle().fill(ChatColumn.line).frame(width: 1)
            VStack(alignment: .leading, spacing: 0) {
                Spacer().frame(height: 130)
                Text(folder ? "New chat in coffee-store" : "What would you like to do?").font(.system(size: 22, weight: .semibold)).frame(maxWidth: .infinity, alignment: folder ? .center : .leading).padding(.horizontal, 22).padding(.bottom, 14)
                FirstField(names: names, hint: hint).padding(.horizontal, 16).padding(.bottom, 16)
                if !folder { Text("Or work in a folder").fontWeight(.semibold).padding(.horizontal, 30).padding(.top, 10) }
                Spacer()
            }
            .frame(maxWidth: .infinity).background(ChatColumn.page)
        }
        .font(.system(size: 13)).lineLimit(1)
        .clipShape(shape).overlay(shape.strokeBorder(.primary.opacity(0.16)))
    }
}

// MARK: - Aster

/// Aster on its own, doing what it is told, larger than over a composer: here the person meets it. It moves as it does there: Core Animation is given
/// all of it once, and nothing goes on where nobody sees it.
final class FirstAsterView: NSView {
    /// A cell's width in points in an example so high: whole points, so that every screen shows even cells, and in a low window the
    /// size it has over a small composer, as the words need the room.
    static func cell(in high: CGFloat) -> CGFloat { high >= 560 ? 2 : 1 }
    var cell: CGFloat = 1 {
        didSet {
            guard cell != oldValue else { return }
            setFrameSize(intrinsicContentSize)
            star.frame = bounds
            invalidateIntrinsicContentSize()
            play()
        }
    }
    var scene = AsterScene.rest { didSet { if scene != oldValue { play(again: true) } } }
    /// Settings › Chats › Let Aster Move.
    var moves = true { didSet { if moves != oldValue { play() } } }
    var wishes: @MainActor () -> AsterView.Wishes = { .now }
    var seen: @MainActor (NSWindow) -> Bool = { $0.occlusionState.contains(.visible) }
    private(set) var parts: [AsterPart.Name: AsterView.Part] = [:]
    private var run: AsterRun?, pictures: [AsterPicture: CGImage] = [:], ink = AsterInk(dark: false)
    private var watchers: [(NotificationCenter, NSObjectProtocol)] = []
    private let star = CALayer()

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: AsterArt.wide, height: AsterArt.high))
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        setAccessibilityElement(false)
        star.masksToBounds = true
        star.frame = bounds
        layer?.addSublayer(star)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not from a nib") }
    override var intrinsicContentSize: NSSize { NSSize(width: CGFloat(AsterArt.wide) * cell, height: CGFloat(AsterArt.high) * cell) }
    override func isAccessibilityElement() -> Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for (center, watcher) in watchers { center.removeObserver(watcher) }
        watchers = []
        guard let window else { return }
        let changed: @Sendable (Notification) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.play() } }
        for (center, name, object) in [(NSWorkspace.shared.notificationCenter, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, nil),
                                       (NotificationCenter.default, .NSProcessInfoPowerStateDidChange, nil),
                                       (NotificationCenter.default, NSWindow.didChangeOcclusionStateNotification, window)] as [(NotificationCenter, Notification.Name, NSWindow?)] {
            watchers.append((center, center.addObserver(forName: name, object: object, queue: .main, using: changed)))
        }
        play()
    }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); play() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); play() }

    /// Shows it as it is now, and gives Core Animation how it goes on. `again`: another act begins, after the one before.
    private func play(again: Bool = false) {
        guard let window else { return }
        let wish = wishes(), next = AsterInk.of(effectiveAppearance, strong: wish.strong), dense = window.backingScaleFactor, pixels = max(1, Int((cell * dense).rounded()))
        if next != ink { (ink, pictures) = (next, [:]) }
        let now = CACurrentMediaTime()
        guard seen(window), !wish.still, moves else {
            run = nil
            return lay([], AsterFilm.tracks(from: 0, to: 0, pixels: pixels) { [scene] _ in AsterMotion.still(scene) }.map { ($0, 0) }, 0, dense)
        }
        let going = again || run?.scene != scene ? run.map { AsterRun(scene, after: $0, now: now) } ?? AsterRun(scene, begun: now) : run ?? AsterRun(scene, begun: now)
        run = going
        let reel = AsterFilm.reel(going, from: now, pixels: pixels)
        lay(reel.once, reel.after, reel.ends, dense)
    }
    private func lay(_ once: [AsterTrack], _ after: [(track: AsterTrack, long: Double)], _ ends: Double, _ dense: CGFloat) {
        let (next, order) = AsterView.lay(once, after, ends, on: parts, cell: cell, dense: dense, from: { _ in 0 }) { picture in
            if pictures[picture] == nil { pictures[picture] = AsterArt.cells(picture).image(ink) }
            return pictures[picture]
        }
        parts = next
        star.sublayers = order.compactMap { next[$0]?.outer }
    }
}

struct FirstAster: NSViewRepresentable {
    var scene: AsterScene
    var moves = true
    var cell: CGFloat = 1
    func makeNSView(context: Context) -> FirstAsterView { FirstAsterView() }
    func updateNSView(_ view: FirstAsterView, context: Context) { (view.cell, view.moves, view.scene) = (cell, moves, scene) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FirstAsterView, context: Context) -> CGSize? { nsView.intrinsicContentSize }
}
