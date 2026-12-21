import SwiftUI

/// One look for everything docked over the Chat view's composer: a notice, the edit of an earlier message, hooks to
/// trust, a context that is nearly full. A 16-point mark, a semibold title and at most two lines under it, the buttons
/// on the title's line with the main one last, and a small × where it can be put away; under it what the notice holds
/// besides (`detail`). Plain notices are on the card's ground with its line, warnings on an orange wash.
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
    var tone: Tone = .plain
    var close: (() -> Void)?
    var closeHelp = "Hide"
    @ViewBuilder var actions: Actions
    @ViewBuilder var detail: Detail

    static var radius: CGFloat { ChatRadius.card }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: symbol).font(.system(size: 16)).foregroundStyle(mark)
                    .frame(width: 18).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    if let title { Text(title).font(.system(size: 13, weight: .semibold)) }
                    if let text {
                        Text(text).font(.system(size: 12)).foregroundStyle(ChatInk.secondary).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 8)
                // The buttons keep their words whole; the words beside them wrap instead.
                HStack(spacing: 8) { actions }
                    .controlSize(.small).fixedSize()
                if let close {
                    Button(action: close) {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(ChatInk.secondary)
                            .frame(width: 16, height: 16).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(closeHelp).accessibilityLabel(closeHelp)
                }
            }
            detail.padding(.leading, 28)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(wash, in: RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        .background(ChatColumn.card, in: RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Self.radius, style: .continuous).strokeBorder(edge))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title ?? text ?? "")
    }

    private var mark: AnyShapeStyle {
        switch tone {
        case .plain: AnyShapeStyle(ChatInk.secondary)
        case .asking: AnyShapeStyle(.tint)
        case .warning: AnyShapeStyle(.orange)
        }
    }
    private var wash: Color { tone == .warning ? Color.orange.opacity(0.08) : .clear }
    private var edge: AnyShapeStyle { tone == .warning ? AnyShapeStyle(Color.orange.opacity(0.35)) : AnyShapeStyle(ChatColumn.line) }
}

extension ChatBanner where Detail == EmptyView {
    init(symbol: String, title: String? = nil, text: String? = nil, tone: Tone = .plain, close: (() -> Void)? = nil,
         closeHelp: String = "Hide", @ViewBuilder actions: () -> Actions) {
        self.init(symbol: symbol, title: title, text: text, tone: tone, close: close, closeHelp: closeHelp, actions: actions,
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
