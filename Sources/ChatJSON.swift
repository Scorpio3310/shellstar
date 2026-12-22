import Foundation

/// The JSON that harnesses write, made ready for Swift's decoders.
///
/// JavaScript cuts text by UTF-16 units, so a harness that runs on Node or Bun can cut an emoji in two, as it does where it
/// shortens a tool's output. `JSON.stringify` then writes the half that is left as an escape of its own (`"abc \ud83d"`).
/// Swift's decoders refuse the string that holds one: a tool's output was read as empty, and a permission request as no
/// request the app knows, which it refused without asking the person. Every line a harness writes goes through `mended`
/// before it is decoded.
enum ChatJSON {
    /// The JSON with every half of a surrogate pair that stands alone written as U+FFFD, the character for text that
    /// could not be read. JSON without one comes back as it is, without a copy.
    static func mended(_ json: Data) -> Data {
        guard mentions(json) else { return json }
        return json.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var out = Data(capacity: json.count)
            var index = 0, kept = 0, lone = false
            while index < bytes.count {
                guard bytes[index] == backslash else { index += 1; continue }
                guard let unit = unit(bytes, at: index) else {
                    // Another escape, `\\` among them: what it escapes begins none.
                    index += 2
                    continue
                }
                switch unit {
                case 0xD800 ..< 0xDC00 where self.unit(bytes, at: index + 6).map { (0xDC00 ..< 0xE000).contains($0) } ?? false:
                    index += 12
                case 0xD800 ..< 0xE000:
                    lone = true
                    out.append(contentsOf: bytes[kept ..< index])
                    out.append(contentsOf: Array(#"\ufffd"#.utf8))
                    index += 6
                    kept = index
                default:
                    index += 6
                }
            }
            guard lone else { return json }
            out.append(contentsOf: bytes[kept...])
            return out
        }
    }
    static func mended(_ json: some StringProtocol) -> Data { mended(Data(json.utf8)) }

    private static let backslash = UInt8(ascii: "\\")

    /// Whether the JSON may hold an escaped surrogate: `\ud` or `\uD` is somewhere in it.
    private static func mentions(_ json: Data) -> Bool {
        json.withUnsafeBytes { bytes in
            guard let start = bytes.baseAddress else { return false }
            return memmem(start, bytes.count, #"\ud"#, 3) != nil || memmem(start, bytes.count, #"\uD"#, 3) != nil
        }
    }

    /// The UTF-16 unit of a `\uXXXX` at `index`. Nil for anything else there.
    private static func unit(_ bytes: UnsafeRawBufferPointer, at index: Int) -> UInt32? {
        guard index + 6 <= bytes.count, bytes[index] == backslash, bytes[index + 1] == UInt8(ascii: "u") else { return nil }
        var value: UInt32 = 0
        for byte in bytes[index + 2 ..< index + 6] {
            guard let digit = Character(Unicode.Scalar(byte)).hexDigitValue else { return nil }
            value = value << 4 | UInt32(digit)
        }
        return value
    }
}
