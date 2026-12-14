import AccountContext
import Combine
import Display
import Foundation
import SwiftUI
import UIKit

/// Every run step that waits on his passkey (a browser step, a payment, a root script, any change card), on one screen:
/// its lines, its screenshot, Deny, Approve (this phone's passkey, the challenge minted at the tap) and, for a lapsed
/// browser step, Try again. Opened from the group chat's header, a `paigram://approvals?change=<hash>` link, and the
/// Apple Watch's "Approve on iPhone" (`PaiGlanceSync`).
public enum PaiApprovals {
    /// Opens the screen, scrolled to and flashing the card of change `focus` when given. One per navigation stack: an open
    /// one is popped back to and refocused. Main thread only.
    @available(iOS 16.0, *)
    public static func open(context: AccountContext, navigationController: NavigationController, focus: String? = nil) {
        MainActor.assumeIsolated {
            PaiHost.store.start()
            if let existing = navigationController.viewControllers.lazy.compactMap({ $0 as? PaiApprovalsController }).last {
                if navigationController.topViewController !== existing {
                    navigationController.popToViewController(existing, animated: true)
                }
                existing.model.focus = focus
            } else {
                navigationController.pushViewController(PaiApprovalsController(context: context, focus: focus, fixture: PaiApprovalsFixture.requested))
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

    /// The link the watch's hand-off notification opens.
    public static func link(focus hash: String?) -> String {
        "paigram://approvals" + (hash.map { "?change=\($0)" } ?? "")
    }
}

@available(iOS 16.0, *)
final class PaiApprovalsController: PaiHostedController {
    let model: PaiApprovalsModel

    @MainActor
    init(context: AccountContext, focus: String?, fixture: PaiApprovalsFixture?) {
        let model = PaiApprovalsModel(store: PaiHost.store, focus: focus, fixture: fixture)
        self.model = model
        super.init(context: context)
        self.navigationPresentation = .default
        let back: () -> Void = { [weak self] in
            _ = (self?.navigationController as? NavigationController)?.popViewController(animated: true)
        }
        let review: (String) -> Void = { [weak self] hash in
            guard let self else { return }
            (self.navigationController as? NavigationController)?.pushViewController(paiChangeController(context: self.context, hash: hash))
        }
        self.host(PaiApprovalsView(model: model, back: back, review: review))
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var hostedBackground: UIColor { .systemGroupedBackground }
}

/// One card: the run's step waiting on (or lapsed for) the change `hash`.
struct PaiApproval: Identifiable, Equatable {
    enum Kind { case browser, payment, root, datovka, change }

    let run: PaiRun
    let step: PaiRun.Step
    let hash: String
    let change: PaiChange
    /// When the run's row was written (ms).
    let createdAt: Double

    var id: String { PaiRun.needId(run: run.id, step: step.id) }
    var retry: PaiRun.Button? { step.buttons.first { $0.id == "retry" } }
    var doneMyself: PaiRun.Button? { step.buttons.first { $0.id == "self" } }
    var waits: Bool { step.state == .needsYou && change.isPending && (change.expires ?? .infinity) > Date().timeIntervalSince1970 * 1000 }

    var kind: Kind {
        if change.page?.payment != nil { return .payment }
        if change.approval != nil { return .browser }
        if change.op?.connector == "pai-root" { return .root }
        if change.datovka != nil { return .datovka }
        return .change
    }

    /// Only this iPhone's passkey approves it: pai takes no watch key for a browser step, a root script or a datovka send.
    var needsPhone: Bool { change.approval != nil || kind == .root || kind == .datovka }

    /// The run's steps that ask for a passkey and still matter: waiting, or lapsed with Try again.
    static func of(_ row: PaiLogMessage) -> [PaiApproval] {
        guard let run = row.meta.run else { return [] }
        return run.steps.compactMap { step in
            guard case let .passkey(hash, change) = step.ask else { return nil }
            let retry = step.buttons.contains { $0.id == "retry" }
            guard (step.state == .needsYou && !run.state.isEnded) || retry else { return nil }
            return PaiApproval(run: run, step: step, hash: hash, change: change, createdAt: row.createdAt)
        }
    }
}

@available(iOS 16.0, *)
@MainActor
final class PaiApprovalsModel: ObservableObject {
    enum Outcome: Equatable { case approved, denied, myself }
    enum Action: Equatable { case approve, deny, press }

    /// nil until the first list (from the box or the cache).
    @Published private(set) var items: [PaiApproval]?
    /// Set while the box is out of reach: the list shown is the one cached then.
    @Published private(set) var offlineSince: Date?
    @Published private(set) var busy: [String: Action] = [:]
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var outcomes: [String: Outcome] = [:]
    /// The change whose card to scroll to and flash.
    @Published var focus: String?

    private let store: PaiStore
    private let fixture: PaiApprovalsFixture?
    private var events: AnyCancellable?
    private var reloadTask: Task<Void, Never>?
    private static let cacheName = "approvals"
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

    /// Waiting cards, soonest to lapse first; lapsed ones with Try again after them.
    var waitingCount: Int { (items ?? []).filter { $0.waits && outcomes[$0.id] == nil }.count }

    func start() async {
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

    func approve(_ item: PaiApproval) {
        answer(item, .approve, outcome: .approved) { [fixture] in
            if let fixture { try await fixture.answer() } else { try await PaiPasskeys.approve(item.hash) }
        }
    }

    func deny(_ item: PaiApproval) {
        answer(item, .deny, outcome: .denied) { [fixture] in
            if let fixture { try await fixture.answer(refuses: false) } else { try await PaiPasskeys.deny(item.hash) }
        }
    }

    /// I did it myself, or a lapsed card's Try again (the box asks anew; the step's next card replaces this one).
    func press(_ item: PaiApproval, _ button: PaiRun.Button) {
        let myself = button.id == "self"
        answer(item, .press, outcome: myself ? .myself : nil) { [fixture, store] in
            if let fixture { try await fixture.answer(refuses: false) } else { try await store.client.press(run: item.run.id, step: item.step.id, button: button.id, text: nil) }
        }
    }

    private func answer(_ item: PaiApproval, _ action: Action, outcome: Outcome?, _ send: @escaping () async throws -> Void) {
        let key = item.id
        guard busy[key] == nil else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        busy[key] = action
        errors[key] = nil
        PaiSettled.add(key)
        Task {
            do {
                try await send()
                busy[key] = nil
                if let outcome {
                    UINotificationFeedbackGenerator().notificationOccurred(outcome == .approved ? .success : .warning)
                    outcomes[key] = outcome
                    try? await Task.sleep(for: Self.linger)
                    withAnimation(.easeOut(duration: 0.3)) {
                        items?.removeAll { $0.id == key }
                        outcomes[key] = nil
                    }
                } else {
                    fixture?.retried(item)
                }
                reload()
            } catch {
                busy[key] = nil
                store.unsettle(key)
                errors[key] = error is CancellationError ? "Passkey sheet closed. Nothing was signed." : error.localizedDescription
            }
        }
    }
}
