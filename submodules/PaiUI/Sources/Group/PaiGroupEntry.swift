import Foundation
import TelegramCore

/// The Pai row of the chat list, a chat row like any other (`paiGroupPeerId`, written by TelegramCore): pai's portrait,
/// the group chat's newest line with its time (his messages the box refused first), and the agents' words he has not
/// read as its count. A tap opens the group chat (`NavigateToChatController`).
public enum PaiGroupEntry {
    /// Posted on the main thread when the row's own contents change: the group chat's last row or the count not sent.
    public static let changed = Notification.Name("pai.groupEntryChanged")
    private static let lineCache = PaiCachedValue<PaiLogMessage?>("groupLine", empty: nil)

    /// The newest row of the group chat, kept by `PaiStore` from its load and the event stream.
    public static var line: PaiLogMessage? {
        get { lineCache.current }
        set {
            guard let newValue, newValue.id >= (lineCache.current?.id ?? 0) else { return }
            if lineCache.set(newValue) { postChanged() }
        }
    }

    /// His messages the box refused, waiting in the group chat for Retry (`PaiOutbox`). Main thread only.
    static var unsent = 0 {
        didSet { if unsent != oldValue { postChanged() } }
    }

    private static func postChanged() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: changed, object: nil) }
    }

    /// The row now, its portrait given once stored; nil while signed out of pai or before any line is known.
    static func row(avatar: String?) -> PaiGroupRowInfo? {
        guard PaiAuth.isSignedIn, let line else { return nil }
        let unread = PaiChat.agents.filter { !$0.isClosed }.reduce(0) { $0 + ($1.unreadAt?.count ?? 0) }
        let words = line.meta.headline?.paiNonEmpty ?? line.firstLine
        let said = line.from == "user" ? words : "\(PaiChat.agent(line.from)?.name ?? line.from): \(words)"
        let text = unsent == 0 ? said : "\(unsent == 1 ? "1 not sent" : "\(unsent) not sent") · \(said)"
        return PaiGroupRowInfo(text: text, outgoing: line.from == "user", date: Int64(line.createdAt), unread: Int32(clamping: unread), avatar: avatar)
    }
}
