import AppKit
import SwiftTerm
import Synchronization

/// A chat's terminal: SwiftTerm's, which also knows the project's folder. Harnesses name files from there, as
/// `src/cart.ts:42`, and SwiftTerm on its own looks for them in the folder the app was started in.
final class ChatTerminal: LocalProcessTerminalView {
    /// The project's folder. Set as the terminal is made.
    var folder = ""

    /// The file that a path in the terminal names, and its line, when the file is there. A web address names none.
    static func file(_ link: String, folder: String) -> (url: URL, line: Int?)? {
        guard !link.contains("://") else { return nil }
        // SwiftTerm takes a sentence's full stop with the path before it, and what follows a space up to the next dot or
        // slash, as a name may have both. What it took as a whole comes first.
        let word = link.prefix { $0 != " " }, plain = word.replacing(/[.,;:!?]+$/, with: "")
        for link in [link, String(word), String(plain)] {
            // A file may be called "notes:12" itself.
            if let url = ChatFiles.resolve(link, folder: folder) { return (url, nil) }
            let (path, line) = ChatFiles.located(link)
            if line != nil, let url = ChatFiles.resolve(path, folder: folder) { return (url, line) }
        }
        return nil
    }

    /// Without this SwiftTerm refuses such a path: the pointer over it says so, and so does a click.
    override func resolveLocalLink(_ link: String, shellDirectory: URL?) -> TerminalLocalLinkResolution {
        Self.file(link, folder: folder).map { .file($0.url) } ?? .useDefault
    }
    /// SwiftTerm opens no file that could run code, and shows no hand over it. Here a click shows it in the editor.
    override func pointerShowsHand(overLink link: String, isExplicit: Bool) -> Bool {
        super.pointerShowsHand(overLink: link, isExplicit: isExplicit) || !isExplicit && Self.file(link, folder: folder) != nil
    }
}

/// The glyph of `⎿`, which Claude Code puts before what a tool said, from a font whose own is as wide as a letter. The
/// system's monospaced font has none, and macOS takes a Japanese font's, twice as wide with most of it empty: SwiftTerm
/// draws that at two thirds of its size to make it fit. A font that has the sign keeps its own.
final class TerminalGlyphs: TerminalGlyphFallbackProvider {
    static let shared = TerminalGlyphs()
    static let sign: Unicode.Scalar = "\u{23BF}"
    static let face = "STIXTwoMath-Regular"
    let generation: UInt64 = 1
    /// SwiftTerm asks from the thread it draws on, and wants the same font each time.
    private let fonts = Mutex<[CGFloat: CTFont]>([:])

    func placementPolicy(for scalar: Unicode.Scalar) -> TerminalGlyphPlacementPolicy? {
        scalar == Self.sign ? TerminalGlyphPlacementPolicy(placement: .icon, maximumCellWidth: 1) : nil
    }
    func fallbackFont(forPointSize size: CGFloat) -> CTFont? {
        fonts.withLock { fonts in
            if let font = fonts[size] { return font }
            let font = CTFontCreateWithName(Self.face as CFString, size, nil)
            // A Mac without the font answers with another one.
            guard CTFontCopyPostScriptName(font) as String == Self.face else { return nil }
            fonts[size] = font
            return font
        }
    }
}
