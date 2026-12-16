import Combine
import Foundation
import PaiGlance
import QuickLook
import SwiftUI
import UIKit

// MARK: Settings › pai

/// Settings › pai's device rows (pai's docs/device-keys.md): this iPhone's key (Pair, or paired and whether it approves,
/// with the fingerprint this iPhone computes), the Apple Watch's (Add, paired, or install Paigram on it first), the
/// unlock window (15 min, 1 h, 4 h: a card approved here at once) and Lock now, and while the kill switch holds
/// everything, Resume. Kept current: on appear, pull to refresh, back from the background, each key, device, unlock and
/// card event of pai's stream, a card screen closing, and the watch's state changing.
@available(iOS 16.0, *)
@MainActor
final class PaiDeviceModel: ObservableObject {
    /// This iPhone's key (SPKI DER), nil when none is stored.
    @Published private(set) var spki: Data?
    @Published private(set) var keys: [PaiDeviceKeyRow] = []
    @Published private(set) var unlock: PaiUnlockState?
    @Published private(set) var frozen = false
    @Published private(set) var busy = false
    @Published private(set) var watch: PaiGlanceSync.WatchState = PaiGlanceSync.shared.watchState
    /// Why no card waits to confirm this iPhone: the box's refusal, in Paigram's words.
    @Published private(set) var waitingWhy: String?
    @Published var error: String?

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
            .sink { [weak self] _ in self?.watch = PaiGlanceSync.shared.watchState }
            .store(in: &subscriptions)
    }

    /// A key, device, unlock, kill switch or card event, or the key notice kept in root's chat (`meta.event`
    /// `key.changed`).
    private func handle(_ event: PaiEvent) {
        let notice = event.kind == "message.new" && event.payload["meta"]?["event"]?.string == "key.changed"
        if notice || Self.reloadingKinds.contains(event.kind) { reload() }
    }

    var phoneRow: PaiDeviceKeyRow? {
        spki.map(PaiDeviceKey.keyId).flatMap { id in keys.first { $0.id == id } }
    }

    var watchRow: PaiDeviceKeyRow? {
        phoneRow.flatMap { phone in keys.first { $0.kind == "watch" && $0.device == phone.device } }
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
        var failures: [Error] = []
        watch = PaiGlanceSync.shared.watchState
        do { spki = try PaiDeviceKeyStore.phone.publicKey() } catch { failures.append(error) }
        do { keys = try await PaiApprove.keys() } catch { failures.append(error) }
        do { unlock = try await PaiApprove.unlockState() } catch { failures.append(error) }
        do { frozen = try await PaiApprove.pauseState().killswitch.paused } catch { failures.append(error) }
        await loadWaiting()
        error = failures.first.map(PaiApprove.words)
    }

    /// While this iPhone waits, the card that confirms it on the approving iPhone, asked for once per set of keys (the
    /// same card while it waits, a lapsed one raised again), or why none can be.
    private func loadWaiting() async {
        guard phoneRow?.pinned == false else {
            waitingWhy = nil
            askedFor = nil
            return
        }
        let set = keys.map { "\($0.id):\($0.pinned.map(String.init) ?? "-")" }
        guard set != askedFor else { return }
        askedFor = set
        do {
            waitingWhy = nil
            let waits = try await PaiApprove.confirmIPhones()
            if !waits, let fresh = try? await PaiApprove.keys() { keys = fresh }
        } catch {
            waitingWhy = PaiApprove.words(error)
        }
    }

    func pair() async { await run { try await PaiApprove.pair() } }
    func addWatch() async { await run { _ = try await PaiApprove.pairWatch() } }
    func unlock(minutes: Int) async { await run { _ = try await PaiApprove.requestUnlock(minutes: minutes) } }
    func lock() async { await run { _ = try await PaiApprove.lock() } }
    func resume() async { await run { try await PaiApprove.resume() } }

    private func run(_ body: () async throws -> Void) async {
        busy = true
        defer { busy = false }
        do {
            try await body()
            await load()
        } catch is CancellationError {
            await load()
        } catch {
            await load()
            self.error = PaiApprove.words(error)
        }
    }
}

@available(iOS 16.0, *)
struct PaiDeviceSection: View {
    @ObservedObject var model: PaiDeviceModel

    private static let windows: [(String, Int)] = [("15 minutes", 15), ("1 hour", 60), ("4 hours", 240)]

    var body: some View {
        Section {
            phone
            watch
            unlock
            if model.frozen {
                SettingsRow(symbol: "snowflake", color: .red, title: "Kill switch", value: "Frozen")
                Button("Resume all work") { Task { await model.resume() } }.disabled(model.busy)
            }
        } header: {
            Text("This iPhone")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let error = model.error { Text(error).foregroundStyle(.red) }
                if model.phoneRow == nil {
                    Text("Pairing signs you in again and makes this iPhone's key: it approves pai's cards with Face ID and never leaves the iPhone.")
                } else if model.phoneRow?.pinned == false {
                    Text(model.waitingWhy ?? "Confirm it on your other iPhone: a card waits there.")
                }
                if model.phoneRow != nil, model.watchRow == nil, model.watch == .notInstalled {
                    Text("iPhone Watch app › Available Apps › Paigram")
                }
            }
        }
        .task { await model.load() }
    }

    @ViewBuilder private var phone: some View {
        if let row = model.phoneRow, let spki = model.spki {
            SettingsRow(symbol: "iphone", color: .blue, title: "This iPhone", value: row.pinned.map { $0 ? "Approves" : "Waiting for confirmation" } ?? "Paired")
            Text(PaiDeviceKey.fingerprint(spki: spki)).font(.paiMonoSmall).foregroundStyle(.secondary)
        } else {
            Button { Task { await model.pair() } } label: {
                SettingsRow(symbol: "iphone", color: .blue, title: "Pair this iPhone")
            }
            .disabled(model.busy)
        }
    }

    @ViewBuilder private var watch: some View {
        if let row = model.watchRow {
            SettingsRow(symbol: "applewatch", color: .green, title: "Apple Watch", value: "Paired")
            Text(row.spki.map { PaiDeviceKey.fingerprint(spki: $0) } ?? "not a P-256 key").font(.paiMonoSmall).foregroundStyle(.secondary)
        } else if model.phoneRow != nil {
            switch model.watch {
            case .available:
                // Its card is approved on this iPhone: only once this iPhone approves.
                Button { Task { await model.addWatch() } } label: {
                    SettingsRow(symbol: "applewatch", color: .green, title: "Add Apple Watch")
                }
                .disabled(model.busy || model.phoneRow?.pinned == false)
            case .notInstalled:
                SettingsRow(symbol: "applewatch", color: .green, title: "Apple Watch", value: "Install Paigram on the Watch")
            case .none:
                EmptyView()
            }
        }
    }

    @ViewBuilder private var unlock: some View {
        if let until = model.unlock?.untilDate, model.unlock?.unlocked == true {
            SettingsRow(symbol: "lock.open.fill", color: .orange, title: "Unlocked", value: "until \(until.formatted(date: .omitted, time: .shortened))")
            Button("Lock now") { Task { await model.lock() } }.disabled(model.busy)
        } else if model.phoneRow != nil {
            Menu {
                ForEach(Self.windows, id: \.1) { window in
                    Button(window.0) { Task { await model.unlock(minutes: window.1) } }
                }
            } label: {
                SettingsRow(symbol: "lock.fill", color: .orange, title: "Unlock")
            }
            .disabled(model.busy)
        }
    }
}

// MARK: The card's screen

/// A card's screen (`PaiApprove.approve`), presented over whatever opened it, titled as the box words the card
/// (`PaiChangeFormat.title`, else "Approve"): the card fetched and checked, what its record says (escaped; a long value
/// behind "more", never cut; a grant's task quoted apart from its lines, a line to look at twice flagged), who asked it
/// (the record's agent), what its kind brought (the script with pai's reviewer's verdict, the iPhones a device-pins card
/// lets approve, each new one's fingerprint to compare, the datovka files in QuickLook), and one explicit Approve that
/// taps, asks Face ID and signs.
@available(iOS 16.0, *)
final class PaiChangeController: UIHostingController<PaiChangeView> {
    private let model: PaiChangeModel
    private var done: ((Bool) -> Void)?

    @MainActor
    init(hash: String, done: @escaping (Bool) -> Void) {
        let model = PaiChangeModel(hash: hash)
        self.model = model
        self.done = done
        super.init(rootView: PaiChangeView(model: model))
        model.close = { [weak self] in self?.dismiss(animated: true) }
        modalPresentationStyle = .pageSheet
    }

    @MainActor required dynamic init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Presents this screen over the topmost controller; when it cannot be shown the flow hears false at once.
    func show() {
        if !PaiModal.present(self) { finish() }
    }

    /// On view: its card's push shows no banner from now on.
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        PaiApprove.opened(model.hash)
    }

    /// However it closed (a button, a swipe): the flow hears whether he approved.
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed || presentingViewController == nil else { return }
        finish()
    }

    /// Tells the flow whether he approved, once.
    private func finish() {
        guard let done else { return }
        self.done = nil
        PaiApprove.closed(model.hash)
        done(model.approved)
    }
}

@available(iOS 16.0, *)
@MainActor
final class PaiChangeModel: ObservableObject {
    let hash: String
    @Published private(set) var review: PaiReview?
    @Published private(set) var signing = false
    @Published private(set) var approved = false
    @Published private(set) var error: String?
    var close: () -> Void = {}

    /// How long "Approved" shows before the screen closes.
    private static let linger: Duration = .milliseconds(700)

    init(hash: String) {
        self.hash = hash
    }

    var canApprove: Bool { review != nil && !signing && !approved }

    var title: String {
        review.flatMap { PaiChangeFormat.title(kind: $0.kind, record: $0.record) } ?? "Approve"
    }

    func load() async {
        do {
            review = try await PaiApprove.review(hash)
        } catch {
            self.error = PaiApprove.words(error)
        }
    }

    func approve() async {
        guard let review, canApprove else { return }
        signing = true
        error = nil
        defer { signing = false }
        do {
            try await PaiApprove.sign(review)
            approved = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            try await Task.sleep(for: Self.linger)
            close()
        } catch {
            self.error = PaiApprove.words(error)
        }
    }
}

@available(iOS 16.0, *)
struct PaiChangeView: View {
    @ObservedObject var model: PaiChangeModel

    var body: some View {
        NavigationStack {
            List {
                if let review = model.review {
                    content(review)
                } else if model.error == nil {
                    ProgressView().frame(maxWidth: .infinity)
                }
                if let error = model.error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(model.approved ? "Done" : "Cancel") { model.close() } }
            }
            .safeAreaInset(edge: .bottom) { if model.review != nil { approveButton } }
        }
        .task { await model.load() }
    }

    @ViewBuilder private func content(_ review: PaiReview) -> some View {
        Section {
            if let quote = review.binding.quote {
                PaiMoreText(text: quote)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) { Capsule().fill(Color.secondary.opacity(0.45)).frame(width: 3) }
                    .accessibilityLabel("The task: \(quote)")
            } else {
                Text(review.binding.headline).font(.headline).fixedSize(horizontal: false, vertical: true)
            }
            if let agent = review.record["agent"] { line("Asked by", PaiChangeFormat.text(agent)) }
            if let expires = review.change.expires {
                line("Open until", Date(timeIntervalSince1970: expires / 1000).formatted(date: .abbreviated, time: .shortened))
            }
        } footer: {
            Text("Every line here comes from the card's record, which this iPhone checked against the card.")
        }
        Section("What it does") {
            ForEach(Array(review.binding.lines.enumerated()), id: \.offset) { _, entry in line(entry.label, entry.value, flagged: entry.flagged) }
        }
        extra(review.extra)
    }

    @ViewBuilder private func extra(_ extra: PaiReview.Extra) -> some View {
        switch extra {
        case .none:
            EmptyView()
        case let .script(lines, vet):
            Section("The script") {
                ScrollView([.vertical, .horizontal]) {
                    Text(lines.joined(separator: "\n")).font(.paiMonoSmall).textSelection(.enabled).fixedSize()
                }
                .frame(maxHeight: 320)
            }
            if let vet {
                Section("pai's reviewer says") {
                    line("Verdict", vet.verdict)
                    line("What", vet.what)
                    line("Risk", vet.risk)
                }
            }
        case let .pins(pins):
            Section {
                ForEach(pins) { pin in
                    line(pin.thisIPhone ? "This iPhone" : pin.approves ? "Your other iPhone" : "New iPhone", pin.fingerprint)
                }
            } header: {
                Text("iPhones that approve")
            } footer: {
                if !pins.contains(where: \.thisIPhone) {
                    Text("This iPhone is not in the list: once approved, this iPhone approves nothing.").foregroundStyle(.red)
                } else if pins.contains(where: { !$0.thisIPhone && !$0.approves }) {
                    Text("Approve only if the new iPhone shows the same digits in Paigram › Settings › pai.")
                }
            }
        case let .files(files):
            Section("Files") {
                ForEach(files) { file in
                    Button { PaiModal.present(PaiFilePreview(url: file.url)) } label: {
                        Label(PaiChangeFormat.escaped(file.name), systemImage: "doc.text.magnifyingglass")
                    }
                }
            }
        }
    }

    private func line(_ label: String, _ value: String, flagged: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if flagged { Image(systemName: "exclamationmark.triangle.fill") }
                Text(label)
            }
            .font(.caption).foregroundStyle(flagged ? Color.orange : .secondary)
            PaiMoreText(text: value)
        }
    }

    private var approveButton: some View {
        Button { Task { await model.approve() } } label: {
            HStack(spacing: 8) {
                if model.signing { ProgressView().tint(.white) } else { Image(systemName: model.approved ? "checkmark" : "faceid") }
                Text(model.approved ? "Approved" : "Approve").fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
        }
        .buttonStyle(.borderedProminent)
        .tint(model.approved ? .green : .accentColor)
        .disabled(!model.canApprove)
        .padding(.horizontal, 16).padding(.bottom, 8)
        .background(.bar)
    }
}

/// A value of the card's screen: whole when short, else its start with "more" (and "less" back), never a silent cut.
@available(iOS 16.0, *)
private struct PaiMoreText: View {
    let text: String
    @State private var expanded = false

    private static let limit = 280

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(expanded || text.count <= Self.limit ? text : String(text.prefix(Self.limit)) + "…")
                .font(.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if text.count > Self.limit {
                Button(expanded ? "less" : "more") { expanded.toggle() }.font(.caption.weight(.semibold)).buttonStyle(.borderless)
            }
        }
    }
}

/// One datovka file in QuickLook.
private final class PaiFilePreview: QLPreviewController, QLPreviewControllerDataSource {
    private let url: URL

    init(url: URL) {
        self.url = url
        super.init(nibName: nil, bundle: nil)
        dataSource = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
}
