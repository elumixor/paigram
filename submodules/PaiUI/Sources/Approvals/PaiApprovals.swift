import AccountContext
import Combine
import Display
import Foundation
import PaiGlance
import UIKit

/// Every run step that waits on his approval (a browser task's grant, a root script, a datovka send, pai's own checks,
/// any change card), on one screen of Telegram's item list (`PaiApprovalsController.swift`): per card its question,
/// its state, the page's picture, Approve (the card's screen, `PaiApprove`) and Deny. A browser task's box holds one
/// grant card at a time, so it is one card. Opened from the group chat's header, a `paigram://approvals?change=<hash>`
/// link (a change push's Approve, the Apple Watch's hand-off), which opens that card's screen too.
public enum PaiApprovals {
    /// Opens the screen, scrolled to the card of change `focus` and with that card's screen over it, when
    /// given. One per navigation stack: an open one is popped back to and refocused. Main thread only.
    @available(iOS 16.0, *)
    public static func open(context: AccountContext, navigationController: NavigationController, focus: String? = nil) {
        MainActor.assumeIsolated {
            PaiHost.store.start()
            if let existing = PaiApprovalsScreen.current, let controller = existing.controller,
               navigationController.viewControllers.contains(where: { $0 === controller }) {
                if navigationController.topViewController !== controller {
                    navigationController.popToViewController(controller, animated: true)
                }
                existing.model.focus = focus
                if let focus { existing.model.open(focus) }
            } else {
                let screen = PaiApprovalsScreen(context: context, model: PaiApprovalsModel(store: PaiHost.store, focus: focus, fixture: PaiApprovalsFixture.requested))
                let controller = screen.makeController()
                // The card's screen rises once the list is on screen, not over the screen being left.
                navigationController.pushViewController(controller, animated: true) {
                    if let focus { MainActor.assumeIsolated { screen.model.open(focus) } }
                }
            }
        }
    }

    /// `paigram://approvals?change=<hash>` (`case=` picks a fixture, simulator only).
    @available(iOS 16.0, *)
    public static func open(url: URL, context: AccountContext, navigationController: NavigationController) {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in query.first(where: { $0.name == name })?.value }
        PaiApprovalsFixture.pick(value("case"))
        open(context: context, navigationController: navigationController, focus: value("change"))
    }

    /// The link the Watch's hand-off notification opens.
    public static func link(focus hash: String?) -> String {
        "paigram://approvals" + (hash.map { "?change=\($0)" } ?? "")
    }
}

/// One card: the run's step waiting on the change `hash`.
struct PaiApproval: Identifiable, Equatable {
    enum Kind { case grant, root, datovka, change }

    let run: PaiRun
    let step: PaiRun.Step
    let hash: String
    let change: PaiChange
    /// When the run's row was written (ms).
    let createdAt: Double

    var id: String { PaiRun.needId(run: run.id, step: step.id) }
    var waits: Bool { step.state == .needsYou && change.isPending && (change.expires ?? .infinity) > Date().timeIntervalSince1970 * 1000 }

    /// By the record, as the card's screen reads it.
    var kind: Kind {
        switch change.record.flatMap(PaiChangeCheck.signKind) {
        case .grant?: return .grant
        case .root?: return .root
        case .datovka?: return .datovka
        case .card?, nil: return .change
        }
    }

    /// The run's steps that wait on his approval.
    static func of(_ row: PaiLogMessage) -> [PaiApproval] {
        guard let run = row.meta.run, !run.state.isEnded else { return [] }
        return run.steps.compactMap { step in
            guard step.state == .needsYou, case let .approve(hash, change) = step.ask else { return nil }
            return PaiApproval(run: run, step: step, hash: hash, change: change, createdAt: row.createdAt)
        }
    }
}

@available(iOS 16.0, *)
@MainActor
final class PaiApprovalsModel: ObservableObject {
    enum Outcome: Equatable { case approved, denied }
    enum Action: Equatable { case approve, deny }

    /// nil until the first list (from the box or the cache).
    @Published private(set) var items: [PaiApproval]?
    /// Set while the box is out of reach: the list shown is the one cached then.
    @Published private(set) var offlineSince: Date?
    @Published private(set) var busy: [String: Action] = [:]
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var outcomes: [String: Outcome] = [:]
    /// The change whose card to scroll to.
    @Published var focus: String?
    /// Moves on every few seconds, so a card that lapses reads Expired.
    @Published private(set) var now = Date()

    private let store: PaiStore
    private let fixture: PaiApprovalsFixture?
    private var events: AnyCancellable?
    private var reloadTask: Task<Void, Never>?
    private var clock: Task<Void, Never>?
    private static let cacheName = "approvals.\(PaiRun.cacheVersion)"
    /// How long an answered card stays, saying how it ended, before it goes.
    private static let linger: Duration = .milliseconds(2400)

    private struct Cached: Codable {
        let at: Date
        let rows: [PaiLogMessage]
    }

    init(store: PaiStore, focus: String?, fixture: PaiApprovalsFixture?) {
        self.store = store
        self.focus = focus
        self.fixture = fixture
        events = store.events
            .filter { ["message.new", "message.updated", "message.deleted", PaiEvent.hello].contains($0.kind) || $0.kind.hasPrefix("change.") }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reload(after: .milliseconds(300)) }
    }

    /// The cards that still wait.
    var waitingCount: Int { (items ?? []).filter { $0.waits && outcomes[$0.id] == nil }.count }

    func start() async {
        clock = clock ?? Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(10))
                guard let self else { return }
                self.now = Date()
            }
        }
        if let fixture {
            if !fixture.loading { show(fixture.rows, cached: fixture.offline ? Date().addingTimeInterval(-1260) : nil) }
            return
        }
        if items == nil, let cached = await PaiCache.load(Cached.self, Self.cacheName) {
            show(cached.rows, cached: nil)
        }
        await load()
    }

    func reload(after delay: Duration = .zero) {
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.load()
        }
    }

    private func load() async {
        guard fixture == nil else {
            show(fixture?.rows ?? [], cached: nil)
            return
        }
        do {
            async let pending = store.client.groupMessages(agents: [], pending: true, limit: 100)
            async let recent = store.client.groupMessages(agents: [], limit: 60)
            var byId: [Int: PaiLogMessage] = [:]
            for row in try await recent + pending { byId[row.id] = row }
            let rows = byId.values.filter { !PaiApproval.of($0).isEmpty }
            PaiCache.save(Cached(at: Date(), rows: rows), Self.cacheName)
            show(rows, cached: nil)
        } catch {
            if items == nil { items = [] }
            if offlineSince == nil {
                offlineSince = (await PaiCache.load(Cached.self, Self.cacheName))?.at ?? Date()
            }
        }
    }

    private func show(_ rows: [PaiLogMessage], cached: Date?) {
        offlineSince = cached
        var fresh = rows.flatMap(PaiApproval.of)
        // An answered card stays until its linger ends, though the box has already redrawn its run.
        for old in items ?? [] where outcomes[old.id] != nil && !fresh.contains(where: { $0.id == old.id }) {
            fresh.append(old)
        }
        items = fresh.sorted { a, b in
            if a.waits != b.waits { return a.waits }
            return (a.change.expires ?? .infinity, a.id) < (b.change.expires ?? .infinity, b.id)
        }
    }

    // MARK: Answers

    /// Opens the card's screen, answered there (a fixture's approved at once).
    func approve(_ item: PaiApproval) {
        answer(item, .approve) { [fixture] in
            if let fixture {
                try await fixture.answer()
                return .approved
            }
            switch await PaiApprove.approve(item.hash) {
            case .approved: return .approved
            case .denied: return .denied
            case .closed: throw CancellationError()
            }
        }
    }

    /// A link's card: through its item when the list holds it, else its screen alone (the list follows the box).
    func open(_ hash: String) {
        if let item = items?.first(where: { $0.hash == hash }) {
            approve(item)
        } else {
            Task { _ = await PaiApprove.approve(hash) }
        }
    }

    func deny(_ item: PaiApproval) {
        answer(item, .deny) { [fixture] in
            if let fixture { try await fixture.answer(refuses: false) } else { try await PaiApprove.deny(item.hash) }
            return .denied
        }
    }

    private func answer(_ item: PaiApproval, _ action: Action, _ send: @escaping () async throws -> Outcome) {
        let key = item.id
        guard busy[key] == nil else { return }
        busy[key] = action
        errors[key] = nil
        Task {
            var outcome = Outcome.denied
            let answered = await PaiAnswer.send(need: key) { outcome = try await send() }
            busy[key] = nil
            switch answered {
            case .sent:
                UINotificationFeedbackGenerator().notificationOccurred(outcome == .approved ? .success : .warning)
                outcomes[key] = outcome
                try? await Task.sleep(for: Self.linger)
                items?.removeAll { $0.id == key }
                outcomes[key] = nil
                reload()
            case .closed:
                break
            case let .refused(reason):
                errors[key] = reason
            }
        }
    }
}

/// One answer to the box for need `key`, as every screen gives it (`PaiApprovalsModel`, `PaiRunPresser`): a light tap,
/// the need settled at once (`PaiSettled`), taken back when the box refuses or he closed the card's screen.
@available(iOS 16.0, *)
@MainActor
enum PaiAnswer {
    enum Result: Equatable {
        case sent
        /// He closed the card's screen or cancelled: nothing went, the step just waits again.
        case closed
        case refused(String)
    }

    static func send(need key: String, _ send: () async throws -> Void) async -> Result {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        PaiSettled.add(key)
        do {
            try await send()
            return .sent
        } catch {
            PaiHost.store.unsettle(key)
            return error is CancellationError ? .closed : .refused(PaiApprove.words(error))
        }
    }
}
