import Combine
import Foundation

/// The group chat's state: the rows between him and his agents (`GET /messages?group=1`), paged back and kept live from
/// `PaiStore.events` (caught up with `after=` on every reconnect's `hello`), narrowed by the filter chips (`filters`,
/// none = every agent); his sends; how far he has read; which row to open onto (`focus`); and what each busy agent is
/// doing right now (`busy`), its tools carried onto the bubble that ends its turn (`leads`). One store per screen.
@available(iOS 16.0, *)
@MainActor
final class PaiGroupStore: ObservableObject {
    /// One agent's turn under way: the tools it ran so far, newest last, and when the turn began.
    struct Turn: Equatable {
        var tools: [PaiToolSummary.Tool] = []
        var since = Date()
    }

    /// His message on its way: drawn at once, gone once his row arrives; refused, it keeps its words and attachments for Retry.
    struct Pending: Identifiable, Equatable {
        let id = UUID()
        let text: String
        let uploads: [PaiUpload]
        let replyTo: Int?
        var failed: String?
    }

    @Published private(set) var rows: [PaiLogMessage] = []
    @Published private(set) var pending: [Pending] = []
    @Published private(set) var hasOlder = true
    @Published private(set) var marks: [String: Double] = [:]
    @Published private(set) var working: [String: Turn] = [:]
    /// Agents his message reached to act, until their sessions answer (`PaiExpected`).
    @Published private(set) var expected: Set<String> = []
    /// What each agent's turn ran before the row that ended it, by that row: the working line folded into its bubble.
    @Published private(set) var leads: [Int: [PaiToolSummary.Tool]] = [:]
    /// The row to scroll to and flash (a push's message), until the view has.
    @Published private(set) var focus: Int?
    @Published private(set) var error: String?
    @Published var filters: [String] {
        didSet {
            guard filters != oldValue else { return }
            UserDefaults.standard.set(filters, forKey: Self.filtersKey)
            reload()
        }
    }

    private let store: PaiStore
    private var subscriptions: Set<AnyCancellable> = []
    private var loadTask: Task<Void, Never>?
    private var olderTask: Task<Bool, Never>?
    /// Bumped by each reload: a page fetched for the rows before it is dropped.
    private var generation = 0
    private static let filtersKey = "pai.groupFilters"
    private static let page = 60
    private static let revealPages = 6
    private static let cacheName = "group"

    init(store: PaiStore, agent: String?, message: Int?) {
        self.store = store
        self.filters = agent.map { [$0] } ?? (UserDefaults.standard.stringArray(forKey: Self.filtersKey) ?? [])
        self.focus = message
        if filters.isEmpty {
            Task { [weak self] in
                guard let cached = await PaiCache.load([PaiLogMessage].self, Self.cacheName), let self, self.rows.isEmpty else { return }
                self.rows = cached.filter(self.shows)
            }
        }
        store.events.sink { [weak self] event in self?.handle(event) }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: PaiChat.agentsChanged).sink { [weak self] _ in self?.refreshExpected() }.store(in: &subscriptions)
        refreshExpected()
        reload()
        Task { [weak self] in
            do {
                let marks = try await store.client.readMarks()
                self?.marks = marks
            } catch {
                self?.error = error.localizedDescription
            }
        }
    }

    /// Opened again while on screen (a push, a widget link): filtered to `agent` when given, onto `message`.
    func open(agent: String?, message: Int?) {
        if let agent { filters = [agent] }
        focus = message
    }

    func focused() {
        focus = nil
    }

    // MARK: Rows

    /// The newest page for the filters now. Rows the stream brought while it was on its way are newer and stay.
    func reload() {
        loadTask?.cancel()
        generation += 1
        let filters = self.filters, generation = self.generation
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let fetched = try await self.store.client.groupMessages(agents: filters, limit: Self.page)
                guard !Task.isCancelled, generation == self.generation else { return }
                let newest = fetched.last?.id ?? 0
                self.rows = fetched + self.rows.filter { $0.id > newest && self.shows($0) }
                self.hasOlder = fetched.count >= Self.page
                self.error = nil
                if filters.isEmpty { PaiCache.save(fetched, Self.cacheName) }
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// The rows logged while the stream was down (it reconnected: `hello`); more than a page of them starts afresh.
    private func catchUp() {
        Task { [weak self] in
            guard let self else { return }
            await self.loadTask?.value
            guard let newest = self.rows.last?.id else { return self.reload() }
            let generation = self.generation
            do {
                let missed = try await self.store.client.groupMessages(agents: self.filters, after: newest, limit: Self.page)
                guard generation == self.generation else { return }
                if missed.count >= Self.page { return self.reload() }
                missed.forEach(self.insert)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// The page before the oldest row shown, once the newest page is in; a call while one is on its way waits for it.
    /// False when nothing older came.
    @discardableResult
    func loadOlder() async -> Bool {
        if let olderTask { return await olderTask.value }
        let task = Task { await self.fetchOlder() }
        olderTask = task
        defer { olderTask = nil }
        return await task.value
    }

    private func fetchOlder() async -> Bool {
        await loadTask?.value
        guard hasOlder, let oldest = rows.first?.id else { return false }
        let generation = self.generation
        do {
            let older = try await store.client.groupMessages(agents: filters, before: oldest, limit: Self.page)
            guard generation == self.generation else { return false }
            let known = Set(rows.map(\.id))
            rows = older.filter { !known.contains($0.id) } + rows
            hasOlder = older.count >= Self.page
            return !older.isEmpty
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    /// Pages back until the row is shown (a push opening onto it), at most a few pages.
    func reveal(where matches: (PaiLogMessage) -> Bool) async -> Int? {
        await loadTask?.value
        for _ in 0 ..< Self.revealPages {
            if let found = rows.first(where: matches) { return found.id }
            guard await loadOlder() else { return nil }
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

    /// Whether an agent's rows are in view: its pushes show no banner then.
    func shows(agent: String) -> Bool {
        filters.isEmpty || filters.contains(agent)
    }

    /// His answer to an ask, from its own row (`kind: answer`, the ask's id).
    func answer(ask id: Int) -> String? {
        rows.last { $0.kind == "answer" && $0.meta.askId == id }?.body
    }

    /// A new row, where it sorts, when the filters show it; his own takes the place of its pending bubble, refused or not.
    private func insert(_ row: PaiLogMessage) {
        guard shows(row), !rows.contains(where: { $0.id == row.id }) else { return }
        if row.from == "user", let index = pending.firstIndex(where: { $0.text == row.body }) {
            pending.remove(at: index)
        }
        rows.insert(row, at: rows.firstIndex { $0.id > row.id } ?? rows.endIndex)
    }

    /// A row redrawn (a card's state, an ask snoozed or withdrawn): replaced where it is shown, never added.
    private func replace(_ row: PaiLogMessage) {
        guard let index = rows.firstIndex(where: { $0.id == row.id }) else { return }
        if shows(row) { rows[index] = row } else { rows.remove(at: index) }
    }

    // MARK: Live

    private func handle(_ event: PaiEvent) {
        switch event.kind {
        case PaiEvent.hello:
            catchUp()
        case "message.new":
            guard let row = try? event.payload.decode(PaiLogMessage.self) else { return }
            if row.from != "user", let turn = working.removeValue(forKey: row.from), !turn.tools.isEmpty {
                leads[row.id] = turn.tools
            }
            insert(row)
        case "message.updated":
            if let row = try? event.payload.decode(PaiLogMessage.self) { replace(row) }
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

    private func refreshExpected() {
        let now = Set(PaiChat.agents.map(\.slug).filter(PaiExpected.isExpected))
        if now != expected { expected = now }
    }

    /// The shown agents at work now (a turn under way, or reached by his message), each with its turn so far.
    var busy: [(slug: String, turn: Turn)] {
        Set(working.keys).union(expected).filter(shows(agent:)).sorted().map { ($0, working[$0] ?? Turn()) }
    }

    // MARK: Sending

    /// His message to the group: shown at once, then posted with the agents he is looking at. Each agent it reaches
    /// to act reads as busy until its session answers. A refused send keeps its bubble with the reason and Retry.
    func send(text: String, uploads: [PaiUpload], replyTo: Int?) {
        let message = Pending(text: text, uploads: uploads, replyTo: replyTo)
        pending.append(message)
        post(message)
    }

    func retry(_ id: UUID) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        pending[index].failed = nil
        post(pending[index])
    }

    func discard(_ id: UUID) {
        pending.removeAll { $0.id == id }
    }

    private func post(_ message: Pending) {
        let filters = self.filters
        Task { [weak self] in
            guard let self else { return }
            do {
                let row = try await self.store.client.sendGroup(text: message.text, uploads: message.uploads, replyTo: message.replyTo, showing: filters)
                self.pending.removeAll { $0.id == message.id }
                self.insert(row)
                // A message routed to a dev session reaches no agent: nobody is expected to answer it.
                for slug in row.meta.reached?.act ?? [] where self.store.agent(slug) != nil {
                    PaiExpected.expect(slug)
                }
            } catch {
                guard let index = self.pending.firstIndex(where: { $0.id == message.id }) else { return }
                self.pending[index].failed = error.localizedDescription
            }
        }
    }

    // MARK: Reading

    /// What counts as unread for an agent: its words to him past his read mark in its chat (`/agents` `unreadAt`); no
    /// mark yet counts from the start, as the box does.
    func unread(_ agent: PaiAgent) -> Int {
        let mark = marks["chat:\(agent.slug)"] ?? 0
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
