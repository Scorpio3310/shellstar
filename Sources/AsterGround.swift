import AppKit
import SwiftUI

// What lies behind Aster while the chat is scrolled up. Then words pass where it stands: a little of the page's own ground along the
// figures' outlines takes them back there, so that the figures stand clear, and they are read beside it as ever. With the column
// at its end there is nothing under Aster, and none of this.

/// A figure where it stands: its frame, and the cells of it that have something in them.
struct AsterShape: Equatable {
    var frame: CGRect
    var cells: AsterCells
    /// It is read, as the number is: letters behind it would run into it.
    var read = false
}

/// What Aster (`AsterView`), the patch behind it (`AsterGroundView`), the column (`ChatScroll`) and the button to its end know of
/// one another. The patch follows the column in the moment it moves, and doesn't wait for SwiftUI: no frame has words in the star.
@MainActor @Observable
final class AsterGround {
    /// Where the button to the column's end has its right end, in the chat's own room. Nil while it isn't there.
    var button: CGFloat?
    @ObservationIgnored fileprivate weak var view: AsterGroundView?
    /// Where figures stand now, in the room that Aster and the patch share, and what is left of `limit` there is the button's.
    @ObservationIgnored private(set) var figures: [AsterShape] = []
    @ObservationIgnored private(set) var limit = -CGFloat.infinity
    func stand(_ figures: [AsterShape], limit: CGFloat) {
        guard figures != self.figures || limit != self.limit else { return }
        (self.figures, self.limit) = (figures, limit)
        view?.lay()
    }
    /// How far the column is from its end, which it doesn't keep to: 0 at the end, where nothing is under Aster.
    @ObservationIgnored var away: CGFloat = 0 {
        didSet {
            guard away != oldValue else { return }
            // Beyond this the patch is whole, and stays as it is while the column is scrolled.
            if min(away, Self.whole) != min(oldValue, Self.whole) { view?.lay() }
        }
    }
    /// The first words reach the star's place 10 points from the end. The patch comes with them, and nothing blinks.
    static let whole: CGFloat = 10
}

/// The patch. It lies over the column and under the dock with its shadow, so that Aster stands on the same ground as at the end.
final class AsterGroundView: NSView {
    /// How much of the ground lies in a figure's gaps and at its edge, how much behind the number and with Increase Contrast, and how
    /// far it fades out from there.
    static let part = 0.6, strong = 0.9, fade: CGFloat = 6
    /// So many cells apart, what is between two parts of a figure is a gap of it, as between a star's arms.
    static let gap = 5
    private(set) weak var ground: AsterGround?
    /// Cut off at the card's edge under it.
    let room = CALayer()
    private(set) var patches: [CALayer] = []
    /// The patches of the outlines, each made once.
    private(set) var made: [AsterCells: CGImage] = [:]
    private var colour: [Double] = []

    init() {
        super.init(frame: CGRect(origin: .zero, size: AsterView.size))
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        setAccessibilityElement(false)
        room.masksToBounds = true
        room.isHidden = true
        room.actions = ["hidden": NSNull(), "bounds": NSNull(), "position": NSNull(), "opacity": NSNull()]
        layer?.addSublayer(room)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("Not from a nib") }
    override var intrinsicContentSize: NSSize { AsterView.size }
    override func isAccessibilityElement() -> Bool { false }
    // What is under it stays the column's: a click, a selection, a link.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func join(_ ground: AsterGround) {
        guard ground !== self.ground else { return }
        self.ground = ground
        ground.view = self
        lay()
    }
    /// How much of it is there now.
    var lies: Float { room.isHidden ? 0 : room.opacity }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        lay()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        lay()
    }

    /// Puts a patch under each figure, or none where nothing passes.
    func lay() {
        guard let ground, ground.away > 0, !ground.figures.isEmpty, window != nil else { room.isHidden = true; return }
        dress()
        let reach = Self.fade
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let left = max(-reach, min(ground.limit, AsterView.size.width))
        room.frame = CGRect(x: left, y: 0, width: AsterView.size.width + reach - left, height: AsterView.size.height + reach)
        while patches.count < ground.figures.count {
            let patch = CALayer()
            room.addSublayer(patch)
            patches.append(patch)
        }
        for (index, patch) in patches.enumerated() {
            guard ground.figures.indices.contains(index) else { patch.isHidden = true; continue }
            patch.isHidden = false
            let figure = ground.figures[index]
            patch.contents = picture(figure)
            patch.frame = figure.frame.insetBy(dx: -reach, dy: -reach).offsetBy(dx: -left, dy: 0)
        }
        room.opacity = Float(min(ground.away / AsterGround.whole, 1))
        room.isHidden = false
    }

    /// The page's colour, and how much of it, as they are now.
    private func dress() {
        var page = NSColor.textBackgroundColor
        effectiveAppearance.performAsCurrentDrawingAppearance { page = NSColor.textBackgroundColor.usingColorSpace(.sRGB) ?? page }
        let now: [Double] = [page.redComponent, page.greenComponent, page.blueComponent].map { Double($0) } + [AsterView.Wishes.now.strong ? 1 : 0]
        if now != colour { (colour, made) = (now, [:]) }
    }
    private func picture(_ figure: AsterShape) -> CGImage? {
        let cells = figure.cells, most = figure.read || colour[3] == 1 ? Self.strong : Self.part
        if let one = made[cells] { return one }
        let cover = Self.cover(cells), wide = cells.wide * 4 + Int(Self.fade) * 4, high = cover.count / wide
        var bytes = [UInt8](repeating: 0, count: cover.count * 4)
        for (index, part) in cover.enumerated() where part > 0 {
            for one in 0 ..< 3 { bytes[index * 4 + one] = UInt8((colour[one] * part * most * 255).rounded()) }
            bytes[index * 4 + 3] = UInt8((part * most * 255).rounded())
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let data = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        let one = CGImage(width: wide, height: high, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: wide * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                          provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        made[cells] = one
        return one
    }
    /// How much of a patch is where, two pixels to a point, with room for its edge all around: all of it on the figure and in its
    /// gaps, and less with every point away from there.
    static func cover(_ cells: AsterCells) -> [Double] {
        var whole = cells
        for y in 0 ..< cells.high {
            for x in 0 ..< cells.wide where !cells.has(x, y) {
                let sides = [(1, 0), (-1, 0), (0, 1), (0, -1)].count { side in (1 ... gap).contains { cells.has(x + side.0 * $0, y + side.1 * $0) } }
                if sides > 1 { whole.dot(x, y, "M") }
            }
        }
        // A cell is four pixels wide.
        let edge = Int(fade) * 2, wide = cells.wide * 4 + edge * 2, high = cells.high * 4 + edge * 2, near = edge / 4 + 1
        var cover = [Double](repeating: 0, count: wide * high)
        for y in 0 ..< high {
            for x in 0 ..< wide {
                let (left, top) = (Double(x - edge) + 0.5, Double(y - edge) + 0.5), (column, row) = (Int((left / 4).rounded(.down)), Int((top / 4).rounded(.down)))
                if whole.has(column, row) { cover[y * wide + x] = 1; continue }
                var away = Double(edge * edge)
                for j in max(row - near, 0) ... max(min(row + near, cells.high - 1), 0) {
                    for i in max(column - near, 0) ... max(min(column + near, cells.wide - 1), 0) where whole.has(i, j) {
                        let (across, down) = (max(Double(i * 4) - left, left - Double(i * 4 + 4), 0), max(Double(j * 4) - top, top - Double(j * 4 + 4), 0))
                        away = min(away, across * across + down * down)
                    }
                }
                let part = away.squareRoot() / Double(edge)
                cover[y * wide + x] = 1 - part * part * (3 - 2 * part)
            }
        }
        return cover
    }
}

/// The patch in a window of SwiftUI's.
struct AsterGroundFigure: NSViewRepresentable {
    let ground: AsterGround
    func makeNSView(context: Context) -> AsterGroundView { AsterGroundView() }
    func updateNSView(_ view: AsterGroundView, context: Context) { view.join(ground) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AsterGroundView, context: Context) -> CGSize? { AsterView.size }
}
