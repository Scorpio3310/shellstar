import Foundation
import AppKit
import SwiftUI

extension Tests {
    /// A model's badges reach a menu as symbols in its items' titles, which a menu draws (an item's subtitle would show
    /// them as blanks), and the window goes there only where nothing else says it.
    @MainActor static func chatModelBadges() {
        let profile = ModelProfile(id: "someone-vl-8b", traits: ModelTraits(vision: true, tools: true, thinking: true), context: 32_768)
        check(profile.badges.map(\.kind) == [.vision, .thinking, .tools, .window] && profile.badges.last?.text == "32K",
              "A model that sees, thinks and calls tools has the eye, the brain and the hammer, and its window: \(profile.badges.map(\.text))")
        let menu = NSHostingMenu(rootView: Group {
            Button {} label: { ChatModelBadges.title("someone-vl-8b", profile.badges) }
            Button {} label: { ChatModelBadges.title("someone-vl-8b", profile.badges, window: true) }
            Button {} label: { ChatModelBadges.title("plain-model", []) }
        })
        menu.update()
        func attachments(_ item: NSMenuItem?) -> Int {
            guard let title = item?.attributedTitle else { return 0 }
            var count = 0
            title.enumerateAttribute(.attachment, in: NSRange(location: 0, length: title.length)) { value, _, _ in if value != nil { count += 1 } }
            return count
        }
        let items = menu.items
        check(items.count == 3 && attachments(items[0]) == 3 && !items[0].title.contains("32K") && items[1].title.hasSuffix("32K")
              && items[2].title == "plain-model" && attachments(items[2]) == 0,
              "The menu's items have the name and the symbols, the window only where asked: \(items.map(\.title))")
    }
}
