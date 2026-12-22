import Foundation

/// The size a chat's page is laid out at. The pane's own size, or a fixed one in CSS pixels, such as a phone's,
/// which the pane shows whole: centred, and made smaller when the pane is smaller than it.
struct BrowserViewport: Sendable, Equatable {
    /// Nil: the page takes the pane's size (or the tab's own window's while no pane shows it).
    var size: CGSize?
    /// The device it was chosen as, if it was: `phone`, `tablet`…
    var device: String?

    static let fit = BrowserViewport(size: nil, device: nil)

    struct Device: Sendable, Equatable, Identifiable {
        let id: String
        /// What the pane's menu calls it.
        let name: String
        let size: CGSize
        let symbol: String
    }
    /// The sizes the pane offers and the agent names, in the order the menu shows them. Common CSS viewports,
    /// not any one maker's devices.
    static let devices: [Device] = [
        Device(id: "phone-small", name: "Small Phone", size: CGSize(width: 375, height: 667), symbol: "iphone.gen1"),
        Device(id: "phone", name: "Phone", size: CGSize(width: 390, height: 844), symbol: "iphone"),
        Device(id: "phone-large", name: "Large Phone", size: CGSize(width: 430, height: 932), symbol: "iphone"),
        Device(id: "tablet", name: "Tablet", size: CGSize(width: 820, height: 1180), symbol: "ipad"),
        Device(id: "tablet-landscape", name: "Tablet, Landscape", size: CGSize(width: 1180, height: 820), symbol: "ipad.landscape"),
        Device(id: "laptop", name: "Laptop", size: CGSize(width: 1280, height: 800), symbol: "laptopcomputer"),
        Device(id: "desktop", name: "Desktop", size: CGSize(width: 1440, height: 900), symbol: "desktopcomputer"),
    ]
    /// The smallest and largest width or height a page can be given.
    static let smallest: CGFloat = 200, largest: CGFloat = 4000

    /// A device by its id or the menu's name for it, or `fit`. Case, spaces, underscores and commas aside:
    /// `Phone`, `tablet landscape`, `Small Phone`, `phone_large`. Nil for anything else.
    static func named(_ text: String) -> BrowserViewport? {
        let id = key(text)
        if ["fit", "fit-to-pane", "pane"].contains(id) { return .fit }
        guard let device = devices.first(where: { $0.id == id || key($0.name) == id }) else { return nil }
        return BrowserViewport(size: device.size, device: device.id)
    }
    /// The device a maker's name or a common word stands for: `iPhone 15`, `mobile`, `iPad`. Nil for anything else.
    static func near(_ text: String) -> String? {
        let words = key(text).split(separator: "-").map(String.init)
        func has(_ names: String...) -> Bool { words.contains { word in names.contains { word == $0 } } }
        if has("ipad", "tablets") { return has("landscape") ? "tablet-landscape" : "tablet" }
        if has("iphone", "pixel", "galaxy", "android", "mobile", "smartphone", "phones") {
            if has("landscape") { return nil }
            return has("se", "mini", "small") ? "phone-small" : has("max", "plus", "ultra", "xl", "large") ? "phone-large" : "phone"
        }
        if has("macbook", "notebook") { return "laptop" }
        if has("imac", "monitor", "pc") { return "desktop" }
        return ["reset", "default", "auto"].contains(key(text)) ? "fit" : nil
    }
    /// `390x844`, `390 × 844`: a width and a height.
    static func measures(_ text: String) -> (Int?, Int?)? {
        guard let match = text.lowercased().wholeMatch(of: /\s*(\d{3,4})(?:px)?\s*[x×*]\s*(\d{3,4})(?:px)?\s*/),
              let width = Int(match.1), let height = Int(match.2) else { return nil }
        return (width, height)
    }
    /// A size of its own, when both sides are within reach. Nil otherwise.
    static func sized(width: Int, height: Int) -> BrowserViewport? {
        let size = CGSize(width: width, height: height)
        guard (smallest ... largest).contains(size.width), (smallest ... largest).contains(size.height) else { return nil }
        return BrowserViewport(size: size, device: devices.first { $0.size == size }?.id)
    }
    private static func key(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: ",", with: "")
            .split(whereSeparator: { $0 == " " || $0 == "_" || $0 == "-" }).joined(separator: "-")
    }

    /// The device of the menu this is, if it is one.
    var known: Device? { device.flatMap { id in Self.devices.first { $0.id == id } } }
    /// The same size turned on its side: a phone in landscape, a tablet upright. Fit stays fit.
    var rotated: BrowserViewport {
        guard let size else { return self }
        return Self.sized(width: Int(size.height), height: Int(size.width)) ?? self
    }

    /// In a sentence or a menu: `Phone (390 × 844)`, `390 × 700`, or `Fit to Pane`.
    var label: String {
        guard let size else { return "Fit to Pane" }
        let numbers = Self.numbers(size)
        guard let known else { return numbers }
        return "\(known.name) (\(numbers))"
    }
    /// Under the page in the pane: `Phone · 390 × 844 · 74 %`, the share only when the page is shown smaller.
    func caption(scale: CGFloat) -> String {
        guard let size else { return "" }
        var parts = [Self.numbers(size)]
        if let known { parts.insert(known.name, at: 0) }
        // A page shown smaller never reads as 100 %.
        if scale < 1 { parts.append("\(min(99, max(1, Int((scale * 100).rounded())))) %") }
        return parts.joined(separator: " · ")
    }
    static func numbers(_ size: CGSize) -> String { "\(Int(size.width)) × \(Int(size.height))" }
}
