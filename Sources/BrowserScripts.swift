import Foundation
import WebKit

/// An element of the page as the model sees it.
struct PageElement: Codable, Sendable, Equatable {
    /// `e12`: valid until the page navigates, or the element leaves the page. No later page of the tab gives it again.
    var ref: String
    /// The ARIA role, given or implicit: `button`, `link`, `textbox`, `checkbox`, `combobox`, `heading`…
    var role: String
    /// The accessible name, shortened.
    var name: String
    var value: String?
    /// `disabled`, `checked`, `mixed`, `pressed`, `expanded`, `collapsed`, `selected`, `current`, `required`,
    /// `readonly`, `invalid`, `focused`.
    var states: [String] = []
    /// The box in the viewport, CSS pixels from its top left.
    var x: Double = 0
    var y: Double = 0
    var width: Double = 0
    var height: Double = 0
    /// A word after the states: the kind of field when it says how to fill it (`date`, `time`, `color`, `file`…),
    /// or `not readable` for a frame from another site.
    var note: String? = nil
    /// Words that stand beside it, for one of several with its name: `#1042 Ada Lovelace`.
    var near: String? = nil
    /// The row or card it stands in, for one that was looked for.
    var row: PageRow? = nil
    /// Text of the page that was found, no control: a snapshot does not list it.
    var plain: Bool? = nil
    /// It was on the page before, where a list of the page had no room for it.
    var old: Bool? = nil

    enum CodingKeys: String, CodingKey { case ref, role, name, value, states, x, y, width, height, note, near, row, plain, old }
}

/// A row of a table, an item of a list or a card, with the controls in it but the one that was looked for.
struct PageRow: Codable, Sendable, Equatable {
    var text: String
    /// Its line in the list of a long table, which gives way to the row itself once it was looked for.
    var listed: String? = nil
    /// The text between its controls, as a snapshot with `all` has it.
    var lines: [String] = []
    var controls: [PageElement]
    /// `  in the row "#1042 Ada Lovelace €336.00": button "Edit" [e177], button "Delete" [e178]`. Of the row itself, or a
    /// cell of it, only the controls. Nil when there are too many to be one thing's.
    func line(of element: PageElement) -> String? {
        guard controls.count <= 8 else { return nil }
        let list = controls.map { String($0.line.dropFirst(2)) }.joined(separator: ", ")
        return element.role == "row" || text.isEmpty ? "  with " + list : "  in the row \"\(PageElement.quoted(text))\": " + list
    }
}

/// Rows of a long table that a list of the page leaves out.
struct PageFold: Codable, Sendable, Equatable {
    /// How many elements, and how many lines of text, come before it.
    var at: Int
    var text: Int
    var rows: Int
    /// What can be done in each row: `button "Edit"`, `button "Delete"`.
    var acts: [String]? = nil
    var line: String { "… \(rows) more rows of this table" + (acts.map { $0.isEmpty ? "" : ". In each row: " + $0.joined(separator: ", ") } ?? "") }
}

/// A part of the page that scrolls by itself, with more above or below than is in view.
struct PageBox: Codable, Sendable, Equatable {
    /// How many elements, and how many lines of text, come before its end.
    var at: Int
    var text: Int
    var above: Bool
    var below: Bool
    /// It has drawn only what is in view, as a long list does: the rest is not on the page yet.
    var partly = false
    var line: String {
        "… this part \(partly ? "draws only what is in view" : "scrolls by itself"): more \(above && below ? "above and below" : above ? "above" : "below")"
    }
}

/// What a scroll moves: the page, or a part of it that scrolls by itself, and where that is scrolled to.
struct PageScroller: Codable, Sendable, Equatable {
    /// A part of the page, not the page itself.
    var own: Bool
    /// A wheel over the middle of the page moves it. Else it is moved by script.
    var wheel: Bool
    /// Its middle, in the viewport.
    var x: Double
    var y: Double
    var left: Double
    var top: Double
    /// All it holds, and what of it is in view.
    var full: Double
    var across: Double
    var height: Double
    var width: Double
    /// Whether it has more that way.
    func more(_ way: CGVector) -> Bool {
        way.dy > 0 ? top + height < full - 2 : way.dy < 0 ? top > 1 : way.dx > 0 ? left + width < across - 2 : left > 1
    }
}

struct PageSnapshot: Codable, Sendable, Equatable {
    var url: String
    var title: String
    var elements: [PageElement]
    /// With `all`: headings and short text around the controls, in page order, as plain lines.
    var context: [String] = []
    /// More elements matched than were returned.
    var truncated = false
    /// For each line of `context`, how many elements come before it on the page.
    var anchors: [Int] = []
    /// How many elements matched beyond those returned.
    var omitted = 0
    /// Text was left out of `context`, as the page has too much of it.
    var left = false
    var folds: [PageFold] = []
    var boxes: [PageBox] = []
    /// Refs given before whose elements are on the page still, past what is listed here.
    var beyond: [String] = []
    /// The lines of `context`, by their place, that were on the page before, past what was listed then.
    var aged: [Int] = []

    enum CodingKeys: String, CodingKey { case url, title, elements, context, truncated, anchors, omitted, left, folds, boxes, beyond, aged }

    /// The lines the model reads: `- button "Save" [e3]`, `- textbox "Email" = "a@b.c" [e4] required`.
    func render() -> String {
        var lines = ["Page: \(title.isEmpty ? "(untitled)" : PageElement.shorten(title, to: 100)) — \(PageElement.shorten(url, to: 200))"]
        // Lines a hand-made snapshot has no places for go first.
        let places = anchors.count == context.count ? anchors : Array(repeating: 0, count: context.count)
        // The rows left out of long tables, and the ends of the parts that scroll, in page order.
        let asides = (folds.map { (at: $0.at, text: $0.text, line: $0.line) } + boxes.map { (at: $0.at, text: $0.text, line: $0.line) })
            .enumerated().sorted { ($0.element.at, $0.element.text, $0.offset) < ($1.element.at, $1.element.text, $1.offset) }.map(\.element)
        var next = 0, aside = 0
        /// Those before this element, each after the text that it follows.
        func rows(before index: Int) {
            while aside < asides.count, asides[aside].at <= index {
                while next < context.count, next < asides[aside].text { lines.append(context[next]); next += 1 }
                lines.append(asides[aside].line)
                aside += 1
            }
        }
        for (index, element) in elements.enumerated() {
            rows(before: index)
            while next < context.count, places[next] <= index { lines.append(context[next]); next += 1 }
            // Controls of one name are told apart by what stands beside them, with the text around them too: a small model
            // takes the first Delete it sees for the one it looks for.
            lines.append(element.placedLine)
        }
        rows(before: elements.count)
        lines += context[next...]
        if elements.isEmpty, context.isEmpty { lines.append("(nothing to act on: try all, text or a screenshot)") }
        if truncated { lines.append(omitted > 0 ? "… \(omitted) more: use scope or find" : "… more: use scope or find") }
        return lines.joined(separator: "\n")
    }
}

/// What a page tells the person without a control, and what says that it is still busy.
struct PageNotices: Codable, Sendable, Equatable {
    /// Text of live regions (status, alert, log, aria-live), the message tied to an invalid field, and an open
    /// dialog's text without its controls, in page order.
    var said: [String] = []
    /// `list "Products" (aria-busy)`, `progressbar "Uploading" 40%`.
    var busy: [String] = []
    /// Text that a step wrote and that the lists leave out: one that says what a control is called, or the end of a long line.
    var texts: [String] = []
    /// What changes by itself, as a clock or a countdown does, as it is now.
    var movers: [PageMover] = []
    /// Figures that changed a while after the mouse or the key: what came of it, or a clock. `proof` tells.
    var doubt: [PageMover] = []
    /// What a step changed that no list shows: `body got class "dark"`, `img "Lamp" shows another picture`. Not what moves by itself.
    var looks: [String] = []
    /// What has the focus since the step: `textbox "Email"`.
    var focus: String? = nil
    /// How far the page scrolled in the step, in CSS pixels: down when positive.
    var scrolled = 0
    /// The fields for which the page did not send its form, with the browser's own words: `textbox "Email": Fill out this field`.
    var refused: [String] = []
    /// How many canvases it shows, whose pictures `pictures` compares.
    var canvases = 0
}

/// A text that changes by itself: what it says now, and the ref of the control it is in.
struct PageMover: Codable, Sendable, Equatable {
    var now: String
    var ref: String?

    /// Where it stands in a line of the page, whatever its figures were at that moment. A short one, such as a countdown's last figure,
    /// only as a line of its own.
    func place(in line: String) -> Range<String.Index>? {
        let shape = NSRegularExpression.escapedPattern(for: now).replacingOccurrences(of: "[0-9]+", with: "[0-9]+", options: .regularExpression)
        guard let there = line.range(of: now) ?? line.range(of: shape, options: .regularExpression) else { return nil }
        return now.count > 2 || there == line.startIndex ..< line.endIndex ? there : nil
    }
}

/// What the page tells the person at a moment: the texts of its live regions, and what says that it is busy (see `PageNotices`).
struct PageWords: Codable, Sendable, Equatable {
    var said: [String] = []
    var busy: [String] = []
}

/// What was in doubt after a step, once it was watched for a moment.
struct PageProof: Codable, Sendable, Equatable {
    var texts: [String] = []
    var movers: [PageMover] = []
}

/// What the canvases of a page show since a step.
struct PagePictures: Codable, Sendable, Equatable {
    /// `canvas#map shows another picture`.
    var other: [String] = []
    /// One of them could not be read.
    var unread = false
}

/// What a page has under a name that was given in place of a ref.
struct PageMatch: Codable, Sendable, Equatable {
    /// The one element it names.
    var found: PageElement?
    /// How many it could mean.
    var count = 0
    /// Some of those, or, when it names none, the ones whose names come near.
    var some: [PageElement] = []
}

/// What a scroll asks of the text in view. What it gets counts as given, and is not given again.
struct PageLook: Sendable, Equatable {
    /// The most characters. A paragraph that does not fit waits for the next look, whole.
    var limit = BrowserHub.readBudget
    /// Nothing is in the reply yet: a paragraph longer than any reply begins then, or goes on, not kept back for ever.
    var empty = true
    /// Where the scroll was when it was read last. Further than a screen from it the page goes back first.
    var from: Double?
    /// How far from there it is then, in screens.
    var back = 0.85
    var across = false
    /// Lines the agent has already, from the page's list.
    var known: [String] = []
    /// All that is in view, whether given or not, and none of it counts as given.
    var peek = false
    /// Of a paragraph longer than a reply what is in view of it, which does not count as given: a scroll came for words in it.
    var glimpse = false
    /// The reply with what was given never went out: all of it is new again.
    var forget = false
    /// Several screens in one go: what is further than a screen from `from` stays passed by, and `far` says whether it was given before.
    var passing = false
}

/// The text that is in view and was not given before.
struct PageViewed: Codable, Sendable, Equatable {
    var lines: [String] = []
    /// There is more in view than there was room for.
    var more = false
    /// Where the scroll was as this was read.
    var at: Double?
    /// The page had gone further than a screen since it was read last, and has gone back: nothing was read yet. With `passing`: a text
    /// that was in no reply lies between.
    var far: Bool?
    /// The parts in view that scroll by themselves and have more, each said once a page: what is in view of them is all that is here.
    var boxes: [Box]?
    /// Text that can't be seen was left out, for the first time on this page.
    var hid: Bool?
    /// The dialog that is open in front of the page. What is behind it was not read.
    var front: String?
    struct Box: Codable, Sendable, Equatable {
        var ref: String
        /// A frame, whose own page scrolls in it.
        var frame: Bool
        var above: Bool
        var below: Bool
    }
}

/// How wide the page is against the screen it is laid out for.
struct PageWidth: Codable, Sendable, Equatable {
    /// An element that reaches past the screen's edge: `table#compare`, its name or first words, its width.
    struct Part: Codable, Sendable, Equatable {
        var what: String
        var name: String
        var width: Int
    }
    var screen: Int
    var page: Int
    /// The page hides what is past the edge instead of scrolling to it.
    var clipped: Bool
    var parts: [Part]
    var fits: Bool { page <= screen + 1 }
}

/// What the person points at in the pane, to tell the agent about.
struct PagePick: Codable, Sendable, Equatable {
    /// As a snapshot shows it. `ref` is empty unless it was kept.
    var element: PageElement
    /// A few words of the element's own text, when its name does not already say them.
    var text: String?
    /// A CSS selector that finds it again, short and as stable as the page allows: an id, a test id, a name. It is
    /// unique in the element's own document or shadow root, and there only when the element was kept.
    var selector: String?
    /// The page it is on.
    var url: String
    var title: String
}

/// What stands around a field of a form.
struct PageSurroundings: Codable, Sendable, Equatable {
    /// It shows suggestions of the page's own, and may want one of them.
    var offers = false
    /// A search, or a list of the browser's own: any words do.
    var free = false
    /// How often the words around it have the text it is given.
    var named = 0
}

/// What a click on an element met, as the page's own events tell it.
struct PagePress: Codable, Sendable, Equatable {
    /// `it` for the element it was for, `other` for something else that the press met, `page` for what lies around both.
    enum Met: String, Codable, Sendable { case it, other, page }
    /// Whether the button was down.
    var pressed = false
    /// The press, the menu of a right click and the click. Nil when no such event came.
    var press: Met?, menu: Met?, click: Met?
    /// What the press met in its place: `button "Delete" [e7]`.
    var other: String?
    /// Whether the element is under the pointer still, and else where to let go.
    var under = true
    /// The page has drawn it anew since the press. A browser gives such a one no click, but the page may have acted on the press.
    var anew = false
    var x: Double?, y: Double?
    /// The page was at work all the while and has not said what the press met. The app's own word, not the page's.
    var unheard: Bool?
    /// The element is not to be found there, nor in any other place.
    var gone: Bool { !under && x == nil }
    var place: CGPoint? { x.flatMap { x in y.map { CGPoint(x: x, y: $0) } } }
}

/// Where to act on an element, worked out right before acting: the element has been scrolled into view.
struct PageTarget: Codable, Sendable, Equatable {
    /// Its middle, in the viewport.
    var x: Double
    var y: Double
    var visible: Bool
    var enabled: Bool
    var editable: Bool
    /// Another element would get the click, such as an overlay.
    var covered: Bool
    var tag: String
    /// An input's type, lowercased: `text`, `date`, `checkbox`… Empty for other elements.
    var type = ""
    /// A field whose text is not shown, as the page or its autocomplete says: a password, a one-time code, a card's.
    var secret = false
    var role = ""
    /// The accessible name, for the step list and the reply: `Clicked "Add to cart"`.
    var name = ""
    /// A control that opens a list of options the page draws itself: `closed`, or `open`. Nil for any other.
    var opens: String? = nil
    /// A select that shows its options in the page. The list of any other is a menu of the system's.
    var listed = false
    /// The address of a link that names a port.
    var link: String? = nil
    /// What would get the click instead, when `covered`: `dialog "Sign in" [e31]`, `div#cookies "We use cookies…"`.
    var cover: String? = nil
    /// The size of its box around the middle, in the viewport, for the outline the agent's pointer draws round it.
    var width = 0.0
    var height = 0.0
    /// The box's corner radius, as its style rounds it. Nil when the page library did not say.
    var radius: Double? = nil
    /// The row of a long table it stands in, when no list has shown that row yet.
    var row: PageRow? = nil

    enum CodingKeys: String, CodingKey { case x, y, visible, enabled, editable, covered, tag, type, secret, role, name, opens, listed, link, cover, width, height, radius, row }
}

/// The page library: JavaScript installed in every frame of every page, in a world of its own that the
/// page's scripts cannot see, and the Swift calls into it.
@MainActor enum PageScripts {
    static let world = WKContentWorld.world(name: "Shellstar Agent")
    /// Installed at document start in `world`, in all frames.
    static let library = source

    /// Runs a function body with arguments in `world`, in the main frame: `BrowserTab.evaluate`, or in the checks
    /// a web view of their own.
    typealias Evaluate = @MainActor (String, [String: Any]) async throws -> Any?

    static func snapshot(_ tab: BrowserTab, scope: String? = nil, all: Bool = false, limit: Int = 200) async throws -> PageSnapshot {
        try await snapshot(evaluator(tab), scope: scope, all: all, limit: limit)
    }
    static func find(_ tab: BrowserTab, role: String?, name: String?, text: String?, limit: Int = 20) async throws -> [PageElement] {
        try await find(evaluator(tab), role: role, name: name, text: text, limit: limit)
    }
    /// Scrolls the element into view and says where it is. Throws `staleRef` for a ref the page no longer has.
    static func target(_ tab: BrowserTab, ref: String) async throws -> PageTarget { try await target(evaluator(tab), ref: ref) }
    /// Sets a field's value the way a page's framework notices: for fields that keys cannot fill, such as dates.
    static func setValue(_ tab: BrowserTab, ref: String, text: String) async throws {
        try await setValue(evaluator(tab), ref: ref, text: text)
    }
    /// Whether a field holds exactly this text.
    static func holds(_ tab: BrowserTab, ref: String, text: String) async throws -> Bool {
        try await call(evaluator(tab), "holds", Arguments(ref: ref, text: text), as: Bool.self)
    }
    /// What stands around each of these fields, with the text it is given.
    static func around(_ tab: BrowserTab, refs: [String], texts: [String]) async throws -> [PageSurroundings] {
        try await call(evaluator(tab), "around", Arguments(refs: refs, texts: texts), as: [PageSurroundings].self)
    }
    /// What a click at this point, meant for this element, has met so far, and where the element is now.
    static func struck(_ tab: BrowserTab, ref: String, at point: CGPoint, pressed: Bool, sign: String?) async throws -> PagePress {
        try await call(evaluator(tab), "struck", Arguments(ref: ref, pressed: pressed, sign: sign, x: point.x, y: point.y), as: PagePress.self)
    }
    /// Puts the caret at the end of a field's text. False where only a key can.
    static func toEnd(_ tab: BrowserTab, ref: String) async throws -> Bool { try await call(evaluator(tab), "toEnd", Arguments(ref: ref), as: Bool.self) }
    /// Chooses an option by value or label, and says the label chosen.
    static func select(_ tab: BrowserTab, ref: String, value: String) async throws -> String {
        try await select(evaluator(tab), ref: ref, value: value)
    }
    /// The readable text of the page or of one part, at most `limit` characters.
    /// With `find`, only the parts that have those words; empty when none has.
    static func text(_ tab: BrowserTab, scope: String? = nil, limit: Int = 6000, find: String? = nil) async throws -> String {
        try await text(evaluator(tab), scope: scope, limit: limit, find: find)
    }
    /// Whether the page shows this text now.
    static func contains(_ tab: BrowserTab, text: String) async throws -> Bool { try await contains(evaluator(tab), text: text) }
    /// Whether the page shows a text, an element or both, as soon as it does or after `limit`: for `wait`. Throws
    /// `staleRef` for a ref the page no longer has.
    static func comes(_ tab: BrowserTab, text: String?, ref: String?, within limit: Duration) async throws -> Bool {
        try await comes(evaluator(tab), text: text, ref: ref, within: limit)
    }
    /// The element that has the focus.
    static func focused(_ tab: BrowserTab) async throws -> PageElement? { try await focused(evaluator(tab)) }
    /// One element as a snapshot shows it now, such as a field's value after `fill`.
    static func element(_ tab: BrowserTab, ref: String) async throws -> PageElement { try await element(evaluator(tab), ref: ref) }
    /// Whether the element is on the page and visible now, without scrolling to it: for `wait`.
    static func shows(_ tab: BrowserTab, ref: String) async throws -> Bool { try await shows(evaluator(tab), ref: ref) }
    /// Where the element is now, without scrolling to it, or nil when it is gone or hidden: for the outline.
    static func placed(_ tab: BrowserTab, ref: String) async throws -> PageTarget? { try await placed(evaluator(tab), ref: ref) }
    /// What the page tells the person without a control, and what says it is still busy: for the replies to actions.
    static func notices(_ tab: BrowserTab) async throws -> PageNotices { try await notices(evaluator(tab)) }
    /// A step begins that has no element of its own, such as a key: `notices` tells what is seen since. `target` begins one too.
    static func watch(_ tab: BrowserTab) async throws { _ = try await call(evaluator(tab), "watch", Arguments(), as: Bool.self) }
    /// What the page says just before a step. Nil when nothing in it changed since the last reply.
    static func before(_ tab: BrowserTab) async throws -> PageWords? { try await answer(evaluator(tab), "before", Arguments(), as: PageWords.self) }
    /// Watches what is in doubt after a step for up to 1.2 seconds: whether it goes on by itself.
    static func proof(_ tab: BrowserTab) async throws -> PageProof { try await call(evaluator(tab), "proof", Arguments(), as: PageProof.self) }
    /// What the canvases show since the step. Slower than all else, and asked only when nothing else was seen.
    static func pictures(_ tab: BrowserTab) async throws -> PagePictures { try await call(evaluator(tab), "pictures", Arguments(), as: PagePictures.self) }
    /// The element a name stands for, as a snapshot names it: `field`: only among what can be filled in.
    static func locate(_ tab: BrowserTab, name: String, field: Bool) async throws -> PageMatch { try await locate(evaluator(tab), name: name, field: field) }
    /// An option by its label or value: of a group of radio buttons, or of the list that a control of the page has opened.
    static func option(_ tab: BrowserTab, ref: String, value: String) async throws -> PageElement {
        try await call(evaluator(tab), "option", Arguments(ref: ref, value: value), as: PageElement.self)
    }
    /// What a scroll that way moves: the part of the page around an element, or what a wheel over the page's middle moves.
    /// Nil for an element that is not in view.
    static func scroller(_ tab: BrowserTab, ref: String?, way: CGVector) async throws -> PageScroller? {
        try await answer(evaluator(tab), "scroller", Arguments(ref: ref, x: Double(way.dx), y: Double(way.dy)), as: PageScroller.self)
    }
    /// Where that is scrolled to now.
    static func scrolled(_ tab: BrowserTab) async throws -> PageScroller { try await call(evaluator(tab), "scrolled", Arguments(), as: PageScroller.self) }
    /// Scrolls it by script.
    static func shift(_ tab: BrowserTab, by delta: CGVector) async throws -> PageScroller {
        try await call(evaluator(tab), "shift", Arguments(x: Double(delta.dx), y: Double(delta.dy)), as: PageScroller.self)
    }
    /// The text that came into view and was in no reply yet.
    static func viewed(_ tab: BrowserTab, _ look: PageLook) async throws -> PageViewed {
        try await call(evaluator(tab), "viewed", Arguments(limit: look.limit, from: look.from, back: look.back, across: look.across, empty: look.empty, known: look.known,
                                                           peek: look.peek, glimpse: look.glimpse, forget: look.forget, passing: look.passing), as: PageViewed.self)
    }
    /// Whether the page is wider than its screen, and what makes it so.
    static func wide(_ tab: BrowserTab) async throws -> PageWidth { try await wide(evaluator(tab)) }

    /// Through a tab, whose pages count their refs on from one another: a ref of an earlier page never names an
    /// element of this one.
    static func evaluator(_ tab: BrowserTab) -> Evaluate {
        { body, arguments in
            guard arguments["request"] != nil else { return try await tab.evaluate(body, arguments: arguments, in: world) }
            let result = try await tab.evaluate(body, arguments: arguments.merging(["base": tab.refs]) { $1 }, in: world)
            if let top = (result as? String).flatMap(top) { tab.refs = max(tab.refs, top) }
            return result
        }
    }
    /// The highest ref a page has given, which its answer begins with: `{"top":57,…`.
    static func top(_ answer: String) -> Int? {
        let head = #"{"top":"#
        guard answer.hasPrefix(head) else { return nil }
        return Int(answer.dropFirst(head.count).prefix { $0.isNumber })
    }

    /// The element under a point of the viewport (CSS pixels from its top left), as the person points at it in the
    /// pane: the nearest one a snapshot would list, else the nearest that says what it is (a heading, a picture, a
    /// short block of text), else the one under the point. `keep`: give it a ref from the snapshots' own map, so
    /// that a later snapshot shows the same ref, and a selector; without, only say what it is, as the pointer
    /// moves. Nil where there is no element, or only the page's background, such as outside the page.
    static func inspect(_ tab: BrowserTab, at point: CGPoint, keep: Bool) async throws -> PagePick? {
        try await inspect(evaluator(tab), at: point, keep: keep)
    }
    static func inspect(_ evaluate: Evaluate, at point: CGPoint, keep: Bool) async throws -> PagePick? {
        guard point.x.isFinite, point.y.isFinite else { return nil }
        return try await answer(evaluate, "inspect", Arguments(x: Double(point.x), y: Double(point.y), keep: keep), as: PagePick.self)
    }

    // The same calls through any evaluator, so that the checks can run the library in a web view of their own.

    static func snapshot(_ evaluate: Evaluate, scope: String? = nil, all: Bool = false, limit: Int = 200) async throws -> PageSnapshot {
        try await call(evaluate, "snapshot", Arguments(scope: scope, all: all, limit: limit), as: PageSnapshot.self)
    }
    static func find(_ evaluate: Evaluate, role: String?, name: String?, text: String?, limit: Int = 20) async throws -> [PageElement] {
        try await call(evaluate, "find", Arguments(role: role, name: name, text: text, limit: limit), as: [PageElement].self)
    }
    static func target(_ evaluate: Evaluate, ref: String) async throws -> PageTarget {
        try await call(evaluate, "target", Arguments(ref: ref), as: PageTarget.self)
    }
    static func setValue(_ evaluate: Evaluate, ref: String, text: String) async throws {
        _ = try await call(evaluate, "setValue", Arguments(ref: ref, text: text), as: String.self)
    }
    static func select(_ evaluate: Evaluate, ref: String, value: String) async throws -> String {
        try await call(evaluate, "select", Arguments(ref: ref, value: value), as: String.self)
    }
    static func text(_ evaluate: Evaluate, scope: String? = nil, limit: Int = 6000, find: String? = nil) async throws -> String {
        try await call(evaluate, "text", Arguments(scope: scope, text: nil, limit: limit, find: find), as: String.self)
    }
    static func contains(_ evaluate: Evaluate, text: String) async throws -> Bool {
        try await call(evaluate, "contains", Arguments(text: text), as: Bool.self)
    }
    static func comes(_ evaluate: Evaluate, text: String?, ref: String?, within limit: Duration) async throws -> Bool {
        try await call(evaluate, "comes", Arguments(ref: ref, text: text, limit: Int(limit / .milliseconds(1))), as: Bool.self)
    }
    static func focused(_ evaluate: Evaluate) async throws -> PageElement? {
        try await answer(evaluate, "focused", Arguments(), as: PageElement.self)
    }
    static func element(_ evaluate: Evaluate, ref: String) async throws -> PageElement {
        try await call(evaluate, "element", Arguments(ref: ref), as: PageElement.self)
    }
    static func placed(_ evaluate: Evaluate, ref: String) async throws -> PageTarget? {
        try await answer(evaluate, "placed", Arguments(ref: ref), as: PageTarget.self)
    }
    static func shows(_ evaluate: Evaluate, ref: String) async throws -> Bool {
        try await call(evaluate, "showing", Arguments(ref: ref), as: Bool.self)
    }
    static func locate(_ evaluate: Evaluate, name: String, field: Bool) async throws -> PageMatch {
        try await call(evaluate, "locate", Arguments(name: name, field: field), as: PageMatch.self)
    }
    static func wide(_ evaluate: Evaluate) async throws -> PageWidth {
        try await call(evaluate, "wide", Arguments(), as: PageWidth.self)
    }
    static func notices(_ evaluate: Evaluate) async throws -> PageNotices {
        try await call(evaluate, "notices", Arguments(), as: PageNotices.self)
    }

    /// What a call sends: every field the library may read, absent when nil.
    struct Arguments: Encodable {
        var ref: String? = nil
        var refs: [String]? = nil
        /// `struck`: whether the button is down, and what tells the page's hooks that its copies are the agent's.
        var pressed: Bool? = nil
        var sign: String? = nil
        var texts: [String]? = nil
        var scope: String? = nil
        var role: String? = nil
        var name: String? = nil
        var text: String? = nil
        var value: String? = nil
        var all: Bool? = nil
        var limit: Int? = nil
        /// A point of the viewport, for `inspect`.
        var x: Double? = nil
        var y: Double? = nil
        var keep: Bool? = nil
        /// `locate`: only what can be filled in.
        var field: Bool? = nil
        /// `text`: only the parts with these words.
        var find: String? = nil
        /// `viewed`: see `PageLook`.
        var from: Double? = nil
        var back: Double? = nil
        var across: Bool? = nil
        var empty: Bool? = nil
        var known: [String]? = nil
        var peek: Bool? = nil
        var glimpse: Bool? = nil
        var forget: Bool? = nil
        var passing: Bool? = nil
    }
    private struct Request: Encodable {
        let method: String
        let args: Arguments
    }
    private struct Answer<Value: Decodable>: Decodable {
        let ok: Bool
        let value: Value?
        let error: String?
        let message: String?
    }
    /// Calls the library and asks the frame for it again if it is not there, as in a page that was open before
    /// the library was installed.
    private static let invoke = "const o = globalThis.__shellstar; return o ? o.call(request, typeof base === 'number' ? base : 0) : null;"

    private static func call<Value: Decodable>(_ evaluate: Evaluate, _ method: String, _ arguments: Arguments,
                                               as type: Value.Type) async throws -> Value {
        guard let value = try await answer(evaluate, method, arguments, as: type) else {
            throw BrowserError.script("The page library gave no answer to \(method).")
        }
        return value
    }
    private static func answer<Value: Decodable>(_ evaluate: Evaluate, _ method: String, _ arguments: Arguments,
                                                 as type: Value.Type) async throws -> Value? {
        let request = String(decoding: try JSONEncoder().encode(Request(method: method, args: arguments)), as: UTF8.self)
        var result = try await evaluate(invoke, ["request": request])
        if result == nil || result is NSNull {
            _ = try await evaluate(library, [:])
            result = try await evaluate(invoke, ["request": request])
        }
        guard let reply = result as? String else { throw BrowserError.script("The page library is not in this page.") }
        let answer: Answer<Value>
        do { answer = try JSONDecoder().decode(Answer<Value>.self, from: Data(reply.utf8)) } catch {
            throw BrowserError.script("The page library's answer to \(method) could not be read.")
        }
        guard answer.ok else { throw failure(answer.error, answer.message ?? "") }
        return answer.value
    }
    static func failure(_ kind: String?, _ message: String) -> BrowserError {
        switch kind {
        case "staleRef": .staleRef(message)
        case "noElement": .noElement(message)
        case "unsupported": .unsupported(message)
        default: .script(message)
        }
    }
}

extension PageElement {
    /// One line of a snapshot or of `find`: `- textbox "Email" = "a@b.c" [e4] required`.
    var line: String {
        var line = "- \(role)"
        if !name.isEmpty { line += " \"\(Self.quoted(name))\"" }
        if let value, !value.isEmpty { line += " = \"\(Self.quoted(value))\"" }
        line += " [\(ref)]"
        if !states.isEmpty { line += " " + states.joined(separator: " ") }
        if let note, !note.isEmpty { line += " (\(note))" }
        return line
    }
    /// The line with what stands beside the element, where the lines around it do not say so.
    var placedLine: String { near.map { $0.isEmpty ? line : line + " beside \"\(Self.quoted($0))\"" } ?? line }
    /// Quotes inside a name cannot end it early, and a name never runs onto another line.
    static func quoted(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
    }
    static func shorten(_ text: String, to limit: Int) -> String {
        text.count <= limit ? text : String(text.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ref = try c.decode(String.self, forKey: .ref)
        role = try c.decodeIfPresent(String.self, forKey: .role) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        value = try c.decodeIfPresent(String.self, forKey: .value)
        states = try c.decodeIfPresent([String].self, forKey: .states) ?? []
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 0
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 0
        note = try c.decodeIfPresent(String.self, forKey: .note)
        near = try c.decodeIfPresent(String.self, forKey: .near)
        row = try c.decodeIfPresent(PageRow.self, forKey: .row)
        plain = try c.decodeIfPresent(Bool.self, forKey: .plain)
        old = try c.decodeIfPresent(Bool.self, forKey: .old)
    }
}

extension PageSnapshot {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        elements = try c.decodeIfPresent([PageElement].self, forKey: .elements) ?? []
        context = try c.decodeIfPresent([String].self, forKey: .context) ?? []
        truncated = try c.decodeIfPresent(Bool.self, forKey: .truncated) ?? false
        anchors = try c.decodeIfPresent([Int].self, forKey: .anchors) ?? []
        omitted = try c.decodeIfPresent(Int.self, forKey: .omitted) ?? 0
        left = try c.decodeIfPresent(Bool.self, forKey: .left) ?? false
        folds = try c.decodeIfPresent([PageFold].self, forKey: .folds) ?? []
        boxes = try c.decodeIfPresent([PageBox].self, forKey: .boxes) ?? []
        beyond = try c.decodeIfPresent([String].self, forKey: .beyond) ?? []
        aged = try c.decodeIfPresent([Int].self, forKey: .aged) ?? []
    }
}

extension PageTarget {
    /// A field that keys cannot fill, such as a date, a time, a colour or a range: `fill` sets it with `setValue`.
    var keyless: Bool { tag == "input" && ["date", "time", "datetime-local", "month", "week", "color", "range"].contains(type) }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        x = try c.decodeIfPresent(Double.self, forKey: .x) ?? 0
        y = try c.decodeIfPresent(Double.self, forKey: .y) ?? 0
        visible = try c.decodeIfPresent(Bool.self, forKey: .visible) ?? false
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        editable = try c.decodeIfPresent(Bool.self, forKey: .editable) ?? false
        covered = try c.decodeIfPresent(Bool.self, forKey: .covered) ?? false
        tag = try c.decodeIfPresent(String.self, forKey: .tag) ?? ""
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? ""
        secret = try c.decodeIfPresent(Bool.self, forKey: .secret) ?? false
        role = try c.decodeIfPresent(String.self, forKey: .role) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        opens = try c.decodeIfPresent(String.self, forKey: .opens)
        listed = try c.decodeIfPresent(Bool.self, forKey: .listed) ?? false
        link = try c.decodeIfPresent(String.self, forKey: .link)
        cover = try c.decodeIfPresent(String.self, forKey: .cover)
        width = try c.decodeIfPresent(Double.self, forKey: .width) ?? 0
        height = try c.decodeIfPresent(Double.self, forKey: .height) ?? 0
        radius = try c.decodeIfPresent(Double.self, forKey: .radius)
        row = try c.decodeIfPresent(PageRow.self, forKey: .row)
    }

    /// The element's box in the viewport, in the points the agent's pointer glides in. Nil without a size.
    var box: CGRect? {
        guard width > 0, height > 0, width.isFinite, height.isFinite else { return nil }
        return CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height)
    }
}
