import SwiftUI

/// One look for every notice over the Chat view's composer: a folder to trust, the edit of an earlier message, hooks to
/// trust, a context that is nearly full. A 16-point mark, a semibold title and a line or two under it, the buttons
/// on the title's line with the main one last, or under the words where these would have too little room, and a small ×
/// where it can be put away; under it what the notice holds besides (`detail`). Plain notices are on the card's ground,
/// warnings on an orange wash.
struct ChatBanner<Actions: View, Detail: View>: View {
    enum Tone {
        /// Something to know: a grey mark.
        case plain
        /// Something to decide: a mark in the accent colour.
        case asking
        /// Something that may go wrong: an orange mark on an orange wash.
        case warning
    }

    let symbol: String
    var title: String?
    var text: String?
    /// The words under the title with a look of their own, as those that begin with a command.
    var styled: Text?
    var tone: Tone = .plain
    var close: (() -> Void)?
    var closeHelp = "Hide"
    @ViewBuilder var actions: Actions
    @ViewBuilder var detail: Detail

    @Environment(\.chatType) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol).font(.system(size: 16)).foregroundStyle(mark)
                    .frame(width: 18).accessibilityHidden(true)
                ChatBannerRow(beyond: close == nil ? 0 : 29) {
                    VStack(alignment: .leading, spacing: 2) {
                        if let title { Text(title).font(.system(size: type.words - 1, weight: .semibold)) }
                        if let words = styled ?? text.map({ Text($0) }) {
                            // Whole also beside the browser: a question of trust that is cut short can't be answered.
                            words.font(.system(size: type.step)).foregroundStyle(ChatInk.secondary).lineLimit(4)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    // The buttons keep their words whole; the words beside them wrap instead.
                    Group { actions }.controlSize(.small).fixedSize()
                }
                if let close {
                    Button(action: close) {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).frame(width: 22, height: 22)
                    }
                    .buttonStyle(ChatActionStyle()).padding(.vertical, -3).padding(.trailing, -3).help(closeHelp).accessibilityLabel(closeHelp)
                }
            }
            detail.padding(.leading, 28)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        // A rectangle, not the colour alone, which would take the rounded corners of the dock's card on all four sides.
        .background { Rectangle().fill(wash) }
        .chatStripCard(edge: edge)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title ?? text ?? "")
    }

    private var mark: AnyShapeStyle {
        switch tone {
        case .plain: AnyShapeStyle(ChatInk.secondary)
        case .asking: AnyShapeStyle(.tint)
        case .warning: AnyShapeStyle(ChatInk.warning)
        }
    }
    private var wash: Color { tone == .warning ? Color.orange.opacity(0.08) : .clear }
    private var edge: AnyShapeStyle { tone == .warning ? AnyShapeStyle(Color.orange.opacity(0.35)) : AnyShapeStyle(ChatColumn.line) }
}

/// A banner's words and its buttons: on one line, the buttons at its end, or under the words where these would have less
/// than `least`, as beside the browser, and there in as many rows as they need.
private struct ChatBannerRow: Layout {
    static let least: CGFloat = 190, gap: CGFloat = 12, drop: CGFloat = 8, between: CGFloat = 8
    /// What the × beside the words takes, with its gap: buttons under the words reach under it too.
    let beyond: CGFloat

    private struct Place {
        var words = CGSize.zero, top: CGFloat = 0, buttons: [CGPoint] = [], height: CGFloat = 0
    }

    private func place(_ width: CGFloat, _ subviews: Subviews) -> Place {
        guard let first = subviews.first else { return Place() }
        let buttons = subviews.dropFirst().map { $0.dimensions(in: .unspecified) }
        let total = buttons.reduce(0) { $0 + $1.width } + Self.between * CGFloat(max(0, buttons.count - 1))
        let beside = width - total - Self.gap, under = beside < Self.least, room = buttons.isEmpty || under ? width : beside
        let words = first.dimensions(in: ProposedViewSize(width: room, height: nil))
        var place = Place(words: CGSize(width: room, height: words.height), height: words.height)
        guard !buttons.isEmpty else { return place }
        var x: CGFloat = 0
        if under {
            var y = words.height + Self.drop, tallest: CGFloat = 0
            for button in buttons {
                if x > 0, x + button.width > width + beyond { x = 0; y += tallest + Self.between; tallest = 0 }
                place.buttons.append(CGPoint(x: x, y: y))
                x += button.width + Self.between
                tallest = max(tallest, button.height)
            }
            place.height = y + tallest
        } else {
            let line = max(words[.firstTextBaseline], buttons.map { $0[.firstTextBaseline] }.max() ?? 0)
            place.top = line - words[.firstTextBaseline]
            place.height = place.top + words.height
            x = width - total
            for button in buttons {
                let y = line - button[.firstTextBaseline]
                place.buttons.append(CGPoint(x: x, y: y))
                x += button.width + Self.between
                place.height = max(place.height, y + button.height)
            }
        }
        return place
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.map { $0.isFinite ? $0 : 480 } ?? 480
        return CGSize(width: width, height: place(width, subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let at = place(bounds.width, subviews)
        subviews.first?.place(at: CGPoint(x: bounds.minX, y: bounds.minY + at.top), proposal: ProposedViewSize(width: at.words.width, height: at.words.height))
        for (button, point) in zip(subviews.dropFirst(), at.buttons) {
            button.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? {
        guard guide == .firstTextBaseline, let first = subviews.first else { return nil }
        let at = place(bounds.width, subviews)
        return at.top + first.dimensions(in: ProposedViewSize(width: at.words.width, height: nil))[.firstTextBaseline]
    }
}

extension ChatBanner where Detail == EmptyView {
    init(symbol: String, title: String? = nil, text: String? = nil, styled: Text? = nil, tone: Tone = .plain, close: (() -> Void)? = nil,
         closeHelp: String = "Hide", @ViewBuilder actions: () -> Actions) {
        self.init(symbol: symbol, title: title, text: text, styled: styled, tone: tone, close: close, closeHelp: closeHelp, actions: actions,
                  detail: { EmptyView() })
    }
}

extension ChatBanner where Actions == EmptyView, Detail == EmptyView {
    init(symbol: String, title: String? = nil, text: String? = nil, tone: Tone = .plain, close: (() -> Void)? = nil,
         closeHelp: String = "Hide") {
        self.init(symbol: symbol, title: title, text: text, tone: tone, close: close, closeHelp: closeHelp, actions: { EmptyView() },
                  detail: { EmptyView() })
    }
}
