// Draws a page of HTML as a picture for the README, three times as dense as the page is wide.
//
//     swift docs/images/page.swift <page.html> <width> <picture.png> [--dark]
//
// The width is the page's own, in points, and the picture is as high as the page. --dark gives the page's root the
// class "dark". Where the page has no ground of its own, the picture is see-through. Nothing comes on screen, and the
// page loads nothing: it is one file.
import AppKit
import WebKit

let scale = 3.0
var words = Array(CommandLine.arguments.dropFirst())
let dark = words.contains("--dark")
words.removeAll { $0 == "--dark" }
guard words.count == 3, let width = Double(words[1]) else {
    FileHandle.standardError.write(Data("page.swift <page.html> <width> <picture.png> [--dark]\n".utf8))
    exit(2)
}

final class Drawing: NSObject, WKNavigationDelegate {
    let width: Double, scale: Double, dark: Bool, output: String
    init(width: Double, scale: Double, dark: Bool, output: String) {
        (self.width, self.scale, self.dark, self.output) = (width, scale, dark, output)
    }

    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor [width, scale, dark, output] in
            let script = """
            document.documentElement.classList.toggle('dark', dark);
            document.body.style.zoom = scale;
            await new Promise(done => setTimeout(done, 300));
            return Math.ceil(document.body.getBoundingClientRect().height);
            """
            do {
                let answer = try await view.callAsyncJavaScript(script, arguments: ["dark": dark, "scale": scale], in: nil, contentWorld: .page)
                guard let height = (answer as? NSNumber)?.doubleValue else { throw CocoaError(.fileReadUnknown) }
                view.setFrameSize(NSSize(width: width * scale, height: height))
                try await Task.sleep(for: .seconds(1))
                let image = try await view.takeSnapshot(configuration: WKSnapshotConfiguration())
                // One pixel for each point of the enlarged page, whatever the screen's density is.
                let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * scale), pixelsHigh: Int(height), bitsPerSample: 8,
                                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
                NSGraphicsContext.current?.imageInterpolation = .high
                image.draw(in: NSRect(x: 0, y: 0, width: width * scale, height: height))
                NSGraphicsContext.current?.flushGraphics()
                try picture.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
                print("\(output): \(picture.pixelsWide) x \(picture.pixelsHigh)")
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("\(error)\n".utf8))
                exit(1)
            }
        }
    }
}

NSApplication.shared.setActivationPolicy(.prohibited)
let drawing = Drawing(width: width, scale: scale, dark: dark, output: words[2])
let view = WKWebView(frame: NSRect(x: 0, y: 0, width: width * scale, height: 900))
view.navigationDelegate = drawing
view.setValue(false, forKey: "drawsBackground")
let page = URL(fileURLWithPath: words[0])
view.loadFileURL(page, allowingReadAccessTo: page)
NSApplication.shared.run()
