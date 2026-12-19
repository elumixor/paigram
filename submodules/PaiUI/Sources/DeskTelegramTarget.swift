import Foundation

/// Messages uses bare MTProto numbers. Neither a person key nor a sender identifies the chat.
struct DeskTelegramTarget: Decodable {
    let thread: String
    let isGroup: Bool
    let topic: String?
    let link: String?
    let id: String
    let owner: String?

    enum Kind { case user, group, channel }

    var peerNumber: Int64? {
        guard let n = Int64(thread), n > 0, n < 1 << 40, String(n) == thread else { return nil }
        return n
    }

    var messageNumber: Int32? {
        let prefix = "telegram::\(thread):"
        guard id.hasPrefix(prefix), let n = Int32(id.dropFirst(prefix.count)), n > 0 else { return nil }
        return n
    }

    var topicNumber: Int64? {
        guard let topic, let n = Int32(topic), n > 0 else { return nil }
        return Int64(n)
    }

    // The connector emits no link for basic groups, t.me/<name>/<id> or t.me/c/<chat>/<id>
    // for channels, and a single username or tg://openmessage for users. Never open that URL.
    var kind: Kind? {
        guard peerNumber != nil, topic == nil || topicNumber != nil else { return nil }
        guard isGroup else { return topic == nil ? .user : nil }
        if topic != nil { return .channel }
        guard let link, !link.isEmpty else { return .group }
        guard let url = URL(string: link), url.scheme == "https", url.host == "t.me" else { return nil }
        let parts = url.path.split(separator: "/")
        if parts.count == 3 && parts[0] == "c" && parts[1] == thread { return .channel }
        return parts.count == 2 ? .channel : nil
    }

    var username: String? {
        guard let link, let url = URL(string: link), url.scheme == "https", url.host == "t.me" else { return nil }
        let parts = url.path.split(separator: "/")
        guard parts.count == (isGroup ? 2 : 1), let name = parts.first,
              name.range(of: "^[A-Za-z0-9_]{1,32}$", options: .regularExpression) != nil else { return nil }
        return String(name)
    }

    func matchesAccount(number: Int64, username: String?, accountCount: Int) -> Bool {
        // An absent owner is a legacy server. An empty owner means the connector could not verify it.
        guard let owner else { return accountCount == 1 }
        if owner.hasPrefix("@"), let username { return owner.lowercased() == "@" + username.lowercased() }
        return owner == String(number)
    }
}
