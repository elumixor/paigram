import Foundation

/// The SF Symbols of event rows: a copy of pai's `EVENT_ICONS` (src/protocol/rich.ts), key for key; a change there is
/// made here too.
public enum PaiEventIcon {
    private static let symbols: [String: String] = [
        "agent.created": "person.crop.circle.badge.plus",
        "agent.spawned": "arrow.triangle.branch",
        "dev.session": "terminal",
        "request": "arrow.turn.down.right",
        "report": "arrow.turn.up.left",
        "agent.woken": "bolt",
        "routine.fired": "clock.arrow.circlepath",
        "rate_limited": "hourglass",
        "instructions.edited": "gearshape",
        "self_review": "checkmark.bubble",
        "item.telegram": "paperplane",
        "item.linkedin": "bubble.left",
        "item.whatsapp": "bubble.left",
        "item.mail": "envelope",
        "ask": "questionmark.bubble",
        "approval": "hand.raised",
        "answered": "checkmark.bubble",
        "sent": "paperplane",
        "notice": "bell",
        "notification": "bell",
        "error": "exclamationmark.triangle",
        "stopped": "stop.circle",
        "resumed": "bolt",
        "agent.closed": "archivebox",
        "agent.tools_missing": "exclamationmark.triangle",
        "agent.offer_failed": "exclamationmark.triangle",
        "chat": "bubble.left",
        "user": "person",
        "question": "questionmark.circle",
        "tools": "gearshape",
        "place": "mappin.and.ellipse",
        "draft": "square.and.pencil",
    ]

    /// The row's own icon wins; an event pai has not named gets the bell.
    public static func symbol(event: String?, icon: String? = nil) -> String {
        if let icon, !icon.isEmpty { return icon }
        return event.flatMap { symbols[$0] } ?? "bell"
    }
}
