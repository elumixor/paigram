import Combine
import Foundation
import SwiftUI
import UIKit

/// One store for the app's lifetime, started at launch and on sign-in (`PaiAgentPeers.attach`); the screens read from it.
@available(iOS 16.0, *)
@MainActor
public enum PaiHost {
    public static let store = PaiStore()
}

/// pai's live state, kept current from the one global event stream: the threads (counted in settings), the agents,
/// what waits on him, the drafts, the usage, the group chat's last row (`PaiGroupEntry.line`) and his group messages on
/// their way (`outbox`), which outlive the screen they were sent from. Each connection's
/// `hello` fetches all of it afresh, so nothing missed while the stream was down stays stale. Every event is handed
/// on through `events`, so a screen that follows more (the group chat) needs no second stream.
@available(iOS 16.0, *)
@MainActor
public final class PaiStore: ObservableObject {
    @Published public private(set) var sessions: [PaiSession] = []
    /// pai and its agents; the same list `PaiChat.agents` keeps for code off the main thread.
    @Published public private(set) var agents: [PaiAgent] = PaiChat.agents
    @Published public private(set) var connectionError: String?
    /// Messages agents wrote for the user to send, still waiting on him.
    @Published public private(set) var drafts: [PaiDraft] = []

    /// Every event of the stream, as it arrives.
    public let events = PassthroughSubject<PaiEvent, Never>()
    public let client: PaiClient
    let outbox: PaiOutbox
    private var followTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var agentsTask: Task<Void, Never>?
    private var needsTask: Task<Void, Never>?
    private var draftsTask: Task<Void, Never>?
    private var foregroundObserver: NSObjectProtocol?
    /// Fetches that have succeeded once: until then a refresh goes at once, after that it waits out a burst of events.
    private var settled: Set<String> = []

    private static let reconnectDelay: UInt64 = 4_000_000_000
    private static let refreshDebounce: UInt64 = 300_000_000

    public init() {
        let client = PaiClient()
        self.client = client
        self.outbox = PaiOutbox(client: client)
        PaiPerf.first("store.init")
    }

    /// No wait before a fetch that has not succeeded yet, the debounce after.
    private func delay(_ fetch: String) -> UInt64 {
        settled.contains(fetch) ? Self.refreshDebounce : 0
    }

    public var running: [PaiSession] { sessions.filter { $0.isRunning && !$0.isWaiting } }
    public var waiting: [PaiSession] { sessions.filter { $0.isWaiting } }

    public func start() {
        guard followTask == nil else { return }
        PaiPerf.first("store.start")
        connectionError = nil
        refresh()
        if foregroundObserver == nil {
            foregroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.returned() }
            }
        }
        follow()
    }

    /// The stream, reconnected after a pause whenever it ends; each connection opens with `hello`.
    private func follow() {
        followTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                do {
                    for try await event in self.client.events() {
                        self.handle(event)
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    self.connectionError = error.localizedDescription
                }
                try? await Task.sleep(nanoseconds: Self.reconnectDelay)
            }
        }
    }

    /// Back from the background (not from Control Center or a system sheet, which leave a live stream alone): the stream
    /// may have died there unnoticed, so it connects afresh, and its `hello` refreshes everything.
    private func returned() {
        guard let followTask else { return }
        followTask.cancel()
        follow()
    }

    public func stop() {
        followTask?.cancel()
        followTask = nil
    }

    public func refresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: self.delay("refresh"))
            guard !Task.isCancelled else { return }
            await self.load()
        }
    }

    private func load() async {
        refreshAgents()
        refreshNeeds()
        refreshDrafts()
        Task { [client] in
            if let newest = try? await client.groupMessages(agents: [], limit: 1).last { PaiGroupEntry.line = newest }
        }
        Task { [client] in
            if let usage = try? await client.usage() {
                PaiPerf.mark("load.usage")
                PaiChat.usage = usage
            }
        }
        do {
            let tasks = try await client.tasks()
            sessions = Self.sorted(tasks.live + tasks.recent.filter { recent in !tasks.live.contains { $0.sessionId == recent.sessionId } })
            connectionError = nil
            settled.insert("refresh")
        } catch is CancellationError {
            return
        } catch {
            connectionError = error.localizedDescription
        }
    }

    /// Top-level threads, the ones needing attention first.
    private static func sorted(_ sessions: [PaiSession]) -> [PaiSession] {
        sessions.filter { $0.parent == nil }.sorted { a, b in
            let ra = a.isWaiting ? 0 : a.isRunning ? 1 : 2
            let rb = b.isWaiting ? 0 : b.isRunning ? 1 : 2
            return ra != rb ? ra < rb : a.lastActivity > b.lastActivity
        }
    }

    private static let refreshingKinds: Set<String> = [
        PaiEvent.hello, "task.created", "task.added", "task.updated", "session.started", "session.resumed", "session.turn_end", "session.exit",
        "session.question", "session.answer", "session.input", "session.error",
    ]

    private static let answeringKinds: Set<String> = ["session.phase", "session.input", "session.turn_end", "session.exit"]

    private func handle(_ event: PaiEvent) {
        // The agent's session spoke: the busy shown since the user's send gives way to its real status.
        if Self.answeringKinds.contains(event.kind), let id = event.sessionId {
            PaiExpected.unexpect(PaiChat.agents.first { $0.sessionId == id }?.slug)
        }
        if event.kind == "mock.changed" { PaiMocks.apply(event.payload) }
        if event.kind == "update.ready" { PaiAppUpdate.check() }
        if event.kind.hasPrefix("agent.") || event.kind == "session.turn_end" { refreshAgents() }
        if event.kind.hasPrefix("draft.") || event.kind == "message.new" { refreshDrafts() }
        // A task waiting on the user is one of the decisions `/needs` serves, so a task that was
        // finished anywhere — by him, by an agent, in conversation — has to take its card away.
        if event.kind == "message.new" || event.kind == "session.question" || event.kind == "session.answer" || event.kind.hasPrefix("ask.") || event.kind.hasPrefix("task.") { refreshNeeds() }
        if event.kind == "message.new", let row = try? event.payload.decode(PaiLogMessage.self), row.from == "user" || row.to == "user" {
            PaiGroupEntry.line = row
            outbox.arrived(row)
        }
        if Self.refreshingKinds.contains(event.kind) { refresh() }
        events.send(event)
    }

    // MARK: Decisions

    /// What waits on the user, fetched again whenever a question opens or closes anywhere.
    public func refreshNeeds() {
        needsTask?.cancel()
        needsTask = Task { [weak self] in
            guard let delay = self?.delay("needs") else { return }
            try? await Task.sleep(nanoseconds: delay)
            guard let self, !Task.isCancelled, let fetched = try? await self.client.needs() else { return }
            PaiPerf.mark("load.needs")
            self.settled.insert("needs")
            PaiChat.needs = fetched
            PaiNotificationAnswer.withdrawAnswered(open: fetched)
        }
    }

    /// Takes back an optimistic settle the daemon refused; the need comes back with the refetch.
    public func unsettle(_ key: String) {
        PaiSettled.remove(key)
        refreshNeeds()
    }

    // MARK: Drafts

    public func refreshDrafts() {
        draftsTask?.cancel()
        draftsTask = Task { [weak self] in
            guard let delay = self?.delay("drafts") else { return }
            try? await Task.sleep(nanoseconds: delay)
            guard let self, !Task.isCancelled, let fetched = try? await self.client.drafts() else { return }
            self.settled.insert("drafts")
            let pending = fetched.filter(\.isPending)
            if pending != self.drafts { self.drafts = pending }
        }
    }

    /// Sends or drops a draft; its card goes at once and comes back if the daemon refuses.
    public func resolve(draft id: Int, send: Bool) async throws {
        let held = drafts
        drafts.removeAll { $0.id == id }
        do {
            if send {
                try await client.sendDraft(id)
            } else {
                try await client.discardDraft(id)
            }
        } catch {
            drafts = held
            throw error
        }
    }

    // MARK: Agents

    public func agent(_ slug: String) -> PaiAgent? { agents.first { $0.slug == slug } }

    public func refreshAgents() {
        agentsTask?.cancel()
        agentsTask = Task { [weak self] in
            guard let delay = self?.delay("agents") else { return }
            try? await Task.sleep(nanoseconds: delay)
            guard let self, !Task.isCancelled, let fetched = try? await self.client.agents() else { return }
            PaiPerf.mark("load.agents")
            self.settled.insert("agents")
            PaiChat.agents = fetched
            for agent in fetched where agent.isReportedBusy { PaiExpected.unexpect(agent.slug) }
            if fetched != self.agents { self.agents = fetched }
        }
    }
}
