// Frames a capture of a window for the README: the window, with its own rounded corners and shadow,
// on a soft, coloured backdrop with room around it, in a picture of a set size.
//
//     swift -O docs/images/frame.swift <capture.png> <picture.png> [options]
//
// The capture is one window with its shadow, as `screencapture -l <window id> capture.png` takes it
// on a Retina screen (without -o, which leaves the shadow out). Each picture comes in a light and a
// dark version, from captures of the app in each appearance.
//
//     --dark              the dark backdrop, for a capture of the app in its dark appearance
//     --size WxH          the picture's size in pixels; 2560x1600 unless given
//     --room N            the least room around the window, in pixels; 100 unless given
//     --focus X,Y,W,H     the part of the window that the picture is about, in pixels from the window's
//                         top left corner. It is centred, and the rest may run off the picture's edges.
//     --over FILE@X,Y     a capture of another window in front of the first, such as a dialog, its top
//                         left corner X,Y pixels from the first window's; X and Y may be negative
//
// A menu or a sheet that is open on a window comes with the window's own capture.
//
// Room is measured from a window's edges, not its shadow's. A window is never made larger than it
// was captured, and where it fits as it is it is placed on whole pixels, so its text stays as sharp
// as on the screen. The picture is written with the best of PNG's filters for each row and zlib's
// strongest compression, without losing anything. Raw captures stay out of git.
import CoreGraphics
import Foundation
import ImageIO
import zlib

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}
func load(_ path: String) -> CGImage {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fail("Cannot read \(path)") }
    return image
}
func numbers(_ text: String, _ separator: Character, _ count: Int) -> [Double] {
    let values = text.split(separator: separator).compactMap { Double($0) }
    guard values.count == count else { fail("Expected \(count) numbers in \(text)") }
    return values
}
let space = CGColorSpace(name: CGColorSpace.sRGB)!

/// A capture and where its pixels go, in pixels from the first window's top left corner, with y going down.
struct Layer {
    let image: CGImage
    var origin = CGPoint.zero
    var frame: CGRect { CGRect(origin: origin, size: CGSize(width: image.width, height: image.height)) }
    /// The window inside the capture: the pixels that are fully opaque, as a window is and its shadow is not.
    var window: CGRect {
        let (width, height) = (image.width, image.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        // The buffer's first row is the image's top row.
        func opaque(_ x: Int, _ y: Int) -> Bool { pixels[(y * width + x) * 4 + 3] > 250 }
        func row(_ y: Int) -> Bool { stride(from: 0, to: width, by: 2).contains { opaque($0, y) } }
        func column(_ x: Int) -> Bool { stride(from: 0, to: height, by: 2).contains { opaque(x, $0) } }
        guard let top = (0..<height).first(where: row), let bottom = (0..<height).last(where: row),
              let left = (0..<width).first(where: column), let right = (0..<width).last(where: column) else { return frame }
        return CGRect(x: origin.x + Double(left), y: origin.y + Double(top), width: Double(right - left + 1), height: Double(bottom - top + 1))
    }
    /// Puts the window where its top left corner is at `corner`.
    mutating func place(_ corner: CGPoint) {
        let inside = window
        origin = CGPoint(x: origin.x + corner.x - inside.minX, y: origin.y + corner.y - inside.minY)
    }
}

var arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 2 else {
    fail("usage: swift -O frame.swift <capture.png> <picture.png> [--dark] [--size WxH] [--room N] [--focus X,Y,W,H] [--over FILE@X,Y]")
}
let output = arguments.remove(at: 1)
var layers = [Layer(image: load(arguments.removeFirst()))]
layers[0].place(.zero)
var dark = false, size = CGSize(width: 2560, height: 1600), room = 100.0, focus: CGRect?
while !arguments.isEmpty {
    let option = arguments.removeFirst()
    guard option == "--dark" || !arguments.isEmpty else { fail("\(option) needs a value") }
    switch option {
    case "--dark": dark = true
    case "--size":
        let values = numbers(arguments.removeFirst(), "x", 2)
        size = CGSize(width: values[0], height: values[1])
    case "--room": room = numbers(arguments.removeFirst(), ",", 1)[0]
    case "--focus":
        let values = numbers(arguments.removeFirst(), ",", 4)
        focus = CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
    case "--over":
        let parts = arguments.removeFirst().split(separator: "@", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { fail("--over needs FILE@X,Y") }
        let at = numbers(parts[1], ",", 2)
        var layer = Layer(image: load(parts[0]))
        layer.place(CGPoint(x: at[0], y: at[1]))
        layers.append(layer)
    default: fail("Unknown option \(option)")
    }
}

// What the picture is about, and the scale that gives it its room: never above 1, so nothing is blurred.
let subject = focus ?? layers.dropFirst().map(\.window).reduce(layers[0].window) { $0.union($1) }
let scale = min(1, (size.width - 2 * room) / subject.width, (size.height - 2 * room) / subject.height)
var shift = CGPoint(x: size.width / 2 - subject.midX * scale, y: size.height / 2 - subject.midY * scale)
if scale == 1 { shift = CGPoint(x: shift.x.rounded(), y: shift.y.rounded()) }

// The backdrop, the same on every picture: the icon's white, or its black with --dark, lit softly by
// three of the app's colours: the blue of its accent at the top left, a violet at the top right and
// the coral of Claude Code's mark at the foot. So that it shows no bands, a colour that falls
// between two shades is rounded up in some rows and down in others, by a pattern of 8 rows: a dither
// that changes only from row to row, and so costs little in the file. Each pixel is worked out here rather than by CoreGraphics, whose dithering is
// noise that does not compress.
func color(_ hex: UInt32) -> [Double] { [16, 8, 0].map { Double((hex >> UInt32($0)) & 0xFF) / 255 } }
let (width, height) = (Int(size.width), Int(size.height))
let paper = color(dark ? 0x111214 : 0xF7F7F8)
let lights: [(x: Double, y: Double, reach: Double, color: [Double])] = dark
    ? [(0.05, 0, 1, color(0x1C2C4F)), (1, 0.05, 0.85, color(0x2B2147)), (0.72, 1.1, 0.95, color(0x3F251E))]
    : [(0.05, 0, 1, color(0xC9DAF6)), (1, 0.05, 0.85, color(0xDCD2F2)), (0.72, 1.1, 0.95, color(0xF5D7C8))]
let dither = [0, 4, 2, 6, 1, 5, 3, 7].map { (Double($0) + 0.5) / 8 - 0.5 }
var pixels = [UInt8](repeating: 255, count: width * height * 4)
pixels.withUnsafeMutableBufferPointer { buffer in
    for y in 0..<height {
        let down = Double(y) / size.height
        for x in 0..<width {
            // Distances are in the picture's height, so that each light is round.
            let across = Double(x) / size.height
            var mix = paper
            for light in lights {
                let dx = across - light.x * size.width / size.height, dy = down - light.y
                let distance = min(1, (dx * dx + dy * dy).squareRoot() / light.reach)
                let weight = 1 - distance * distance * (3 - 2 * distance)
                for channel in 0..<3 { mix[channel] += (light.color[channel] - mix[channel]) * weight }
            }
            for channel in 0..<3 {
                buffer[(y * width + x) * 4 + channel] = UInt8(max(0, min(255, (mix[channel] * 255 + dither[y % 8]).rounded())))
            }
        }
    }
}

// The captures, in the order given. CoreGraphics counts y up from the bottom.
pixels.withUnsafeMutableBytes { buffer in
    let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    for layer in layers {
        let frame = layer.frame
        context.draw(layer.image, in: CGRect(x: shift.x + frame.minX * scale, y: size.height - (shift.y + frame.maxY * scale),
                                             width: frame.width * scale, height: frame.height * scale))
    }
}

// The picture's own rounded corners, which a window that runs off its edge keeps to as well.
let radius = Double(width) / 64
pixels.withUnsafeMutableBufferPointer { buffer in
    for y in 0..<Int(radius.rounded(.up)) {
        for x in 0..<Int(radius.rounded(.up)) {
            let dx = radius - (Double(x) + 0.5), dy = radius - (Double(y) + 0.5)
            let cover = max(0, min(1, radius - (dx * dx + dy * dy).squareRoot() + 0.5))
            guard cover < 1 else { continue }
            for (cx, cy) in [(x, y), (width - 1 - x, y), (x, height - 1 - y), (width - 1 - x, height - 1 - y)] {
                buffer[(cy * width + cx) * 4 + 3] = UInt8((cover * 255).rounded())
            }
        }
    }
}

// PNG, by hand: each row with the filter that leaves the smallest numbers, then zlib at level 9.
func chunk(_ kind: String, _ body: [UInt8]) -> [UInt8] {
    let named = Array(kind.utf8) + body
    let check = UInt32(named.withUnsafeBufferPointer { crc32(0, $0.baseAddress, uInt($0.count)) })
    func big(_ value: UInt32) -> [UInt8] { [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> UInt32($0)) } }
    return big(UInt32(body.count)) + named + big(check)
}
let span = width * 4
var filtered = [UInt8](repeating: 0, count: (span + 1) * height)
pixels.withUnsafeBufferPointer { image in
    filtered.withUnsafeMutableBufferPointer { out in
        var trial = [[UInt8]](repeating: [UInt8](repeating: 0, count: span), count: 5)
        for y in 0..<height {
            var best = 0, least = Int.max
            for kind in 0..<5 {
                var sum = 0
                trial[kind].withUnsafeMutableBufferPointer { row in
                    for i in 0..<span {
                        let x = Int(image[y * span + i])
                        let a = i >= 4 ? Int(image[y * span + i - 4]) : 0
                        let b = y > 0 ? Int(image[(y - 1) * span + i]) : 0
                        let c = i >= 4 && y > 0 ? Int(image[(y - 1) * span + i - 4]) : 0
                        let guess: Int
                        switch kind {
                        case 0: guess = 0
                        case 1: guess = a
                        case 2: guess = b
                        case 3: guess = (a + b) / 2
                        default:
                            let p = a + b - c, pa = abs(p - a), pb = abs(p - b), pc = abs(p - c)
                            guess = pa <= pb && pa <= pc ? a : pb <= pc ? b : c
                        }
                        let value = UInt8(truncatingIfNeeded: x - guess)
                        row[i] = value
                        sum += value < 128 ? Int(value) : 256 - Int(value)
                    }
                }
                if sum < least { (best, least) = (kind, sum) }
            }
            out[y * (span + 1)] = UInt8(best)
            for i in 0..<span { out[y * (span + 1) + 1 + i] = trial[best][i] }
        }
    }
}
var length = compressBound(uLong(filtered.count))
var packed = [UInt8](repeating: 0, count: Int(length))
guard compress2(&packed, &length, filtered, uLong(filtered.count), 9) == Z_OK else { fail("Cannot compress the picture") }
func big(_ value: Int) -> [UInt8] { [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) } }
// Twice the screen's density, as the captures are: 144 pixels an inch is 5669 a metre.
let file = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    + chunk("IHDR", big(width) + big(height) + [8, 6, 0, 0, 0])
    + chunk("pHYs", big(5669) + big(5669) + [1])
    + chunk("IDAT", Array(packed.prefix(Int(length))))
    + chunk("IEND", [])
do { try Data(file).write(to: URL(fileURLWithPath: output)) } catch { fail("Cannot write \(output): \(error.localizedDescription)") }
print("\(output): \(width)×\(height), the window at \(String(format: "%.2f", scale)), \(file.count / 1024) KB")
