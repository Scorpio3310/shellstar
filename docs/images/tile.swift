// Cuts a tile for the README's Why Shellstar table from a capture of a window: a part of the window,
// 16:10, with rounded corners and a hairline border of its own, transparent outside the corners.
//
//     swift -O docs/images/tile.swift <capture.png> <X,Y,W,H> <tile.png> [--dark] [--width N] [--radius N]
//
// The capture is one window, as `screencapture -l <window id> capture.png` takes it on a Retina
// screen, before frame.swift frames it. X,Y,W,H is the part to cut, in pixels from the window's top
// left corner, as frame.swift's --focus counts them; W and H must be 16:10.
//
//     --dark              the border for a capture of the app in its dark appearance
//     --width N           the tile's width in pixels, when it should not be the part's own width
//     --radius N          rounder corners, for a part that reaches a corner of the window: 52 hides the window's own
//
// The README shows a tile 400 points wide, so a tile is at least 760 pixels wide. The corners have a
// radius of 20 pixels, unless --radius says another, and the border is 2 pixels wide, in the colours of GitHub's own borders.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}
func numbers(_ text: String, _ count: Int) -> [Double] {
    let values = text.split(separator: ",").compactMap { Double($0) }
    guard values.count == count else { fail("Expected \(count) numbers in \(text)") }
    return values
}
var arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 3 else { fail("usage: swift -O tile.swift <capture.png> <X,Y,W,H> <tile.png> [--dark] [--width N]") }
let (input, rect, output) = (arguments[0], numbers(arguments[1], 4), arguments[2])
arguments.removeFirst(3)
var dark = false, width: Int?, radius = 20.0
while let option = arguments.first {
    arguments.removeFirst()
    switch option {
    case "--dark": dark = true
    case "--width":
        guard let value = arguments.first, let number = Int(value) else { fail("--width needs a number") }
        arguments.removeFirst()
        width = number
    case "--radius":
        guard let value = arguments.first, let number = Double(value) else { fail("--radius needs a number") }
        arguments.removeFirst()
        radius = number
    default: fail("Unknown option \(option)")
    }
}
guard abs(rect[2] * 10 / 16 - rect[3]) <= 1 else { fail("\(Int(rect[2]))×\(Int(rect[3])) is not 16:10") }
guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: input) as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fail("Cannot read \(input)") }
let space = CGColorSpace(name: CGColorSpace.sRGB)!

// The window inside the capture: the pixels that are fully opaque, as a window is and its shadow is not.
let (imageWidth, imageHeight) = (image.width, image.height)
var alpha = [UInt8](repeating: 0, count: imageWidth * imageHeight * 4)
alpha.withUnsafeMutableBytes { buffer in
    let context = CGContext(data: buffer.baseAddress, width: imageWidth, height: imageHeight, bitsPerComponent: 8,
                            bytesPerRow: imageWidth * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight))
}
func opaque(_ x: Int, _ y: Int) -> Bool { alpha[(y * imageWidth + x) * 4 + 3] > 250 }
guard let top = (0..<imageHeight).first(where: { y in stride(from: 0, to: imageWidth, by: 2).contains { opaque($0, y) } }),
      let left = (0..<imageWidth).first(where: { x in stride(from: 0, to: imageHeight, by: 2).contains { opaque(x, $0) } })
else { fail("No window in \(input)") }
let part = CGRect(x: Double(left) + rect[0], y: Double(top) + rect[1], width: rect[2], height: rect[3])
guard CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight).contains(part), let cut = image.cropping(to: part) else {
    fail("The part runs off the capture")
}

// The tile: the part, scaled only when --width asks for it, inside a rounded rectangle with its border.
let tileWidth = width ?? cut.width
let tileHeight = Int((Double(tileWidth) * 10 / 16).rounded())
guard tileWidth >= 760 else { fail("The tile is \(tileWidth) pixels wide; it needs 760 or more, with --width if need be") }
let context = CGContext(data: nil, width: tileWidth, height: tileHeight, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
context.interpolationQuality = .high
let bounds = CGRect(x: 0, y: 0, width: tileWidth, height: tileHeight)
let line = 2.0
context.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
context.clip()
context.draw(cut, in: bounds)
let border = dark ? (0x3D, 0x44, 0x4D) : (0xD1, 0xD9, 0xE0)
context.setStrokeColor(CGColor(srgbRed: Double(border.0) / 255, green: Double(border.1) / 255, blue: Double(border.2) / 255, alpha: 1))
context.setLineWidth(line)
let inner = bounds.insetBy(dx: line / 2, dy: line / 2)
context.addPath(CGPath(roundedRect: inner, cornerWidth: radius - line / 2, cornerHeight: radius - line / 2, transform: nil))
context.strokePath()

// Twice the screen's density, as the captures are.
guard let tile = context.makeImage(),
      let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: output) as CFURL, UTType.png.identifier as CFString, 1, nil)
else { fail("Cannot write \(output)") }
CGImageDestinationAddImage(destination, tile, [kCGImagePropertyDPIWidth: 144, kCGImagePropertyDPIHeight: 144] as CFDictionary)
guard CGImageDestinationFinalize(destination) else { fail("Cannot write \(output)") }
print("\(output): \(tileWidth)×\(tileHeight), from \(Int(part.width))×\(Int(part.height)) at \(Int(rect[0])),\(Int(rect[1])) in the window")
