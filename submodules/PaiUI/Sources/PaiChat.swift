import Foundation
import SwiftSignalKit

/// What pai's screens share about pai and its agents, readable from any queue: the agents, what waits on him, the usage.
public enum PaiChat {}

// MARK: pai and its agents

extension PaiChat {
    /// pai's own slug in the agent tree.
    public static let rootSlug = "root"

    private static let agentsCache = PaiCachedValue<[PaiAgent]>("agents", legacyKey: "pai.agents", empty: [])

    /// Posted on the main thread when the agent list changes.
    public static let agentsChanged = Notification.Name("pai.agentsChanged")

    /// Posted on the main thread when `usage` changes.
    public static let usageChanged = Notification.Name("pai.usageChanged")
    /// Posted on the main thread when `needs` changes.
    public static let needsChanged = Notification.Name("pai.needsChanged")
    private static let needsCache = PaiCachedValue<[PaiNeed]>("needs", empty: [])

    /// What waits on the user's decision now: the group chat's row counts them, Decisions lists them, agents wear a badge.
    /// The last list seen shows until the daemon answers.
    public static var needs: [PaiNeed] {
        get { PaiSettled.filter(needsCache.current) }
        set {
            if needsCache.set(newValue) { DispatchQueue.main.async { NotificationCenter.default.post(name: needsChanged, object: nil) } }
        }
    }

    /// `needs` now and on every change, for lists that count them.
    public static var needsSignal: Signal<[PaiNeed], NoError> {
        return Signal { subscriber in
            subscriber.putNext(needs)
            let observer = NotificationCenter.default.addObserver(forName: needsChanged, object: nil, queue: .main) { _ in
                subscriber.putNext(needs)
            }
            return ActionDisposable {
                NotificationCenter.default.removeObserver(observer)
            }
        }
    }

    private static let usageCache = PaiCachedValue<PaiUsage?>("usage", legacyKey: "pai.usage", empty: nil)

    /// The subscription's windows and what the sessions cost, last seen; the group chat's ring draws the one that runs out first.
    /// A reading without windows means the box could not read the plan, not that nothing is used: the last
    /// windows stay until they reset.
    public static var usage: PaiUsage? {
        get { usageCache.current }
        set {
            var value = newValue
            if let fresh = newValue, fresh.windows.isEmpty, let held = usageCache.current?.windows {
                let now = Date()
                value = PaiUsage(windows: held.filter { ($0.resetDate ?? .distantFuture) > now }, costUsd: fresh.costUsd, error: fresh.error, via: fresh.via, hold: fresh.hold)
            }
            if usageCache.set(value) { DispatchQueue.main.async { NotificationCenter.default.post(name: usageChanged, object: nil) } }
        }
    }

    /// Reads the cached agents, needs and usage off the main thread at launch, so the first screens find them in memory.
    public static func preload() {
        DispatchQueue.global(qos: .userInitiated).async {
            _ = agentsCache.current
            _ = needsCache.current
            _ = usageCache.current
        }
    }

    /// The last agent list seen, readable from any queue.
    public static var agents: [PaiAgent] {
        get { agentsCache.current }
        set {
            if agentsCache.set(newValue) { DispatchQueue.main.async { NotificationCenter.default.post(name: agentsChanged, object: nil) } }
        }
    }

    public static func agent(_ slug: String?) -> PaiAgent? {
        guard let slug else { return nil }
        return agents.first { $0.slug == slug }
    }

    /// The agents under one, open ones first, the latest active first.
    public static func children(of slug: String) -> [PaiAgent] {
        agents.filter { $0.parent == slug && $0.slug != slug }.sorted { a, b in
            if a.isClosed != b.isClosed { return !a.isClosed }
            return (a.lastActive ?? 0) > (b.lastActive ?? 0)
        }
    }

    /// Every agent in tree order, depth first from pai: how the group chat's filters run.
    public static func treeOrder() -> [PaiAgent] {
        var result: [PaiAgent] = []
        func walk(_ agent: PaiAgent) {
            guard !result.contains(where: { $0.slug == agent.slug }) else { return }
            result.append(agent)
            for child in children(of: agent.slug) { walk(child) }
        }
        if let pai = agent(rootSlug) { walk(pai) }
        let slugs = Set(agents.map(\.slug))
        // Agents whose parent is unknown hang under pai.
        for orphan in agents where orphan.parent.map({ !slugs.contains($0) }) ?? (orphan.slug != rootSlug) {
            walk(orphan)
        }
        return result
    }
}
