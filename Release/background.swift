// Draws the picture behind the icons in the disk image's window, as Release/background.tiff.
//
//     swift Release/background.swift Release/background.tiff
//
// The picture is black on white and nothing else, as the app's icon is. It is 660 points wide, as
// the window is, and taller than the window's 400. The file holds it twice, for standard and for
// Retina screens.
// The icons sit at (170, 190) and (490, 190), as Release/DS_Store places them: the arrow points from
// one to the other. A second argument names a PNG to write as well, for a look at the result.

import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

let width = 660.0, height = 460.0
let app = CGPoint(x: 170, y: 190), applications = CGPoint(x: 490, y: 190)

let white = CGColor(gray: 1, alpha: 1), black = CGColor(gray: 0, alpha: 1)

func draw(scale: Double) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(data: nil, width: Int(width * scale), height: Int(height * scale), bitsPerComponent: 8,
                            bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    // Points from the top left corner, as Finder counts them.
    context.translateBy(x: 0, y: height * scale)
    context.scaleBy(x: scale, y: -scale)

    context.setFillColor(white)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))

    // The arrow, from the app to Applications, in the shapes of the icon: a row of five squares, and
    // the prompt's chevron as its head.
    let unit = 7.0, head = 49.0
    // The chevron as the icon has it (ShellstarMark), measured from the corner of its own box, 241.67 by 390.
    let chevron = [(0.0, 46.67), (148.33, 195.0), (0.0, 343.33), (46.67, 390.0), (241.67, 195.0), (46.67, 0.0)]
    let size = head / 390
    let length = 10 * unit + 241.67 * size
    // On whole points, so that the squares have sharp edges on a standard screen too.
    let left = ((app.x + applications.x) / 2 - length / 2).rounded()
    let top = (app.y - unit / 2).rounded(.down)
    context.setFillColor(black)
    for column in stride(from: 0, to: 10, by: 2) {
        context.fill(CGRect(x: left + Double(column) * unit, y: top, width: unit, height: unit))
    }
    let corner = CGPoint(x: left + 10 * unit, y: top + unit / 2 - head / 2)
    context.beginPath()
    context.addLines(between: chevron.map { CGPoint(x: corner.x + $0.0 * size, y: corner.y + $0.1 * size) })
    context.closePath()
    context.fillPath()

    // The words below.
    let words = NSAttributedString(string: "Drag Shellstar into Applications", attributes: [
        .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium),
        .foregroundColor: NSColor.black,
        .kern: 0.2,
    ])
    let line = CTLineCreateWithAttributedString(words)
    let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
    context.saveGState()
    context.translateBy(x: (width - bounds.width) / 2, y: 338)
    context.scaleBy(x: 1, y: -1)
    context.textPosition = .zero
    CTLineDraw(line, context)
    context.restoreGState()

    return context.makeImage()!
}

let arguments = CommandLine.arguments
guard arguments.count >= 2 else {
    FileHandle.standardError.write(Data("usage: swift Release/background.swift <background.tiff> [preview.png]\n".utf8))
    exit(64)
}
let tiff = CGImageDestinationCreateWithURL(URL(fileURLWithPath: arguments[1]) as CFURL, UTType.tiff.identifier as CFString, 2, nil)!
for scale in [1.0, 2.0] {
    CGImageDestinationAddImage(tiff, draw(scale: scale), [
        kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale,
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 5],
    ] as CFDictionary)
}
guard CGImageDestinationFinalize(tiff) else { exit(1) }
if arguments.count >= 3 {
    let png = CGImageDestinationCreateWithURL(URL(fileURLWithPath: arguments[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(png, draw(scale: 2), nil)
    guard CGImageDestinationFinalize(png) else { exit(1) }
}
