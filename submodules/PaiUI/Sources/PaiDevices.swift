import Combine
import Foundation
import PaiGlance
import UIKit

/// What Settings › pai shows of the device keys (pai's docs/device-keys.md): every paired key (`GET /device-keys`: this
/// iPhone's, the Apple Watch's, the Macs', other iPhones') and whether each approves, this iPhone's fingerprint, whether
/// the Watch can be added, the unlock window and the kill switch.
struct PaiDeviceState: Equatable {
    /// This iPhone's key (SPKI DER), nil when none is stored.
    var spki: Data?
    var keys: [PaiDeviceKeyRow] = []
    var unlock: PaiUnlockState?
    var frozen = false
    var busy = false
    var watch: PaiGlanceSync.WatchState = .none
    /// Why no card waits to confirm this iPhone: the box's refusal, in Paigram's words.
    var waitingWhy: String?
    var error: String?

    var phoneRow: PaiDeviceKeyRow? {
        spki.map(PaiDeviceKey.keyId).flatMap { id in keys.first { $0.id == id } }
    }

    var phoneApproves: Bool { phoneRow?.pinned == true }

    /// This iPhone first, then the others as the box lists them.
    var rows: [PaiDeviceKeyRow] {
        let mine = phoneRow?.id
        return keys.filter { $0.id == mine } + keys.filter { $0.id != mine }
    }

    var hasWatchKey: Bool { keys.contains { $0.kind == "watch" && $0.device == phoneRow?.device } }

    /// A paired key that does not approve yet and that this iPhone can confirm.
    var confirmable: Bool { phoneApproves && keys.contains { $0.pinned == false } }
}

/// Keeps `PaiDeviceState` current: on load, back from the background, each key, device, unlock, kill switch and card
/// event of pai's stream, a card screen closing, and the watch's state changing.
@available(iOS 16.0, *)
@MainActor
final class PaiDeviceModel: ObservableObject {
    @Published private(set) var state = PaiDeviceState(watch: PaiGlanceSync.shared.watchState)

    private var subscriptions: Set<AnyCancellable> = []
    private var reloadTask: Task<Void, Never>?
    /// The keys (id and whether each approves) the card was last asked for.
    private var askedFor: [String]?

    /// The events after which keys, devices, the unlock or the kill switch may read otherwise.
    static let reloadingKinds: Set<String> = [
        PaiEvent.hello, "device-key.paired", "device-key.removed", "device-key.approvers", "device.linked", "device.revoked",
        "change.decided", "unlock.changed", "killswitch.changed",
    ]
    private static let debounce: Duration = .milliseconds(300)

    init() {
        PaiHost.store.events
            .sink { [weak self] event in self?.handle(event) }
            .store(in: &subscriptions)
        let center = NotificationCenter.default
        Publishers.Merge(center.publisher(for: UIApplication.willEnterForegroundNotification), center.publisher(for: PaiApprove.cardClosed))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reload() }
            .store(in: &subscriptions)
        center.publisher(for: PaiGlanceSync.watchChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.state.watch = PaiGlanceSync.shared.watchState }
            .store(in: &subscriptions)
    }

    /// A key, device, unlock, kill switch or card event, or the key notice kept in root's chat (`meta.event`
    /// `key.changed`).
    private func handle(_ event: PaiEvent) {
        let notice = event.kind == "message.new" && event.payload["meta"]?["event"]?.string == "key.changed"
        if notice || Self.reloadingKinds.contains(event.kind) { reload() }
    }

    /// A burst of triggers is one load.
    func reload() {
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled else { return }
            await self?.load()
        }
    }

    func load() async {
        var next = state
        var failures: [Error] = []
        next.watch = PaiGlanceSync.shared.watchState
        do { next.spki = try PaiDeviceKeyStore.phone.publicKey() } catch { failures.append(error) }
        do { next.keys = try await PaiApprove.keys() } catch { failures.append(error) }
        do { next.unlock = try await PaiApprove.unlockState() } catch { failures.append(error) }
        do { next.frozen = try await PaiApprove.pauseState().killswitch.paused } catch { failures.append(error) }
        next.error = failures.first.map(PaiApprove.words)
        await loadWaiting(&next)
        next.busy = state.busy
        state = next
    }

    /// While this iPhone waits, the card that confirms it on the approving iPhone, asked for once per set of keys (the
    /// same card while it waits, a lapsed one raised again), or why none can be.
    private func loadWaiting(_ next: inout PaiDeviceState) async {
        guard next.phoneRow?.pinned == false else {
            next.waitingWhy = nil
            askedFor = nil
            return
        }
        let set = next.keys.map { "\($0.id):\($0.pinned.map(String.init) ?? "-")" }
        guard set != askedFor else { return }
        askedFor = set
        do {
            next.waitingWhy = nil
            if try await PaiApprove.confirmDevices() == nil, let fresh = try? await PaiApprove.keys() { next.keys = fresh }
        } catch {
            next.waitingWhy = PaiApprove.words(error)
        }
    }

    func pair() { run { try await PaiApprove.pair() } }
    func addWatch() { run { _ = try await PaiApprove.pairWatch() } }
    func unlock(minutes: Int) { run { _ = try await PaiApprove.requestUnlock(minutes: minutes) } }
    func lock() { run { _ = try await PaiApprove.lock() } }
    func resume() { run { try await PaiApprove.resume() } }

    /// The card that confirms the new devices, approved here.
    func confirm() {
        run {
            if let hash = try await PaiApprove.confirmDevices() { _ = await PaiApprove.approve(hash) }
        }
    }

    private func run(_ body: @escaping () async throws -> Void) {
        guard !state.busy else { return }
        state.busy = true
        Task {
            var failure: String?
            do {
                try await body()
            } catch is CancellationError {
            } catch {
                failure = PaiApprove.words(error)
            }
            await load()
            state.busy = false
            if let failure { state.error = failure }
        }
    }
}
