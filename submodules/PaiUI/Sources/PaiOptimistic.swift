import Foundation

private func postOnMain(_ names: Notification.Name...) {
    DispatchQueue.main.async { for name in names { NotificationCenter.default.post(name: name, object: nil) } }
}

/// What the user just acted on (a run's step answered, an ask or question answered), kept on the client so every indicator
/// (the title's count, the hub, agent badges, the watch) drops it at once, before the daemon says so. Keys are need ids
/// (`run:<run>:<step>`, `ask:<id>`) or a prefix ending in `:` (`q:<session>:` = every question of that session). A key
/// lapses after 10 minutes, by when the daemon has long caught up; a refused action takes it back (`remove`).
public enum PaiSettled {
    private static let ttl: TimeInterval = 600
    private static let lock = NSLock()
    private static var keys: [String: Date] = [:]

    public static func add(_ key: String) {
        let until = Date().addingTimeInterval(ttl)
        lock.lock(); keys[key] = until; lock.unlock()
        postOnMain(PaiChat.needsChanged)
        DispatchQueue.main.asyncAfter(deadline: .now() + ttl) {
            lock.lock(); let lapsed = keys[key] == until; if lapsed { keys[key] = nil }; lock.unlock()
            if lapsed { postOnMain(PaiChat.needsChanged) }
        }
    }

    public static func remove(_ key: String) {
        lock.lock(); let removed = keys.removeValue(forKey: key) != nil; lock.unlock()
        if removed { postOnMain(PaiChat.needsChanged) }
    }

    /// Whether `id` names something settled: a key exactly, or a key ending in `:` it starts with.
    public static func has(_ id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        return keys.contains { key, until in until > now && (key == id || (key.hasSuffix(":") && id.hasPrefix(key))) }
    }

    /// The needs without the ones he just acted on, so a refetch that predates his answer never brings them back.
    public static func filter(_ needs: [PaiNeed]) -> [PaiNeed] {
        lock.lock(); let empty = keys.isEmpty; lock.unlock()
        if empty { return needs }
        return needs.filter { need in
            !(has(need.id) || need.askId.map { has("ask:\($0)") } == true || need.session.map { has("q:\($0):") } == true)
        }
    }
}

/// Agents sent a message a moment ago: they read as busy until their session says anything (`PaiStore` unexpects them on
/// the first `session.phase/input/turn_end/exit` of theirs, or when `/agents` shows them busy), the send fails, or 30 s pass.
public enum PaiExpected {
    private static let ttl: TimeInterval = 30
    private static let lock = NSLock()
    private static var sent: [String: Date] = [:]

    public static func expect(_ slug: String) {
        let at = Date()
        lock.lock(); sent[slug] = at; lock.unlock()
        postOnMain(PaiChat.agentsChanged)
        DispatchQueue.main.asyncAfter(deadline: .now() + ttl) {
            lock.lock(); let lapsed = sent[slug] == at; if lapsed { sent[slug] = nil }; lock.unlock()
            if lapsed { postOnMain(PaiChat.agentsChanged) }
        }
    }

    public static func unexpect(_ slug: String?) {
        guard let slug else { return }
        lock.lock(); let removed = sent.removeValue(forKey: slug) != nil; lock.unlock()
        if removed { postOnMain(PaiChat.agentsChanged) }
    }

    public static func isExpected(_ slug: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let at = sent[slug] else { return false }
        return Date().timeIntervalSince(at) < ttl
    }
}
