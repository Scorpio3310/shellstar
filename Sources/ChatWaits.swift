import Foundation
import Observation

/// Since when each open chat has needed the person: it asked, it stopped, or it may be going in circles. The sidebar's
/// rows say how long that is. A chat's state is put together from several things that change on their own (its program's
/// reports, its mark, its end), so the chats are looked at again whenever one of those changes.
@MainActor @Observable
final class ChatWaits {
    /// Only the chats that need the person now.
    var since: [OpenChat.ID: Date] = [:]
    @ObservationIgnored var now: () -> Date = { Date() }
    @ObservationIgnored private var needs: [OpenChat.ID: Need] = [:]

    /// What a chat needs. Another question is another wait; the same one, seen and left again, is not.
    struct Need: Equatable {
        var mood: SidebarMood
        /// What its program said it waits for, when it says such things.
        var asks: String?

        @MainActor static func of(_ chat: OpenChat) -> Need? {
            let mood = SidebarMood.of(chat)
            guard mood.calls else { return nil }
            var asks: String?
            if mood == .waiting, case .waiting(let call) = chat.activity { asks = call.text }
            return Need(mood: mood, asks: asks)
        }
    }

    /// Follows the chats for as long as they are there.
    func follow(_ chats: OpenChats) {
        let found = withObservationTracking {
            chats.chats.reduce(into: [OpenChat.ID: Need]()) { all, chat in all[chat.id] = Need.of(chat) }
        } onChange: { [weak self, weak chats] in
            // It is told before the change. The look at the chats comes after it.
            Task { @MainActor in
                if let self, let chats { self.follow(chats) }
            }
        }
        take(found)
    }
    private func take(_ found: [OpenChat.ID: Need]) {
        guard found != needs else { return }
        var next = since.filter { found[$0.key] != nil }
        for (id, need) in found where needs[id] != need { next[id] = now() }
        needs = found
        since = next
    }
}
