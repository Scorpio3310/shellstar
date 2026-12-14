import CoreGraphics
import Foundation

/// Shellstar's mark: a prompt's chevron and an asterisk beside its point, `>*`, a shell and a star. The
/// asterisk is the shell's wildcard too: any harness. One geometry for the picture in AppIcon.icon and
/// the item in the menu bar, where the asterisk turns while a chat works.
///
/// Every length is a part of the chevron's height. The chevron's arms go at 45 degrees with square
/// ends, as before; the asterisk has six arms, one of them upright, a little narrower than the
/// chevron's stroke, since they meet in the middle and look heavier there. Every corner is rounded a
/// little, so that the glass of the icon catches it.
enum ShellstarMark {
    static let stroke = 66.0 / 390
    static let arms = 6
    static let arm = stroke * 0.84
    static let diameter = 0.67
    static let gap = 28.0 / 390
    static let corner = 9.0 / 390

    /// The chevron, its box's left edge at `left` and its point at the height `middle`. y grows downward.
    static func chevron(height: Double, left: Double, middle: Double) -> [CGPoint] {
        let half = height / 2, w = stroke * height / 2.squareRoot()
        let top = middle - half
        return [(0, w), (half - w, half), (0, height - w), (w, height), (half + w, half), (w, 0)]
            .map { CGPoint(x: left + $0.0, y: top + $0.1) }
    }
    static func chevronWidth(height: Double) -> Double { height / 2 + stroke * height / 2.squareRoot() }

    /// The asterisk around `center`, turned by `turn` radians from upright, clockwise.
    static func asterisk(height: Double, center: CGPoint, turn: Double = 0) -> [CGPoint] {
        let r = diameter * height / 2, half = arm * height / 2
        let step = 2 * Double.pi / Double(arms)
        var points: [CGPoint] = []
        for k in 0 ..< arms {
            // Counted anticlockwise as on paper, then drawn with y growing downward.
            let a = Double.pi / 2 - turn + Double(k) * step
            let end = (x: center.x + cos(a) * r, y: center.y - sin(a) * r)
            // Half an arm's width toward the next arm: first the corner away from it, then the one toward it.
            let side = (x: -sin(a) * half, y: -cos(a) * half)
            points.append(CGPoint(x: end.x - side.x, y: end.y - side.y))
            points.append(CGPoint(x: end.x + side.x, y: end.y + side.y))
            // Where this arm meets the next one: on the line between them, as far out as an arm is wide.
            let b = a + step / 2, inner = half / sin(step / 2)
            points.append(CGPoint(x: center.x + cos(b) * inner, y: center.y - sin(b) * inner))
        }
        return points
    }
    /// How far the upright asterisk reaches to each side of its centre.
    static func asteriskReach(height: Double) -> Double {
        asterisk(height: height, center: .zero).map { Double($0.x) }.max() ?? 0
    }
    /// How far any of it reaches from its centre, however it is turned.
    static func asteriskRadius(height: Double) -> Double {
        let r = diameter * height / 2, half = arm * height / 2
        return (r * r + half * half).squareRoot()
    }

    /// The whole mark, upright, as wide as it is when still.
    static func width(height: Double) -> Double {
        chevronWidth(height: height) + gap * height + 2 * asteriskReach(height: height)
    }
    /// Where the asterisk's centre is, for a mark whose left edge is at `left`.
    static func asteriskCenter(height: Double, left: Double, middle: Double) -> CGPoint {
        CGPoint(x: left + chevronWidth(height: height) + gap * height + asteriskReach(height: height), y: middle)
    }
    static func shapes(height: Double, left: Double, middle: Double, turn: Double = 0) -> [[CGPoint]] {
        [chevron(height: height, left: left, middle: middle),
         asterisk(height: height, center: asteriskCenter(height: height, left: left, middle: middle), turn: turn)]
    }

    /// Each corner of a polygon rounded by `radius`: where the curve leaves the edge before it, the
    /// corner itself, and where it joins the edge after it.
    static func corners(_ polygon: [CGPoint], radius: Double) -> [(CGPoint, CGPoint, CGPoint)] {
        func toward(_ a: CGPoint, _ b: CGPoint) -> CGPoint {
            let dx = b.x - a.x, dy = b.y - a.y, length = (dx * dx + dy * dy).squareRoot()
            return CGPoint(x: a.x + dx / length * radius, y: a.y + dy / length * radius)
        }
        return polygon.indices.map { i in
            let point = polygon[i], before = polygon[(i + polygon.count - 1) % polygon.count], after = polygon[(i + 1) % polygon.count]
            return (toward(point, before), point, toward(point, after))
        }
    }
    static func path(_ polygons: [[CGPoint]], radius: Double) -> CGPath {
        let path = CGMutablePath()
        for polygon in polygons {
            let rounded = corners(polygon, radius: radius)
            path.move(to: rounded[0].0)
            for (index, (into, corner, out)) in rounded.enumerated() {
                if index > 0 { path.addLine(to: into) }
                path.addQuadCurve(to: out, control: corner)
            }
            path.closeSubpath()
        }
        return path
    }

    /// The picture in AppIcon.icon: the mark in a box of 600 by 600, black, centred, the chevron 390 high.
    static func svg() -> String {
        let box = 600.0, height = 390.0
        let left = (box - width(height: height)) / 2
        func point(_ p: CGPoint) -> String { String(format: "%.1f %.1f", Double(p.x), Double(p.y)) }
        let d = shapes(height: height, left: left, middle: box / 2).map { polygon in
            let rounded = corners(polygon, radius: corner * height)
            return "M" + point(rounded[0].0) + rounded.enumerated().map { index, corner in
                (index > 0 ? "L" + point(corner.0) : "") + "Q" + point(corner.1) + " " + point(corner.2)
            }.joined() + "z"
        }.joined()
        return "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 600 600\"><path fill=\"#000\" d=\"\(d)\"/></svg>\n"
    }
}
