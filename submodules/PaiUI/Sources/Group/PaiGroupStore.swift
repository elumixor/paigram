import Combine
import Foundation

/// The group chat's state: the rows between him and his agents (`GET /messages?group=1`), in the order they were said,
/// paged back and kept live from `PaiStore.events` (the newest page fetched afresh on every reconnect's `hello`, so rows
/// written, redrawn or deleted meanwhile are right), the ones that came live (`arrived`, the only ones that pop in),
/// narrowed by the filter chips (`filters`, none = every agent; `pendingOnly`, what waits on him); his sends on their way (`PaiStore.outbox`); how far he
/// has read (`marks`, and `marksAtOpen` for the "New" line); which row to open onto (`focus`); and what each busy agent
/// is doing right now (`busy`), its tools carried onto the bubble that ends its turn (`leads`). One store per screen.
@available(iOS 16.0, *)
@MainActor
final class PaiGroupStore: ObservableObject {
    /// One agent's turn under way: the tools it ran so far, newest last, and when the turn began.
    struct Turn: Equatable {
        var tools: [PaiToolSummary.Tool] = []
        var since = Date()
    }

    @Published private(set) var rows: [PaiLogMessage] = []
    /// The rows that came live while this screen is open (the stream, his send): only these pop in.
    @Published private(set) var arrived: Set<Int> = []
    /// His messages on their way, from every screen (`PaiOutbox`).
    @Published private(set) var pending: [PaiOutbox.Message] = []
    @Published private(set) var hasOlder = true
    /// The last page back failed: the list offers Retry in place of its spinner.
    @Published private(set) var olderFailed = false
    /// His read marks by place (`chat:<slug>`, ms): the box's, moved forward as he reads here.
    @Published private(set) var marks: [String: Double] = [:]
    /// The box's marks as they were when the chat opened, nil until they came: the "New" line stays where they put it.
    @Published private(set) var marksAtOpen: [String: Double]?
    @Published private(set) var working: [String: Turn] = [:]
    /// Agents his message reached to act, until their sessions answer (`PaiExpected`).
    @Published private(set) var expected: Set<String> = []
    /// What each agent's turn ran before the row that ended it, by that row: the working line folded into its bubble.
    @Published private(set) var leads: [Int: [PaiToolSummary.Tool]] = [:]
    /// The row to scroll to and flash (a push's message, a link's message or card), until the view has.
    @Published private(set) var focus: PaiLink.Spot?
    @Published private(set) var error: String?
    @Published private(set) var refreshing = true
    /// The agents shown, none = every agent: his own pick (`choose`, kept for the next open) or a link's (never kept).
    @Published private(set) var filters: [String] {
        didSet {
            if filters != oldValue { reload() }
        }
    }
    /// The Pending chip: only the rows that wait on his action (`GET /messages?group=1&pending=1`), never kept.
    @Published private(set) var pendingOnly = false {
        didSet {
            if pendingOnly != oldValue { reload() }
        }
    }

    private let store: PaiStore
    private var subscriptions: Set<AnyCancellable> = []
    private var loadTask: Task<Void, Never>?
    private var olderTask: Task<Bool, Never>?
    /// Bumped whenever paging starts again from a new newest page: a page fetched for the rows before it is dropped.
    private var generation = 0
    /// He reached the newest row before the box's marks came: read once they do.
    private var readOnLoad = false
    /// The stream came back (`hello`): the next agent list says who is mid-turn, the gap's turn ends being lost.
    private var reconciling = false
    private static let filtersKey = "pai.groupFilters"
    private static let page = 60
    private static let revealPages = 6
    private static let cacheName = "group.\(PaiRun.cacheVersion)"

    init(store: PaiStore, agents: [String], spot: PaiLink.Spot?) {
        self.store = store
        self.filters = Self.opening(UserDefaults.standard.stringArray(forKey: Self.filtersKey) ?? [], agents: agents, spot: spot)
        self.focus = spot
        if filters.isEmpty {
            Task { [weak self] in
                guard let cached = await PaiCache.load([PaiLogMessage].self, Self.cacheName), let self, self.rows.isEmpty else { return }
                self.rows = cached.filter(self.shows).sorted(by: Self.precedes)
            }
        }
        store.events.sink { [weak self] event in self?.handle(event) }.store(in: &subscriptions)
        store.$agents.sink { [weak self] agents in self?.reconcile(agents) }.store(in: &subscriptions)
        store.outbox.$messages.assign(to: &$pending)
        store.outbox.delivered.sink { [weak self] row in self?.insert(row) }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: PaiChat.agentsChanged).sink { [weak self] _ in self?.refreshExpected() }.store(in: &subscriptions)
        // What waits on him changed: the Pending view drops what he settled and takes what came.
        NotificationCenter.default.publisher(for: PaiChat.needsChanged).sink { [weak self] _ in
            if self?.pendingOnly == true { self?.reload() }
        }.store(in: &subscriptions)
        refreshExpected()
        reload()
        loadMarks()
    }

    /// Opened again while on screen (a push, a link), by the same rule as a fresh open (`opening`).
    func open(agents: [String], spot: PaiLink.Spot?) {
        if spot != nil { pendingOnly = false }
        filters = Self.opening(filters, agents: agents, spot: spot)
        focus = spot
    }

    /// The chips a link opens with, never kept: an agent's own link (its profile, a widget, `?selected=`) shows those
    /// agents; a message's or a card's link keeps his chips, widened to every agent when they hide the agents it names or
    /// it names none (such a link carries no sender).
    static func opening(_ chips: [String], agents: [String], spot: PaiLink.Spot?) -> [String] {
        guard spot != nil else { return agents.isEmpty ? chips : agents }
        guard !agents.isEmpty else { return [] }
        return chips.isEmpty || agents.contains(where: chips.contains) ? chips : []
    }

    /// His pick on the chips, kept for the next open.
    func choose(_ chips: [String]) {
        UserDefaults.standard.set(chips, forKey: Self.filtersKey)
        filters = chips
    }

    /// The All chip: every agent, everything said.
    func showAll() {
        pendingOnly = false
        choose([])
    }

    func togglePending() {
        pendingOnly.toggle()
    }

    /// A tap on an agent's chip: that agent alone.
    func select(agent slug: String) {
        choose([slug])
    }

    /// A long press on an agent's chip: added to the agents shown, or taken out of them.
    func toggle(agent slug: String) {
        choose(filters.contains(slug) ? filters.filter { $0 != slug } : filters + [slug])
    }

    func focused() {
        focus = nil
    }

    // MARK: Rows

    /// The newest page for the filters now. Rows the stream brought while it was on its way are newer and stay.
    func reload() {
        loadTask?.cancel()
        if !refreshing { refreshing = true }
        restartPaging()
        let filters = self.filters, pending = pendingOnly, generation = self.generation, held = newestId ?? 0
        loadTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if generation == self.generation { self.refreshing = false }
            }
            do {
                let fetched = try await self.store.client.groupMessages(agents: filters, pending: pending, limit: Self.page)
                guard !Task.isCancelled, generation == self.generation else { return }
                self.merge(newest: fetched, heldAtSend: held, keepOlder: false)
                self.error = nil
                if filters.isEmpty, !pending { PaiCache.save(fetched, Self.cacheName) }
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, generation == self.generation else { return }
                self.error = error.localizedDescription
            }
        }
    }

    /// Back on the stream (`hello`): the newest page afresh, so the rows logged, redrawn or deleted while it was down
    /// are right; the older rows held stay when the page reaches them, else paging starts again from it.
    private func catchUp() {
        reconciling = true
        Task { [weak self] in
            guard let self else { return }
            await self.loadTask?.value
            let generation = self.generation, held = self.newestId ?? 0
            do {
                let fetched = try await self.store.client.groupMessages(agents: self.filters, pending: self.pendingOnly, limit: Self.page)
                guard generation == self.generation else { return }
                self.merge(newest: fetched, heldAtSend: held, keepOlder: true)
                self.error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// The newest page (oldest id first) in place of what it covers: rows the stream brought after it was sent stay,
    /// and the older rows held stay only when `keepOlder` and nothing lies between them and the page; dropped, paging
    /// starts again from the page.
    private func merge(newest fetched: [PaiLogMessage], heldAtSend: Int, keepOlder: Bool) {
        let full = fetched.count >= Self.page
        let first = fetched.first?.id ?? .max
        let older = full && keepOlder && (newestId ?? 0) >= first ? rows.filter { $0.id < first } : []
        if keepOlder, older.isEmpty, rows.contains(where: { $0.id < first }) { restartPaging() }
        let newer = rows.filter { $0.id > (fetched.last?.id ?? heldAtSend) && shows($0) }
        // The box's own filter, held again here: a box older than the Pending view answers it with every row.
        rows = (older + fetched.filter(shows) + newer).sorted(by: Self.precedes)
        if older.isEmpty { hasOlder = full }
    }

    /// Paging back starts again from the next newest page: a page on its way for the rows before is dropped, and a
    /// failed one no longer offers Retry.
    private func restartPaging() {
        generation += 1
        olderTask = nil
        olderFailed = false
    }

    /// The page before the oldest row shown, once the newest page is in; a call while one is on its way waits for it.
    /// False when nothing older came.
    @discardableResult
    func loadOlder() async -> Bool {
        if let olderTask { return await olderTask.value }
        let task = Task { await self.fetchOlder() }
        olderTask = task
        let found = await task.value
        if olderTask == task { olderTask = nil }
        return found
    }

    private func fetchOlder() async -> Bool {
        await loadTask?.value
        guard hasOlder, let oldest = oldestId else { return false }
        olderFailed = false
        let generation = self.generation
        do {
            let older = try await store.client.groupMessages(agents: filters, pending: pendingOnly, before: oldest, limit: Self.page)
            guard generation == self.generation else { return false }
            let known = Set(rows.map(\.id))
            rows = (older.filter { !known.contains($0.id) && shows($0) } + rows).sorted(by: Self.precedes)
            hasOlder = older.count >= Self.page
            return !older.isEmpty
        } catch {
            if generation == self.generation { olderFailed = true }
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
    /// sender or `meta.agent`, his by recipient, whom it reached or the chips he had on (`meta.showing`).
    func shows(_ row: PaiLogMessage) -> Bool {
        guard row.from == "user" || row.to == "user" else { return false }
        if pendingOnly, !waits(row) { return false }
        guard !filters.isEmpty else { return true }
        if filters.contains(row.from) || row.meta.agent.map(filters.contains) == true { return true }
        guard row.from == "user" else { return false }
        return filters.contains(row.to) || ((row.meta.reached?.all ?? []) + (row.meta.showing ?? [])).contains(where: filters.contains)
    }

    /// Whether a row waits on his action, as the box's `pending` view counts it: an open ask's card, an open draft's
    /// card, a run with a step waiting on him.
    private func waits(_ row: PaiLogMessage) -> Bool {
        let needs = PaiChat.needs
        if row.kind == "ask", let ask = row.meta.askId { return needs.contains { $0.askId == ask } }
        if let draft = row.meta.draftId { return store.drafts.contains { $0.id == draft } }
        return row.meta.run?.waitsOnYou == true
    }

    /// What the Pending chip counts: the rows its view lists, what waits on him as an ask, a draft or a run's step, from the
    /// agents shown (the root's needs name no agent).
    static func pendingCount(_ needs: [PaiNeed], filters: [String]) -> Int {
        needs.filter { $0.hasRow && (filters.isEmpty || filters.contains($0.agent ?? PaiChat.rootSlug)) }.count
    }

    /// Whether an agent's rows are in view: its pushes show no banner then.
    func shows(agent: String) -> Bool {
        filters.isEmpty || filters.contains(agent)
    }

    /// His answer to an ask, from its own row (`kind: answer`, the ask's id).
    func answer(ask id: Int) -> String? {
        rows.last { $0.kind == "answer" && $0.meta.askId == id }?.body
    }

    /// A row that came live, where it sorts, when the filters show it.
    private func insert(_ row: PaiLogMessage) {
        guard shows(row), !rows.contains(where: { $0.id == row.id }) else { return }
        arrived.insert(row.id)
        rows.insert(row, at: rows.firstIndex { Self.precedes(row, $0) } ?? rows.endIndex)
    }

    /// Rows sit by when they were said, the id breaking ties: a reply is dated by when its words began, so his message
    /// sent while it was written comes after it, as on the web. Paging goes by id.
    private static func precedes(_ a: PaiLogMessage, _ b: PaiLogMessage) -> Bool {
        (a.createdAt, a.id) < (b.createdAt, b.id)
    }

    private var oldestId: Int? { rows.map(\.id).min() }
    private var newestId: Int? { rows.map(\.id).max() }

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
            if marksAtOpen == nil { loadMarks() }
        case "message.new":
            guard let row = try? event.payload.decode(PaiLogMessage.self) else { return }
            if endsTurn(row), let turn = working.removeValue(forKey: row.from), !turn.tools.isEmpty {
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

    /// An agent's words to him drawn here end its working line: its events, hand-offs and notes to sessions do not
    /// (`session.turn_end` ends the rest).
    private func endsTurn(_ row: PaiLogMessage) -> Bool {
        row.from != "user" && row.to == "user" && PaiGroupItems.isWords(row) && shows(row)
    }

    /// After a reconnect, who is mid-turn by the box's own word (its session busy): a turn that ended while the stream
    /// was down leaves no working line behind.
    private func reconcile(_ agents: [PaiAgent]) {
        guard reconciling else { return }
        reconciling = false
        let busy = agents.filter { $0.session?.state == "busy" }.map(\.slug)
        working = Dictionary(uniqueKeysWithValues: busy.map { ($0, working[$0] ?? Turn()) })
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

    /// His message to the group (`PaiOutbox`, so it outlives this screen), shown to the agents on the chips and the ones
    /// he named with `@` (`PaiMentions`): each of them acts on it, the box may add others.
    func send(text: String, uploads: [PaiUpload], replyTo: Int?) {
        let mention = PaiMentions.resolve(text, among: store.agents)
        store.outbox.send(text: mention.text, uploads: uploads, replyTo: replyTo, showing: filters + mention.agents.filter { !filters.contains($0) })
    }

    // MARK: Reading

    /// What counts as unread for an agent: its words to him past his read mark in its chat (`/agents` `unreadAt`); no
    /// mark yet counts from the start, as the box does.
    func unread(_ agent: PaiAgent) -> Int {
        let mark = marks["chat:\(agent.slug)"] ?? 0
        return (agent.unreadAt ?? []).filter { $0 > mark }.count
    }

    /// The box's marks, once (`marksAtOpen`), merged with any moved here meanwhile; a read asked for before they came
    /// goes now.
    private func loadMarks() {
        Task { [weak self] in
            guard let self else { return }
            do {
                let fetched = try await self.store.client.readMarks()
                guard self.marksAtOpen == nil else { return }
                self.marksAtOpen = fetched
                self.marks = fetched.merging(self.marks, uniquingKeysWith: max)
                if self.readOnLoad { self.read() }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// He is at the newest row: each shown agent's chat is read up to that agent's own newest row here, never past it,
    /// so a reply dated before a later row (its words began earlier) still counts unread until it is drawn. Waits for the
    /// box's marks, so the "New" line and the counts start from them.
    func read() {
        guard marksAtOpen != nil else {
            readOnLoad = true
            return
        }
        readOnLoad = false
        var newest: [String: Double] = [:]
        for row in rows where store.agent(row.from) != nil && shows(agent: row.from) {
            newest[row.from] = max(newest[row.from] ?? 0, row.createdAt)
        }
        let moved = newest.filter { slug, at in (marks["chat:\(slug)"] ?? 0) < at }
        guard !moved.isEmpty else { return }
        let held = marks
        for (slug, at) in moved { marks["chat:\(slug)"] = at }
        Task { [weak self, store] in
            for (slug, at) in moved {
                do {
                    try await store.client.markRead(place: "chat:\(slug)", at: at)
                } catch {
                    // The box kept the older mark: so does this screen, and the next read tries again.
                    self?.restore(mark: "chat:\(slug)", from: at, to: held["chat:\(slug)"])
                }
            }
            // The agents' unread words (`unreadAt`) are counted against the marks just moved.
            store.refreshAgents()
        }
    }

    /// A mark the box refused to move goes back, unless a later read moved it again meanwhile.
    private func restore(mark place: String, from at: Double, to back: Double?) {
        if marks[place] == at { marks[place] = back }
    }
}
