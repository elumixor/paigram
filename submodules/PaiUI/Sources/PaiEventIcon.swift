import Foundation

/// The SF Symbols of event rows, the same set pai's `EVENT_ICONS` names (src/protocol/rich.ts).
public enum PaiEventIcon {
    private static let symbols: [String: String] = [
        "agent.created": "person.crop.circle.badge.plus",
        "agent.spawned": "arrow.triangle.branch",
        "delegate": "arrow.turn.down.right",
        "delegation": "arrow.turn.down.right",
        "request": "arrow.turn.down.right",
        "report": "arrow.turn.up.left",
        "response": "arrow.turn.up.left",
        "agent.woken": "bolt",
        "routine.fired": "clock.arrow.circlepath",
        "item.arrived": "envelope",
        "item.telegram": "bubble.left",
        "item.linkedin": "bubble.left",
        "calendar.upcoming": "calendar",
        "ask": "questionmark.bubble",
        "approval": "hand.raised",
        "answered": "checkmark.bubble",
        "sent": "paperplane",
        "notice": "bell",
        "error": "exclamationmark.triangle",
        "agent.closed": "archivebox",
        "call.ended": "phone",
    ]

    /// The row's own icon wins; an event pai has not named yet gets the bell.
    public static func symbol(event: String?, icon: String? = nil) -> String {
        if let icon, !icon.isEmpty { return icon }
        return event.flatMap { symbols[$0] } ?? "bell"
    }
}
