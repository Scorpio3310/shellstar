import Foundation

/// The name of a far end as the Network page shows it. A program chose it, perhaps one that wants to be let out, so it is shown as
/// it goes over the wire and never as something it only looks like: letters of other scripts as their `xn--` name, and what is
/// no part of a name as a mark. Where it has to be cut it is cut at its start: whose site it is stands at the end.
enum NetName {
    static func shown(_ name: String) -> String {
        if name.unicodeScalars.allSatisfy({ (0x21 ... 0x7E).contains($0.value) }) { return name }
        // Only of what is nothing but a name: of `good.example/…evil.example` an address has the first part alone.
        if name.unicodeScalars.allSatisfy({ $0.properties.isAlphabetic || $0.properties.numericType != nil || $0.properties.generalCategory == .nonspacingMark || ".-_".unicodeScalars.contains($0) }),
           let wire = URL(string: "https://" + name)?.host(percentEncoded: false), wire.contains("xn--"), wire.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }) { return wire }
        return name.unicodeScalars.map { (0x21 ... 0x7E).contains($0.value) ? String($0) : "‹U+" + String(repeating: "0", count: max(0, 4 - String($0.value, radix: 16).count)) + String($0.value, radix: 16, uppercase: true) + "›" }.joined()
    }
    /// The end of it, where it is longer: `…login.example.com.evil.net`.
    static func cut(_ name: String, _ most: Int = 40) -> String { end(shown(name), most) }
    /// The same of what is no program's word, such as "The model", or is shown already.
    static func end(_ name: String, _ most: Int) -> String { name.count <= most ? name : "…" + name.suffix(most - 1) }
    /// A program's words or a tool's name, in one line and not without end.
    static func words(_ text: String, _ most: Int = 120) -> String {
        let line = ChatMarks.shown(text.prefix(most * 4).split(whereSeparator: \.isWhitespace).joined(separator: " "))
        return line.count <= most ? line : line.prefix(most - 1) + "…"
    }
}
