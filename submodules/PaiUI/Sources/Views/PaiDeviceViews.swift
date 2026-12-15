import Foundation
import PaiGlance
import QuickLook
import SwiftUI
import UIKit

// MARK: Settings › pai

/// Settings › pai's device rows (pai's docs/device-keys.md): this iPhone's key (Pair, or paired and whether the secrets
/// holder pins it, with the fingerprint this iPhone computes), the Apple Watch's (Add, or paired), the unlock window
/// (15 min, 1 h, 4 h: a card approved here at once) and Lock now, and while the kill switch holds everything, Resume.
@available(iOS 16.0, *)
@MainActor
final class PaiDeviceModel: ObservableObject {
    /// This iPhone's key (SPKI DER), nil when none is stored.
    @Published private(set) var spki: Data?
    @Published private(set) var keys: [PaiDeviceKeyRow] = []
    @Published private(set) var unlock: PaiUnlockState?
    @Published private(set) var frozen = false
    @Published private(set) var busy = false
    @Published var error: String?

    var phoneRow: PaiDeviceKeyRow? {
        spki.map(PaiDeviceKey.keyId).flatMap { id in keys.first { $0.id == id } }
    }

    var watchRow: PaiDeviceKeyRow? {
        phoneRow.flatMap { phone in keys.first { $0.kind == "watch" && $0.device == phone.device } }
    }

    func load() async {
        var failures: [Error] = []
        do { spki = try PaiDeviceKeyStore.phone.publicKey() } catch { failures.append(error) }
        do { keys = try await PaiApprove.keys() } catch { failures.append(error) }
        do { unlock = try await PaiApprove.unlockState() } catch { failures.append(error) }
        do { frozen = try await PaiApprove.pauseState().killswitch.paused } catch { failures.append(error) }
        error = failures.first.map(PaiApprove.words)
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
    @StateObject private var model = PaiDeviceModel()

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
            if let error = model.error {
                Text(error).foregroundStyle(.red)
            } else if model.phoneRow == nil {
                Text("Pairing signs you in again and makes this iPhone's key: it approves pai's cards with Face ID and never leaves the iPhone.")
            } else if model.phoneRow?.pinned == false {
                Text("This key signs once it is pinned: approve the pin card on a pinned iPhone, or do the rescue run.")
            }
        }
        .task { await model.load() }
    }

    @ViewBuilder private var phone: some View {
        if let row = model.phoneRow, let spki = model.spki {
            SettingsRow(symbol: "iphone", color: .blue, title: "This iPhone", value: row.pinned.map { $0 ? "Paired · pinned" : "Paired · not pinned" } ?? "Paired")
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
        } else if model.phoneRow != nil, PaiGlanceSync.shared.watchAvailable {
            Button { Task { await model.addWatch() } } label: {
                SettingsRow(symbol: "applewatch", color: .green, title: "Add Apple Watch")
            }
            .disabled(model.busy)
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

/// A card's screen (`PaiApprove.approve`), presented over whatever opened it: the card fetched and checked, what its
/// record says (escaped; a long value behind "more", never cut), what its kind brought (the screenshot, the script with
/// pai's reviewer's verdict, the keys a pin script pins, the datovka files in QuickLook), and an explicit Approve that
/// taps, asks Face ID and signs. A pin script's other iPhones each need his "it matches that iPhone" first.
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
    /// The other iPhones of a pin script he said match.
    @Published var matched: Set<String> = []
    var close: () -> Void = {}

    /// How long "Approved" shows before the screen closes.
    private static let linger: Duration = .milliseconds(700)

    init(hash: String) {
        self.hash = hash
    }

    var canApprove: Bool {
        guard let review, !signing, !approved else { return false }
        if case let .pins(pins) = review.extra { return pins.allSatisfy { $0.thisIPhone || matched.contains($0.id) } }
        return true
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
            .navigationTitle("Approve")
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
            Text(review.binding.headline).font(.headline).fixedSize(horizontal: false, vertical: true)
            if let agent = review.change.agent { line("Asked by", agent) }
            if let expires = review.change.expires {
                line("Open until", Date(timeIntervalSince1970: expires / 1000).formatted(date: .abbreviated, time: .shortened))
            }
        } footer: {
            Text("Every line here comes from the card's record, which this iPhone checked against the card.")
        }
        Section("What it does") {
            ForEach(Array(review.binding.lines.enumerated()), id: \.offset) { _, entry in line(entry.label, entry.value) }
        }
        extra(review.extra)
    }

    @ViewBuilder private func extra(_ extra: PaiReview.Extra) -> some View {
        switch extra {
        case .none:
            EmptyView()
        case let .screenshot(image):
            Section("The page") { Image(uiImage: image).resizable().scaledToFit() }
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
                    if pin.thisIPhone {
                        line("This iPhone", pin.fingerprint)
                    } else {
                        Toggle(isOn: matchBinding(pin.id)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Another iPhone \(pin.fingerprint)").font(.paiMonoSmall)
                                Text("It matches that iPhone").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text("Keys it pins")
            } footer: {
                if !pins.contains(where: \.thisIPhone) {
                    Text("This iPhone is not in the list: after it runs, this iPhone signs nothing.").foregroundStyle(.red)
                } else {
                    Text("Compare each other iPhone's fingerprint with Paigram › Settings › pai on it.")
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

    private func matchBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { model.matched.contains(id) }, set: { on in
            if on { model.matched.insert(id) } else { model.matched.remove(id) }
        })
    }

    private func line(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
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
