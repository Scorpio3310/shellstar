import SwiftUI

/// The question over a chat's page while its agent is paused: the person clicked or typed in the page the agent had,
/// and the press never reached the page. Take Over gives them the browser; Let It Continue lets the agent go on.
///
/// Return and Escape answer it when the keyboard is in the page (`BrowserHub.holds`) or in the window
/// (`PickerState.key`). The buttons carry no shortcut of their own: with the keyboard in the terminal beside the pane,
/// Return and Escape are the chat's, and a person typing to the agent must not take the browser over by it.
struct BrowserTakeOverQuestion: View {
    let hub: BrowserHub
    let chat: OpenChat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let asking = hub.paused.contains(chat.id)
        ZStack {
            if asking {
                // The page dims under the question. It gets nothing meanwhile: the hub keeps every press from it.
                Rectangle().fill(.black.opacity(scheme == .dark ? 0.42 : 0.22))
                    .accessibilityHidden(true)
                BrowserTakeOverCard(harness: chat.harness.name,
                                    dontAsk: Binding(get: { hub.stopsAsking.contains(chat.id) },
                                                     set: { if $0 { hub.stopsAsking.insert(chat.id) } else { hub.stopsAsking.remove(chat.id) } }),
                                    takeOver: { hub.answer(chat.id, takingOver: true) },
                                    letContinue: { hub.answer(chat.id, takingOver: false) })
                    .padding(16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.15), value: asking)
    }
}

/// The card itself: the agent's paused mark, the question, its two answers and Don't ask again.
struct BrowserTakeOverCard: View {
    let harness: String
    @Binding var dontAsk: Bool
    let takeOver: () -> Void
    let letContinue: () -> Void
    @Environment(\.colorScheme) private var scheme

    static func title(_ harness: String) -> String { "Take over from \(harness)?" }
    static func line(_ harness: String) -> String {
        "\(harness) paused when you used the page. Take over to use it yourself; \(harness) waits until you hand the browser back."
    }

    var body: some View {
        let dark = scheme == .dark
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(LinearGradient(colors: [AgentTint.color.mix(with: .white, by: 0.18), AgentTint.color],
                                             startPoint: .top, endPoint: .bottom))
                PauseMarkShape().fill(.white).frame(width: 11.5, height: 15)
            }
            .frame(width: 40, height: 40)
            .accessibilityHidden(true)
            VStack(spacing: 5) {
                Text(Self.title(harness)).font(.system(size: 14, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(Self.line(harness)).font(.system(size: 12)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button(action: letContinue) { Text("Let It Continue") }
                    .buttonStyle(BrowserQuestionButtonStyle(prominent: false))
                    .help("\(harness) goes on, and your click does not reach the page (Escape)")
                Button(action: takeOver) { Label("Take Over", systemImage: "hand.raised") }
                    .buttonStyle(BrowserQuestionButtonStyle(prominent: true))
                    .help("Use the page yourself. \(harness) waits until you hand the browser back (Return)")
            }
            .padding(.top, 2)
            Toggle("Don't ask again", isOn: $dontAsk)
                .toggleStyle(.checkbox)
                .font(.system(size: 11.5)).foregroundStyle(.secondary)
                .help("A click in the page takes over at once from now on. Settings › Browser for Agents › Ask Before Taking Over turns asking on again.")
        }
        .padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 16)
        .frame(width: 330)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(dark ? Color(white: 0.19) : .white)
                .strokeBorder(dark ? .white.opacity(0.14) : .black.opacity(0.10), lineWidth: 0.75)
                .shadow(color: .black.opacity(dark ? 0.55 : 0.18), radius: 18, y: 7)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel(Self.title(harness))
        .accessibilityAction(.escape, letContinue)
        .onAppear {
            AccessibilityNotification.Announcement("\(Self.title(harness)) \(harness) paused when you used the page.").post()
        }
    }
}

/// The question's two buttons: as wide as each other, in a capsule, the prominent one in the system's accent colour.
struct BrowserQuestionButtonStyle: ButtonStyle {
    let prominent: Bool
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        let dark = scheme == .dark
        configuration.label
            .labelStyle(BrowserQuestionLabelStyle())
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(prominent ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 28)
            .background {
                if prominent {
                    Capsule().fill(LinearGradient(colors: [Color.accentColor.mix(with: .white, by: 0.12), .accentColor],
                                                  startPoint: .top, endPoint: .bottom))
                        .shadow(color: Color.accentColor.opacity(0.35), radius: 3, y: 1)
                } else {
                    Capsule().fill(dark ? .white.opacity(0.10) : .black.opacity(0.05))
                        .strokeBorder(dark ? .white.opacity(0.14) : .black.opacity(0.08), lineWidth: 0.75)
                }
            }
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// A symbol a little smaller than its words, beside them.
private struct BrowserQuestionLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.system(size: 11.5, weight: .semibold))
            configuration.title
        }
    }
}

/// For a moment after the person's scroll was kept from a page the agent works in: a capsule at the page's foot says
/// why the page did not move, with Take Over. Nothing else of the page is covered.
struct BrowserScrollHint: View {
    let hub: BrowserHub
    let chat: OpenChat
    @Environment(\.colorScheme) private var scheme

    static func line(_ harness: String) -> String { "\(harness) is using this page." }

    var body: some View {
        let id = chat.id
        let shows = hub.scrollHeld.contains(id) && hub.owner(of: id) == .agent && !hub.paused.contains(id)
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            if shows {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.and.down").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AgentTint.color)
                        .accessibilityHidden(true)
                    Text(Self.line(chat.harness.name)).font(.system(size: 12))
                    Button { hub.takeOver(id) } label: { Label("Take Over", systemImage: "hand.raised") }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .buttonBorderShape(.capsule)
                        .help("Take over to scroll and use the page yourself. \(chat.harness.name) waits until you hand the browser back.")
                }
                .padding(.leading, 12).padding(.trailing, 5).padding(.vertical, 5)
                // Solid, as the question's card: a pane in dark mode often shows a light page, where glass would not read.
                .background {
                    // The shadow is the fill's alone: the hairline round it casts none.
                    Capsule().fill(scheme == .dark ? Color(white: 0.19) : .white)
                        .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.16), radius: 10, y: 4)
                    Capsule().strokeBorder(scheme == .dark ? .white.opacity(0.14) : .black.opacity(0.10), lineWidth: 0.75)
                }
                .padding(.bottom, 14).padding(.horizontal, 12)
                .transition(.opacity.combined(with: .offset(y: 6)))
                .accessibilityElement(children: .contain)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.18), value: shows)
    }
}
