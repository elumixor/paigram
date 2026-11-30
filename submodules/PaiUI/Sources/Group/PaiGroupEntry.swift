import Foundation
import UIKit

/// The Pai row at the top of the chat list: the faces of the agents with something new (else the latest active), "Pai"
/// with the count of their words he has not read, and under it his messages the box refused, what waits on him and the
/// group chat's last line. A tap opens the group chat.
public enum PaiGroupEntry {
    public struct Notice: Equatable {
        public let title: String
        public let text: String
        /// Unread words across the agents (`/agents` `unreadAt`, already past his read marks).
        public let unread: Int
        public let faces: UIImage?
    }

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

    /// The row's contents now; nil while signed out of pai.
    public static func notice() -> Notice? {
        guard PaiAuth.isSignedIn else { return nil }
        let agents = PaiChat.agents.filter { !$0.isClosed }
        let unread = agents.reduce(0) { $0 + ($1.unreadAt?.count ?? 0) }
        let waiting = PaiChat.needs.count
        var parts: [String] = []
        if unsent > 0 { parts.append(unsent == 1 ? "1 not sent" : "\(unsent) not sent") }
        if waiting > 0 { parts.append(waiting == 1 ? "1 waiting on you" : "\(waiting) waiting on you") }
        if let line {
            let who = line.from == "user" ? "You" : PaiChat.agent(line.from)?.name ?? line.from
            parts.append("\(who): \(line.meta.headline?.paiNonEmpty ?? line.firstLine)")
        } else if parts.isEmpty {
            parts.append("Your agents, in one chat")
        }
        let shown = agents.sorted { a, b in
            let ua = a.unreadAt?.count ?? 0, ub = b.unreadAt?.count ?? 0
            return ua != ub ? ua > ub : (a.lastActive ?? 0) > (b.lastActive ?? 0)
        }
        return Notice(title: "Pai", text: parts.joined(separator: " · "), unread: unread, faces: faces(Array(shown.prefix(3))))
    }

    /// Up to three portraits overlapping, the first on top, 40 points high.
    private static func faces(_ agents: [PaiAgent]) -> UIImage? {
        guard !agents.isEmpty else { return nil }
        let size: CGFloat = agents.count == 1 ? 40 : 30
        let step = size * 0.5
        let width = size + step * CGFloat(agents.count - 1)
        let format = UIGraphicsImageRendererFormat()
        format.scale = UIScreen.main.scale
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: 40), format: format).image { context in
            for (index, agent) in agents.enumerated().reversed() {
                let frame = CGRect(x: step * CGFloat(index), y: (40 - size) / 2, width: size, height: size)
                UIColor.systemBackground.setFill()
                context.cgContext.fillEllipse(in: frame.insetBy(dx: -1.5, dy: -1.5))
                PaiAgentList.portrait(agent: agent, size: size).draw(in: frame)
            }
        }
    }
}
