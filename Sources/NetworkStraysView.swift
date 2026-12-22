import SwiftUI

/// The programs a chat left running outside what it is kept in by now: each with what is known of it, and Stop. On the
/// Network page those that can still reach what the chat can't; over the composer those that Keep to This Folder doesn't hold.
struct NetStrays: View {
    let strays: [NetStray]
    /// What came of a Stop before.
    var stops: [NetStray.ID: NetStray.Stop] = [:]
    /// On a grey ground of its own, for a place that has none.
    var framed = true
    let stop: (NetStray.ID) -> Void

    /// Those that Stop All asks (see `NetStray.alone`).
    static func all(_ strays: [NetStray], _ stops: [NetStray.ID: NetStray.Stop]) -> [NetStray] { strays.filter { $0.alone && stops[$0.id] == nil } }
    /// Under the name: what it is, since when it runs, where it was seen to go, and whose it may be.
    static func line(_ stray: NetStray, _ stop: NetStray.Stop? = nil, now: Date = .now) -> String {
        switch stop {
        case .asked: return "Asked to end…"
        case .stayed: return "It did not end when asked. Force Stop ends it at once, with whatever it has not saved."
        case nil: break
        }
        return [stray.port.map { "Server on port \($0)" }, stray.since.map { "Since " + time($0, now: now) }, reached(stray.reached),
                stray.sharedBy.map { "Other \($0) chats use it" }, stray.personal ? "May hold work of yours" : nil, stray.unclear ? "May belong to another chat" : nil].compactMap { $0 }.joined(separator: " · ")
    }
    private static func reached(_ places: [String]) -> String? {
        guard let first = places.first else { return nil }
        let name = [":443", ":80"].first { first.hasSuffix($0) }.map { String(first.dropLast($0.count)) } ?? first
        return "Reached \(name)" + (places.count > 1 ? " and \(places.count - 1) more" : "")
    }
    private static func time(_ date: Date, now: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = Calendar.current.isDate(date, inSameDayAs: now) ? "HH:mm" : "d MMM, HH:mm"
        return format.string(from: date)
    }

    var body: some View {
        let all = Self.all(strays, stops)
        let rows = VStack(alignment: .leading, spacing: 0) {
            ForEach(strays) { stray in
                if stray.id != strays.first?.id { Divider().padding(.leading, 12) }
                row(stray)
            }
            if all.count > 1 {
                Divider().padding(.leading, 12)
                HStack {
                    Spacer(minLength: 0)
                    Button("Stop All") { for stray in all { stop(stray.id) } }.controlSize(.small)
                        .help(all.count < strays.count ? "Not those that other chats use, that may be another chat’s, or that may hold work of yours" : "Asks each of them to end")
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
        }
        if framed { rows.networkGroup() } else { rows }
    }
    /// Its name, with its number where another has the same: two programs that Python runs from a line are both just Python.
    static func title(_ stray: NetStray, among all: [NetStray]) -> String {
        guard all.contains(where: { $0.id != stray.id && $0.name == stray.name }), let number = stray.id.split(separator: "-").first else { return stray.name }
        return "\(stray.name) (\(number))"
    }
    private func row(_ stray: NetStray) -> some View {
        let name = ChatMarks.shown(Self.title(stray, among: strays)), state = stops[stray.id]
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                Text(ChatMarks.shown(Self.line(stray, state))).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(ChatInk.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button(state == .stayed ? "Force Stop" : "Stop") { stop(stray.id) }.controlSize(.small).fixedSize().disabled(state == .asked)
                .accessibilityLabel((state == .stayed ? "Force Stop " : "Stop ") + name)
                .help(state == .stayed ? "Ends it at once" : stray.sharedBy.map { "Asks it to end, for the other \($0) chats too" } ?? "Asks it to end")
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .help(stray.reached.joined(separator: "\n"))
    }
}
