import SwiftUI
import AppKit

// The section Reading of Settings › Appearance: one short reply as a chat would show it, a tile for each style of the model's words under it,
// and under those what belongs to Your Own while that is the style (ThemeSettings.swift).

enum ReadingSettings {
    static let section = "Reading"
    /// What the choice is kept as, in a file of its own.
    static let file = "reading"
    /// And the colours of Your Own (`ChatInks.text`).
    static let inks = "reading-colours"

    static let row = SettingText(id: file, pane: .appearance, section: section, title: section,
                                 detail: "How the model's words look in the Chat view.",
                                 help: "All have the same room between the parts, so a change moves little. Open chats follow at once. Their size is Settings › Appearance › Text Size, or ⌘+ and ⌘−.",
                                 keywords: ["font", "text", "style", "spacing", "line height", "density", "compact", "colour", "color", "readability", "headings", "Markdown", "code",
                                            "theme", "themes", "JSON", "import", "column width", "highlighter", "bold", "links", "contrast", "chats"] + ChatReading.allCases.map(\.name))

    /// The reply in the preview. Made up.
    static let sample = """
        ### What was wrong

        - **The total was a cent too high.**
          Each line was rounded in `orderTotal`, and then the sum. Now it is rounded once.
        - **Two smaller things:**
          - `ROAST3` is `ROAST5` now.
          - The test is in [cart.js](https://example.com/cart.js).
        """
}

extension ChatReading {
    var name: String {
        switch self {
        case .plain: "Plain"
        case .colour: "Colour"
        case .marker: "Marker"
        case .ink: "Ink"
        case .paper: "Paper"
        case .own: "Your Own"
        }
    }
    /// What it is, in a line.
    var line: String {
        switch self {
        case .plain: "One ink, code on a soft ground."
        case .colour: "Headings and code in colour, as in a terminal."
        case .marker: "One ink. Colour lies behind the words, as from a highlighter."
        case .ink: "One ink. Weight, lines and frames say it."
        case .paper: "A warm page and brown inks, as in a book."
        case .own: "Your colours, and in a file your fonts, sizes and spacing too."
        }
    }
}

/// The row: the preview, the tiles, a line on the chosen one, and what belongs to Your Own.
struct ReadingSettingLine: View {
    let state: PickerState
    let text: SettingText
    @Environment(\.colorScheme) private var scheme
    /// The look whose colours are shown and changed: the window's, until the other one is chosen.
    @State private var look: ColorScheme?

    var body: some View {
        let own = state.reading == .own, shown = own ? look ?? scheme : scheme
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(text.title)
                Text(text.detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .help(text.help)
            ReadingPreview(reading: state.reading, own: state.ownTheme).environment(\.colorScheme, shown).padding(.top, 11)
            ReadingTiles(chosen: state.reading, own: state.ownTheme, look: shown, choose: state.setReading).padding(.top, 12)
            Text(state.reading.line).font(.system(size: 12)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity).multilineTextAlignment(.center).padding(.top, 11)
                .accessibilityHidden(true)
            if own {
                Divider().padding(.top, 10)
                ThemeSettings(state: state, look: Binding(get: { look ?? scheme }, set: { look = $0 })).padding(.top, 9)
            }
        }
        .padding(.vertical, 2)
        .task(id: own) { if own { await state.watchingThemes() } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text.title)
    }
}

/// The reply as a chat has it, a little smaller, over the row's whole width.
struct ReadingPreview: View {
    let reading: ChatReading
    let own: ChatTheme
    /// The size of its words, and how tall it is where they have room.
    static let words: CGFloat = 12, tall: CGFloat = 178

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        // As tall as the tallest of the styles, so that nothing under it moves as another is chosen. In Plain the lines break as in all whose code
        // has a ground, and in Colour as in the others.
        ZStack(alignment: .topLeading) {
            reply(.plain).hidden()
            reply(.colour).hidden()
            reply(reading)
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        // A chat's text asks for its column's width where it is given none: without a least width of its own the whole window would be wider than it is.
        .frame(minWidth: 0, idealWidth: 420, maxWidth: .infinity, minHeight: Self.tall, alignment: .topLeading)
        .background(ChatColumn.page, in: shape)
        .overlay { shape.strokeBorder(ChatColumn.line) }
        // The page is the style's too.
        .environment(\.chatType, ChatType(words: Self.words, theme: .of(reading, own: own)))
        .accessibilityHidden(true)
    }
    private func reply(_ reading: ChatReading) -> some View {
        // A theme that has a title of its own shows one.
        ChatMarkdownView(text: (ChatTheme.of(reading, own: own).look.titled ? "# The order’s total\n\n" : "") + ReadingSettings.sample)
            .environment(\.chatType, ChatType(words: Self.words, theme: .of(reading, own: own)))
            .environment(\.chatPictured, true)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The styles to choose from, each a small picture of itself with its name under it. A click chooses one, and so do the arrow keys once Tab has
/// come to them, which stops here once. Where they don't fit side by side they stand in two rows.
struct ReadingTiles: View {
    var styles = ChatReading.allCases
    let chosen: ChatReading
    var own = ChatTheme.standard
    /// The look they are shown in, where it isn't the window's.
    var look: ColorScheme?
    let choose: (ChatReading) -> Void
    @FocusState private var keyed: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ReadingTileRows {
            ForEach(styles, id: \.self) { style in
                Button { choose(style) } label: {
                    VStack(spacing: 6) {
                        ReadingTile(look: ChatTheme.of(style, own: own).look, chosen: style == chosen, keyed: keyed && style == chosen)
                            // Only Your Own shows the look whose colours are being chosen.
                            .environment(\.colorScheme, style == .own ? look ?? scheme : scheme)
                            .environment(\.chatType, ChatType(theme: .of(style, own: own)))
                        Text(style.name).font(.system(size: 11.5, weight: style == chosen ? .semibold : .regular)).foregroundStyle(style == chosen ? .primary : .secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help(style.line)
                .accessibilityLabel(style.name + ". " + style.line)
                .accessibilityAddTraits(style == chosen ? .isSelected : [])
            }
        }
        .focusable(interactions: .edit)
        .focused($keyed)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat]) { press in
            guard let next = Self.chosen(by: press.key, from: chosen, of: styles) else { return .ignored }
            if next != chosen { choose(next) }
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Style")
    }

    /// What an arrow key chooses: the one before or after, in their order. At an end it stays.
    static func chosen<One: Equatable>(by key: KeyEquivalent, from now: One, of all: [One]) -> One? {
        let step: Int
        switch key {
        case .leftArrow, .upArrow: step = -1
        case .rightArrow, .downArrow: step = 1
        default: return nil
        }
        guard let at = all.firstIndex(of: now) else { return step > 0 ? all.first : all.last }
        return all[min(max(0, at + step), all.count - 1)]
    }
}

/// The tiles side by side, all as wide, or in two rows where one would be too narrow for its words.
private struct ReadingTileRows: Layout {
    static let gap: CGFloat = 9, between: CGFloat = 10, least: CGFloat = 67

    private func places(_ width: CGFloat, _ tiles: Subviews) -> (frames: [CGRect], height: CGFloat) {
        guard !tiles.isEmpty else { return ([], 0) }
        func wide(_ columns: Int) -> CGFloat { ((width - Self.gap * CGFloat(columns - 1)) / CGFloat(columns) * 2).rounded(.down) / 2 }
        let columns = wide(tiles.count) >= Self.least ? tiles.count : (tiles.count + 1) / 2, one = max(1, wide(columns))
        var frames: [CGRect] = [], top: CGFloat = 0
        for first in stride(from: 0, to: tiles.count, by: columns) {
            let row = tiles[first ..< min(first + columns, tiles.count)], tall = row.map { $0.sizeThatFits(ProposedViewSize(width: one, height: nil)).height }.max() ?? 0
            for at in 0 ..< row.count { frames.append(CGRect(x: CGFloat(at) * (one + Self.gap), y: top, width: one, height: tall)) }
            top += tall + Self.between
        }
        return (frames, top - Self.between)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? CGFloat(subviews.count) * (Self.least + Self.gap) - Self.gap
        return CGSize(width: width, height: places(width, subviews).height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (tile, frame) in zip(subviews, places(bounds.width, subviews).frames) {
            tile.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}

/// A style in a few letters: a heading, a bold word and code, as it has them, on its page.
private struct ReadingTile: View {
    let look: ChatLook
    let chosen: Bool
    let keyed: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous), line = look.line
        VStack(alignment: .leading, spacing: 5) {
            Text("Aa").font(Font(look.letters(look.serif ? 15 : 14))).foregroundStyle(Color(nsColor: look.heading)).frame(height: 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .topLeading) { if case .bar(let bar) = look.sign { Capsule().fill(Color(nsColor: bar)).frame(width: 2.5, height: 12).offset(x: -5, y: 2) } }
                .overlay(alignment: .bottom) { if case .rule(let rule) = look.sign { Rectangle().fill(Color(nsColor: rule)).frame(height: 1).offset(y: 1.5) } }
            HStack(spacing: 4) {
                Text("Bold").font(line.face == .system ? .system(size: 9.5, weight: line.strong == .bold ? .bold : .semibold) : Font(line.face.font(9.5, line.strong ?? .bold))).foregroundStyle(Color(nsColor: line.title ?? look.words))
                    .modifier(ReadingTileGround(ground: line.marker, edge: 3)).padding(.leading, line.marker == nil ? 0 : -3)
                Text("code").font(line.code.face == .mono ? .system(size: 9, weight: .medium, design: .monospaced) : Font(line.code.face.font(9, .medium))).foregroundStyle(Color(nsColor: line.code.ink ?? look.words))
                    .modifier(ReadingTileGround(ground: line.code.ground, edge: 3))
            }
            .frame(height: 13)
        }
        .lineLimit(1).fixedSize(horizontal: false, vertical: true)
        .padding(.leading, 9).padding(.trailing, 9).padding(.top, 7)
        .frame(maxWidth: .infinity, minHeight: 52, maxHeight: 52, alignment: .topLeading)
        .background(ChatColumn.page, in: shape)
        .clipShape(shape)
        .overlay { shape.strokeBorder(chosen ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(ChatColumn.line), lineWidth: chosen ? 2.5 : 1) }
        .background { if keyed { shape.inset(by: -3).stroke(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3) } }
        .accessibilityHidden(true)
    }
}
private struct ReadingTileGround: ViewModifier {
    let ground: ChatLook.Ground?
    let edge: CGFloat

    func body(content: Content) -> some View {
        if let ground {
            let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
            content.fixedSize().padding(.horizontal, edge).frame(height: 13)
                .background { if let colour = ground.colour { shape.fill(Color(nsColor: colour)) } }
                .overlay { if let frame = ground.frame { shape.strokeBorder(Color(nsColor: frame)) } }
        } else { content.fixedSize() }
    }
}

// MARK: Your Own

/// Four rows of colours under the tiles, and which look they are for.
struct ReadingInkRows: View {
    let inks: ChatInks
    /// The page they are read on.
    var page = ChatInks.page
    /// None can be chosen now. Which look is shown can.
    var locked = false
    @Binding var look: ColorScheme
    /// Another colour for a part, on a dark page or a light one.
    let change: (ChatInks.Part, Bool, UInt32) -> Void

    var body: some View {
        let dark = look == .dark
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Colours in").accessibilityHidden(true)
                Picker("Colours in", selection: $look) {
                    Text("Light").tag(ColorScheme.light)
                    Text("Dark").tag(ColorScheme.dark)
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize().controlSize(.small)
            }
            .padding(.bottom, 5)
            ForEach(ChatInks.Part.allCases) { part in
                ReadingInkRow(part: part, ink: inks[part][dark: dark], dark: dark, page: page) { change(part, dark, $0) }
            }
            .disabled(locked)
        }
        // The Mac's picker goes with what it is for.
        .onChange(of: look) { InkPanel.shared.leave() }
        .onDisappear { InkPanel.shared.leave() }
    }
}

/// The colours of one part: the row to choose from, the Mac's picker for any other, and whether the chosen one is easy to read. One stop for
/// Tab, the arrow keys go through the colours, and Space opens the picker.
struct ReadingInkRow: View {
    let part: ChatInks.Part
    let ink: UInt32
    let dark: Bool
    var page = ChatInks.page
    let change: (UInt32) -> Void
    @FocusState private var keyed: Bool

    var body: some View {
        let reads = ChatInks.reads(ink, dark: dark, on: page)
        VStack(alignment: .leading, spacing: 2) {
            ReadingInkLine {
                HStack(spacing: 7) {
                    Text(part.name).lineLimit(1).frame(width: 64, alignment: .leading)
                    colours
                }
                Group {
                    if reads { Text("Easy to read").foregroundStyle(.secondary) } else {
                        Label("Hard to read", systemImage: "exclamationmark.triangle.fill").labelStyle(.titleAndIcon).foregroundStyle(ChatInk.warning)
                    }
                }
                // Four rows say it: which one, for somebody who only hears it.
                .accessibilityElement(children: .ignore).accessibilityLabel(part.name + ": " + (reads ? "easy to read" : "hard to read"))
                .font(.system(size: 11.5)).lineLimit(1).fixedSize()
                .help(String(format: "%.1f to 1 on the page. Text needs 4.5 to 1.", ChatInks.ratio(ink, dark: dark, on: page)))
            }
            if !reads {
                Button("Make It Readable") { InkPanel.shared.leave(); change(ChatInks.mended(ink, dark: dark, on: page)) }
                    .controlSize(.small).help("Takes the nearest colour of the same hue that is easy to read").accessibilityLabel("Make It Readable: " + part.name).padding(.leading, ReadingInkLine.indent).padding(.bottom, 5)
            }
        }
        // Never pressed together: a row with its button would lie on the next one.
        .frame(minHeight: 27).fixedSize(horizontal: false, vertical: true)
    }

    private var colours: some View {
        let row = ChatInks.row.map { ($0.name, $0.pair[dark: dark]) }, other = !row.contains { $0.1 == ink }
        return HStack(spacing: 7) {
            ForEach(row, id: \.0) { name, colour in
                Button { InkPanel.shared.leave(); change(colour) } label: {
                    Circle().fill(Color(nsColor: ChatInks.shade(colour))).overlay { Circle().strokeBorder(Color.primary.opacity(0.3), lineWidth: 0.5) }
                        .frame(width: 19, height: 19).modifier(ReadingInkChosen(chosen: colour == ink, radius: 9.5)).contentShape(Circle().inset(by: -3))
                }
                .buttonStyle(.plain).focusable(false).help(name)
                .accessibilityLabel(colour == ink ? name + ", chosen" : name)
            }
            Button(action: open) {
                let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
                shape.fill(other ? AnyShapeStyle(Color(nsColor: ChatInks.shade(ink))) : AnyShapeStyle(Self.rainbow)).overlay { shape.strokeBorder(Color.primary.opacity(0.35), lineWidth: 0.5) }
                    .frame(width: 34, height: 19).modifier(ReadingInkChosen(chosen: other, radius: 6)).contentShape(shape.inset(by: -3))
            }
            .buttonStyle(.plain).focusable(false).help("Another colour, from the Mac's own picker")
            .accessibilityLabel("Other colour for " + part.name + (other ? ", chosen" : ""))
        }
        .padding(4)
        .background { if keyed { RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color(nsColor: .keyboardFocusIndicatorColor), lineWidth: 3) } }
        .focusable(interactions: .edit)
        .focused($keyed)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat]) { press in
            if press.key == .space { open(); return .handled }
            guard let next = ReadingTiles.chosen(by: press.key, from: ink, of: row.map(\.1)) else { return .ignored }
            InkPanel.shared.leave()
            if next != ink { change(next) }
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(part.name)
    }

    private func open() {
        InkPanel.shared.open(ink, title: part.name) { change($0) }
    }
    private static let rainbow = AngularGradient(colors: [0xE5484D, 0xF5A623, 0x5FD37A, 0x3AA0FF, 0xA78BFA, 0xE5484D].map { Color(nsColor: ChatInks.shade($0)) }, center: .center, angle: .degrees(-90))
}

/// The colours, and beside them at the right how the chosen one reads; under them where the window is too narrow for both.
private struct ReadingInkLine: Layout {
    private static let gap: CGFloat = 11
    /// Where the first colour stands.
    static let indent: CGFloat = 75

    private func sizes(_ proposal: ProposedViewSize, _ parts: Subviews) -> (parts: [CGSize], beside: Bool, whole: CGSize) {
        let sizes = parts.map { $0.sizeThatFits(.unspecified) }
        guard sizes.count == 2 else { return (sizes, true, sizes.first ?? .zero) }
        let both = sizes[0].width + Self.gap + sizes[1].width, beside = proposal.width.map { both <= $0 } ?? true
        let least = beside ? both : max(sizes[0].width, Self.indent + sizes[1].width)
        let width = proposal.width.map { $0.isFinite ? max($0, least) : least } ?? least
        return (sizes, beside, CGSize(width: width, height: beside ? max(sizes[0].height, sizes[1].height) : sizes[0].height + sizes[1].height + 3))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { sizes(proposal, subviews).whole }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (parts, beside, _) = sizes(ProposedViewSize(bounds.size), subviews)
        guard parts.count == 2 else { return }
        subviews[0].place(at: CGPoint(x: bounds.minX, y: beside ? bounds.midY : bounds.minY + parts[0].height / 2), anchor: .leading, proposal: .unspecified)
        subviews[1].place(at: beside ? CGPoint(x: bounds.maxX - parts[1].width, y: bounds.midY) : CGPoint(x: bounds.minX + Self.indent, y: bounds.maxY - parts[1].height / 2), anchor: .leading, proposal: .unspecified)
    }
}
private struct ReadingInkChosen: ViewModifier {
    let chosen: Bool
    let radius: CGFloat

    func body(content: Content) -> some View {
        content.overlay { if chosen { RoundedRectangle(cornerRadius: radius, style: radius > 9 ? .circular : .continuous).inset(by: -2.75).stroke(Color.accentColor, lineWidth: 1.5) } }
    }
}

/// The Mac's colour picker, for one part at a time. What it sends goes to whoever opened it last.
@MainActor final class InkPanel: NSObject {
    static let shared = InkPanel()
    private var change: ((UInt32) -> Void)?
    private var last: UInt32?
    /// Brings it to the front. The checks keep it off the screen.
    var front: (NSColorPanel) -> Void = { $0.makeKeyAndOrderFront(nil) }

    func open(_ ink: UInt32, title: String, change: @escaping (UInt32) -> Void) {
        let panel = NSColorPanel.shared
        leave()
        (panel.showsAlpha, panel.isContinuous, panel.title) = (false, true, title)
        panel.color = ChatInks.shade(ink)
        panel.setTarget(self)
        panel.setAction(#selector(take(_:)))
        (self.change, last) = (change, ink)
        front(panel)
    }
    /// It closes, if it is there for a colour of these.
    func leave() {
        guard change != nil else { return }
        (change, last) = (nil, nil)
        let panel = NSColorPanel.shared
        panel.setTarget(nil)
        panel.setAction(nil)
        panel.close()
    }
    @objc func take(_ sender: NSColorPanel) {
        guard let ink = ChatInks.hex(sender.color), ink != last else { return }
        last = ink
        change?(ink)
    }
}

extension EnvironmentValues {
    /// The words are a picture of themselves, as in Settings: not to be selected, and nothing in them to be clicked.
    @Entry var chatPictured = false
}
