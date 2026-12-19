import SwiftUI

/// A service pill over the wallpaper, as Telegram draws its date and service lines: the theme's service fill and text.
@available(iOS 16.0, *)
struct PaiServicePill<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.paiLook) private var look

    var body: some View {
        content
            .font(.footnote.weight(.medium))
            .foregroundStyle(look.serviceText)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(look.serviceFill, in: Capsule())
    }
}

/// A day's start in the chat: "Today", "Yesterday", else the date.
@available(iOS 16.0, *)
struct PaiGroupDayLine: View {
    let date: Date

    private var label: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.month(.wide).day())
    }

    var body: some View {
        PaiChatItem(date: date, content: .day)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(label))
    }
}

/// Where what he has not read begins: Telegram's unread bar across the chat.
@available(iOS 16.0, *)
struct PaiGroupNewLine: View {
    @Environment(\.paiLook) private var look

    var body: some View {
        Text("Unread Messages")
            .font(.footnote.weight(.medium))
            .foregroundStyle(look.serviceText)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .background(look.serviceFill)
            .padding(.horizontal, -10)
            .padding(.vertical, 6)
    }
}

/// A chat with nothing in it yet: the agents' faces and a nudge, or why the rows could not load.
@available(iOS 16.0, *)
struct PaiGroupEmpty: View {
    let agents: [PaiAgent]
    let error: String?
    let pending: Bool

    var body: some View {
        VStack(spacing: 12) {
            PaiFaceStack(agents: Array(agents.filter { !$0.isClosed }.prefix(3)), size: 64)
            PaiServicePill {
                VStack(spacing: 4) {
                    Text(error != nil ? "Could not load the chat" : pending ? "Nothing waits on you" : "Say hi to your agents").font(.headline)
                    Text(error ?? (pending ? "What an agent needs from you shows here." : "Whatever you write here goes to the agents it concerns."))
                        .font(.footnote).multilineTextAlignment(.center)
                }
                .padding(.vertical, 6)
            }
        }
        .padding(.vertical, 60)
        .frame(maxWidth: .infinity)
    }
}
