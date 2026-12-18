import AppKit
import WebKit

/// Draws a page's icon small in WebKit, not in the app. A web view of its own, hidden and without network, decodes the
/// picture as a web content process decodes the pictures of a page, and gives back only its pixels: the app reads no
/// picture format itself, so a picture made to harm a decoder meets the sandboxed process that the page it came from
/// runs in anyway.
@MainActor final class BrowserIconPainter: NSObject, WKNavigationDelegate {
    static let shared = BrowserIconPainter()
    /// How long the web view stays after its last picture, for the next page's icon.
    static let rest: Duration = .seconds(30)
    /// The most pixels a side of a picture may have.
    nonisolated static let mostSide = 1024
    /// The page it paints in. Nothing may load in it but a picture from the script's own bytes.
    static let page = #"<!doctype html><meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src blob:"><title>Icons</title>"#

    private var view: WKWebView?
    private var ready = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var painting = 0
    private var resting: Task<Void, Never>?

    /// Whether its web view is open, for the tests.
    var open: Bool { view != nil }

    /// The icon in a page's answer, a `data:` URL of its bytes, drawn at `BrowserTab.iconPixels` a side and shown at
    /// half that in points. PNG, ICO, GIF, JPEG, WebP and BMP of at most 1024 pixels a side, and SVG without a DOCTYPE
    /// of its own; anything else is none.
    func paint(_ answer: String) async -> NSImage? {
        guard let bytes = Self.bytes(of: answer) else { return nil }
        painting += 1
        resting?.cancel()
        defer {
            painting -= 1
            if painting == 0 { rest() }
        }
        guard let view = await opened() else { return nil }
        let found = try? await view.callAsyncJavaScript(Self.script, arguments: ["bytes": bytes, "side": BrowserTab.iconPixels,
                                                                                 "most": Self.mostSide], in: nil, contentWorld: .page)
        guard let pixels = (found as? String).flatMap({ Data(base64Encoded: $0) }) else { return nil }
        return Self.image(pixels)
    }

    /// The base64 of an answer's bytes: a `data:` URL in base64 of at most `BrowserTab.iconBytes`, and some.
    nonisolated static func bytes(of answer: String) -> String? {
        guard answer.hasPrefix("data:"), answer.utf8.count <= BrowserTab.iconBytes * 4 / 3 + 200, let comma = answer.firstIndex(of: ","),
              answer[..<comma].lowercased().hasSuffix(";base64") else { return nil }
        let text = String(answer[answer.index(after: comma)...])
        guard let data = Data(base64Encoded: text), !data.isEmpty, data.count <= BrowserTab.iconBytes else { return nil }
        return text
    }

    /// The picture from the painter's pixels: rows of RGBA, top first, not premultiplied, in sRGB.
    nonisolated static func image(_ pixels: Data) -> NSImage? {
        let side = BrowserTab.iconPixels
        guard pixels.count == side * side * 4,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bitmapFormat: .alphaNonpremultiplied,
                                         bytesPerRow: side * 4, bitsPerPixel: 32),
              let target = rep.bitmapData else { return nil }
        pixels.copyBytes(to: target, count: pixels.count)
        guard let tagged = rep.retagging(with: .sRGB) else { return nil }
        tagged.size = NSSize(width: side / 2, height: side / 2)
        let image = NSImage(size: tagged.size)
        image.addRepresentation(tagged)
        return image
    }

    /// The web view, loaded: made when the first picture comes, again after it has rested or its process ended.
    private func opened() async -> WKWebView? {
        if let view, ready { return view }
        if view == nil {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.defaultWebpagePreferences.allowsContentJavaScript = false
            configuration.mediaTypesRequiringUserActionForPlayback = .all
            let made = WKWebView(frame: NSRect(x: 0, y: 0, width: 64, height: 64), configuration: configuration)
            made.navigationDelegate = self
            view = made
            ready = false
            made.loadHTMLString(Self.page, baseURL: nil)
        }
        await withCheckedContinuation { waiting.append($0) }
        return ready ? view : nil
    }

    private func loaded(_ done: Bool) {
        ready = done
        if !done { close() }
        let woken = waiting
        waiting = []
        for each in woken { each.resume() }
    }

    private func rest() {
        resting?.cancel()
        resting = Task { [weak self] in
            try? await Task.sleep(for: Self.rest)
            guard !Task.isCancelled, let self, self.painting == 0 else { return }
            self.close()
        }
    }

    /// Lets the web view go. A picture that waits for it gets none.
    func close() {
        view?.navigationDelegate = nil
        view?.stopLoading()
        view = nil
        ready = false
        let woken = waiting
        waiting = []
        for each in woken { each.resume() }
    }

    // MARK: Navigation: only the page it was given

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        webView === view && !ready && navigationAction.request.url?.absoluteString == "about:blank" ? .allow : .cancel
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === view, !ready { loaded(true) }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if webView === view, !ready { loaded(false) }
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if webView === view, !ready { loaded(false) }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === view { close() }
    }

    /// Decodes `bytes` (base64) in the page and draws the picture fitted into a square of `side` pixels, in its middle.
    /// Returns the square's pixels in base64, or null for no picture of the kinds an icon may be.
    static let script = #"""
    const raw = atob(bytes), data = new Uint8Array(raw.length);
    for (let i = 0; i < raw.length; i++) data[i] = raw.charCodeAt(i);
    const decoder = new TextDecoder("utf-8");
    const head = decoder.decode(data.subarray(0, 1024)).trim().toLowerCase();
    let picture, width, height, address = null;
    try {
      if (head.startsWith("<svg") || head.startsWith("<?xml")) {
        const whole = decoder.decode(data).toLowerCase();
        // Entities of its own could make a small file a large one.
        if (!whole.includes("<svg") || whole.includes("<!doctype") || whole.includes("<!entity")) return null;
        address = URL.createObjectURL(new Blob([data], { type: "image/svg+xml" }));
        picture = new Image();
        picture.src = address;
        await picture.decode();
        width = picture.naturalWidth || side;
        height = picture.naturalHeight || side;
      } else {
        // The kinds of picture a site's icon is: PNG, GIF, JPEG, ICO, BMP and WebP.
        const starts = (...start) => start.every((value, index) => data[index] === value);
        const known = starts(0x89, 0x50, 0x4E, 0x47) || starts(0x47, 0x49, 0x46, 0x38) || starts(0xFF, 0xD8, 0xFF)
          || starts(0, 0, 1, 0) || starts(0x42, 0x4D)
          || (starts(0x52, 0x49, 0x46, 0x46) && data[8] === 0x57 && data[9] === 0x45 && data[10] === 0x42 && data[11] === 0x50);
        if (!known) return null;
        picture = await createImageBitmap(new Blob([data]));
        width = picture.width;
        height = picture.height;
      }
      if (!(width >= 1 && height >= 1 && width <= most && height <= most)) return null;
      const canvas = new OffscreenCanvas(side, side), context = canvas.getContext("2d");
      context.imageSmoothingEnabled = true;
      context.imageSmoothingQuality = "high";
      const scale = Math.min(side / width, side / height), w = width * scale, h = height * scale;
      context.drawImage(picture, (side - w) / 2, (side - h) / 2, w, h);
      const pixels = context.getImageData(0, 0, side, side).data;
      let text = "";
      for (let i = 0; i < pixels.length; i += 8192) text += String.fromCharCode.apply(null, pixels.subarray(i, i + 8192));
      return btoa(text);
    } catch (error) {
      return null;
    } finally {
      if (picture && picture.close) picture.close();
      if (address) URL.revokeObjectURL(address);
    }
    """#
}
