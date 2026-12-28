import AppKit
import SQLite3
import SwiftUI

// A name of the person's own, a pin and hiding, on the chats of every harness: that they are in every list and in no harness's
// file, that the harness's own name comes back, and what becomes of the record. SHELLSTAR_TEST_ONLY=labels runs these alone.

extension Tests {
    static func chatLabels(_ temp: URL) async throws {
        try labelRecord(temp)
    }

    // MARK: The record

    private static func labelRecord(_ temp: URL) throws {
        let store = Store(temp.appendingPathComponent("labels-record")), file = store.file(Store.chatLabels), aside = store.file(Store.chatLabelsUnread)
        let time = Date(timeIntervalSince1970: 1_798_000_000)
        let one = ChatLabel(harness: "claude", session: SearchWorld.id(1), folder: "/tmp/shop", name: "Rounding: the rule we keep", pinned: true, time: time)
        let two = ChatLabel(harness: "vibe", session: SearchWorld.id(2), folder: "/tmp/shop", hidden: true, time: time.addingTimeInterval(5))
        check(store.chatLabels() == ([], false), "labels: without a record nothing is noted, and nothing is said")
        try store.record(chatLabels: [one, two])
        let mode = (try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue
        check(store.chatLabels() == ([two, one], false) && mode == 0o600, "labels: what is noted is read again, and only this account may read it: \(String(mode ?? 0, radix: 8))")
        let text = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        check(text.contains(#""name":"Rounding: the rule we keep""#) && text.contains(#""pinned":true"#), "labels: in words a person can read: \(text)")
        // Entries the app could not have written are passed over, and the others stay.
        let odd = """
            [{"harness":"claude","session":"\(SearchWorld.id(3))","folder":"/tmp/shop","name":"Kept","time":"2026-12-28T01:40:00Z"},
             {"harness":"claude","session":"../../etc","folder":"/tmp/shop","name":"A path","time":"2026-12-28T01:40:00Z"},
             {"harness":"claude","session":"\(SearchWorld.id(4))","folder":"relative","name":"No whole path","time":"2026-12-28T01:40:00Z"},
             {"harness":"claude","session":"\(SearchWorld.id(5))","folder":"/tmp/shop","time":"2026-12-28T01:40:00Z"},
             {"harness":"claude","session":"\(SearchWorld.id(6))","folder":"/tmp/shop","name":"Two\\nlines","time":"2026-12-28T01:40:00Z"}, 7, {}]
            """
        try Data(odd.utf8).write(to: file)
        check(store.chatLabels().list.map(\.name) == ["Kept"] && !fm.fileExists(atPath: aside.path), "labels: an entry the app could not have written is passed over: \(store.chatLabels().list)")
        // One that can't be read at all is put aside, and not written over.
        for (bad, what) in [(Data("not a list".utf8), "is no list"), (Data(repeating: 0x20, count: Store.chatLabelsRead + 1), "is too large")] {
            try bad.write(to: file)
            let read = store.chatLabels()
            check(read == ([], true) && !fm.fileExists(atPath: file.path) && (try? Data(contentsOf: aside)) == bad, "labels: a record that \(what) is put aside whole")
            try store.record(chatLabels: [one])
            check((try? Data(contentsOf: aside)) == bad && store.chatLabels() == ([one], false), "labels: and stays there when a new one is written")
        }
        try store.record(chatLabels: [])
        check(!fm.fileExists(atPath: file.path), "labels: with nothing noted there is no file")
        let many = (0 ... Store.mostChatLabels).map { ChatLabel(harness: "pi", session: "s\($0)", folder: "/tmp/shop", pinned: true, time: time) }
        try store.record(chatLabels: Array(many.dropLast()))
        var refused = false
        do { try store.record(chatLabels: many) } catch Store.LabelFault.full { refused = true }
        check(refused && store.chatLabels().list.count == Store.mostChatLabels, "labels: one more than 5,000 is refused, and none is dropped for it")
        let long = (0 ..< 4_000).map { ChatLabel(harness: "pi", session: "s\($0)", folder: "/tmp/" + String(repeating: "f", count: 900), name: String(repeating: "ž", count: 300), time: time) }
        refused = false
        do { try store.record(chatLabels: long) } catch Store.LabelFault.full { refused = true }
        check(refused && store.chatLabels().list.count == Store.mostChatLabels, "labels: nor is more written than is read")
        check(ChatLabel.tidy("  Two\nlines\u{202E} ") == "Two lines" && ChatLabel.tidy(" \n") == nil && ChatLabel.tidy(String(repeating: "x", count: 400))?.count == 300, "labels: a name is one line of plain text")
    }
}
