import Combine
import Foundation

/// The group chat's state: the rows between him and his agents (`GET /messages?group=1`), paged back and kept live from
/// `PaiStore.events`, narrowed by the filter chips (`filters`, none = every agent); his sends; how far he has read; and
/// what each busy agent is doing right now (`working`). One store while the screen is open.
@available(iOS 16.0, *)
@MainActor
final class PaiGroupStore: ObservableObject {
    /// One agent's turn under way: the tools it ran so far, newest last, and when the turn began.
    struct Turn: Equatable {
        var tools: [PaiToolSummary.Tool] = []
        var since = Date()
    }

    /// His message on its way: drawn at once, gone once the box answers with the real row.
    struct Pending: Identifiable, Equatable {
        let id = UUID()
        let text: String
        let images: [Data]
        let replyTo: Int?
        var failed: String?
    }

    @Published private(set) var rows: [PaiLogMessage] = []
    @Published private(set) var pending: [Pending] = []
    @Published private(set) var hasOlder = true
    @Published private(set) var loadingOlder = false
    @Published private(set) var marks: [String: Double] = [:]
    @Published private(set) var working: [String: Turn] = [:]
    @Published private(set) var error: String?
    @Published var filters: [String] {
        didSet {
            guard filters != oldValue else { return }
            UserDefaults.standard.set(filters, forKey: Self.filtersKey)
            reload()
        }
    }

    private let store: PaiStore
    private var subscription: AnyCancellable?
    private var loadTask: Task<Void, Never>?
    private static let filtersKey = "pai.groupFilters"
    private static let page = 60
    private static let cacheName = "group"

    init(store: PaiStore, agent: String?) {
        self.store = store
        self.filters = agent.map { [$0] } ?? (UserDefaults.standard.stringArray(forKey: Self.filtersKey) ?? [])
        if filters.isEmpty {
            Task { [weak self] in
                guard let cached = await PaiCache.load([PaiLogMessage].self, Self.cacheName), let self, self.rows.isEmpty else { return }
                self.rows = cached.filter(self.shows)
            }
        }
        subscription = store.events.sink { [weak self] event in self?.handle(event) }
        reload()
        Task { [weak self] in
            guard let self, let marks = try? await store.client.readMarks() else { return }
            self.marks = marks
        }
    }

    // MARK: Rows

    /// The newest page for the filters now; the rows shown give way to it.
    func reload() {
        loadTask?.cancel()
        let filters = self.filters
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let fetched = try await self.store.client.groupMessages(agents: filters, limit: Self.page)
                guard !Task.isCancelled, filters == self.filters else { return }
                self.rows = fetched
                self.hasOlder = fetched.count >= Self.page
                self.error = nil
                if filters.isEmpty { PaiCache.save(fetched, Self.cacheName) }
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// The page before the oldest row shown.
    func loadOlder() {
        guard hasOlder, !loadingOlder, let oldest = rows.first?.id else { return }
        loadingOlder = true
        let filters = self.filters
        Task { [weak self] in
            guard let self else { return }
            defer { self.loadingOlder = false }
            guard let older = try? await self.store.client.groupMessages(agents: filters, before: oldest, limit: Self.page), filters == self.filters else { return }
            let known = Set(self.rows.map(\.id))
            self.rows = older.filter { !known.contains($0.id) } + self.rows
            self.hasOlder = older.count >= Self.page
        }
    }

    /// Pages back until the row is shown (a push or Decisions opening onto it), at most a few pages.
    func reveal(where matches: @escaping (PaiLogMessage) -> Bool) async -> Int? {
        for _ in 0 ..< 6 {
            if let found = rows.first(where: matches) { return found.id }
            guard hasOlder, let oldest = rows.first?.id else { return nil }
            guard let older = try? await store.client.groupMessages(agents: filters, before: oldest, limit: Self.page) else { return nil }
            rows = older + rows
            hasOlder = older.count >= Self.page
        }
        return rows.first(where: matches)?.id
    }

    /// The box's own group filter (`messages.list`): every row from or to him; with filters on, an agent's rows by its
    /// sender or `meta.agent`, his by recipient or whom it reached.
    func shows(_ row: PaiLogMessage) -> Bool {
        guard row.from == "user" || row.to == "user" else { return false }
        guard !filters.isEmpty else { return true }
        if filters.contains(row.from) || row.meta.agent.map(filters.contains) == true { return true }
        guard row.from == "user" else { return false }
        return filters.contains(row.to) || (row.meta.reached?.all ?? []).contains(where: filters.contains)
    }

    private func upsert(_ row: PaiLogMessage) {
        if let index = rows.firstIndex(where: { $0.id == row.id }) {
            if shows(row) { rows[index] = row } else { rows.remove(at: index) }
        } else if shows(row) {
            if row.from == "user", let index = pending.firstIndex(where: { $0.failed == nil && $0.text == row.body }) {
                pending.remove(at: index)
            }
            rows.append(row)
            rows.sort { $0.id < $1.id }
        }
    }

    // MARK: Live

    private func handle(_ event: PaiEvent) {
        switch event.kind {
        case "message.new", "message.updated":
            if let row = try? event.payload.decode(PaiLogMessage.self) {
                upsert(row)
                if row.from != "user" { working[row.from] = nil }
            }
        case "message.deleted":
            let gone = Set((event.payload["ids"]?.array ?? []).compactMap { $0.double.map { Int($0) } })
            rows.removeAll { gone.contains($0.id) }
        case "session.tool":
            guard let slug = agent(session: event.sessionId), let name = event.payload["name"]?.string else { return }
            var turn = working[slug] ?? Turn()
            turn.tools.append(PaiToolSummary.Tool(name: name, detail: event.payload["summary"]?.string))
            working[slug] = turn
        case "session.phase":
            guard event.payload["phase"]?.string != nil, let slug = agent(session: event.sessionId), working[slug] == nil else { return }
            working[slug] = Turn()
        case "session.turn_end", "session.exit":
            if let slug = agent(session: event.sessionId) { working[slug] = nil }
        default:
            break
        }
    }

    private func agent(session id: String?) -> String? {
        guard let id else { return nil }
        return store.agents.first { $0.sessionId == id }?.slug
    }

    // MARK: Sending

    /// His message to the group: shown at once, then posted with the agents he is looking at. Each agent it reaches
    /// to act reads as busy until its session answers. A refused send keeps its bubble with the reason and Retry.
    func send(text: String, uploads: [PaiUpload], replyTo: Int?) {
        let message = Pending(text: text, images: uploads.filter(\.isImage).map(\.data), replyTo: replyTo)
        pending.append(message)
        post(message, uploads: uploads)
    }

    func retry(_ id: UUID) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        pending[index].failed = nil
        post(pending[index], uploads: [])
    }

    func discard(_ id: UUID) {
        pending.removeAll { $0.id == id }
    }

    private func post(_ message: Pending, uploads: [PaiUpload]) {
        let filters = self.filters
        Task { [weak self] in
            guard let self else { return }
            do {
                let row = try await self.store.client.sendGroup(text: message.text, uploads: uploads, replyTo: message.replyTo, showing: filters)
                self.pending.removeAll { $0.id == message.id }
                self.upsert(row)
                for slug in Set((row.meta.reached?.act ?? []) + [row.to]) where self.store.agent(slug) != nil {
                    PaiExpected.expect(slug)
                }
            } catch {
                guard let index = self.pending.firstIndex(where: { $0.id == message.id }) else { return }
                self.pending[index].failed = error.localizedDescription
            }
        }
    }

    // MARK: Reading

    /// What counts as unread for an agent: its words to him past his read mark in its chat (`/agents` `unreadAt`).
    func unread(_ agent: PaiAgent) -> Int {
        guard let mark = marks["chat:\(agent.slug)"] else { return 0 }
        return (agent.unreadAt ?? []).filter { $0 > mark }.count
    }

    /// The newest row on screen marks read each shown agent's chat, as the web client does.
    func read(upTo row: PaiLogMessage) {
        let slugs = filters.isEmpty ? store.agents.map(\.slug) : filters
        let unread = slugs.filter { (marks["chat:\($0)"] ?? 0) < row.createdAt }
        guard !unread.isEmpty else { return }
        for slug in unread { marks["chat:\(slug)"] = row.createdAt }
        let store = self.store
        Task {
            for slug in unread { try? await store.client.markRead(place: "chat:\(slug)", at: row.createdAt) }
            // The agents' unread words (`unreadAt`) are counted against the marks just moved.
            store.refreshAgents()
        }
    }
}
