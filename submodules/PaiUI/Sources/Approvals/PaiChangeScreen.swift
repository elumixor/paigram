import AccountContext
import Display
import Foundation
import ItemListUI
import PaiGlance
import PresentationDataUtils
import QuickLook
import SwiftSignalKit
import TelegramPresentationData
import UIKit

/// A card's screen (`PaiApprove.approve`): Telegram's item list, pushed as a sheet over this account's screens, titled as
/// the box words the card (`PaiChangeFormat.title`, else "Approve"). The card is fetched and checked first; then its
/// headline (a grant's task, quoted whole) with one meta line (who asked, until when), the lines its record says
/// (escaped, never cut, a line to look at twice marked ⚠), what its kind brought (the script with pai's reviewer's
/// verdict, the devices a device-pins card lets approve with each one's fingerprint, the datovka files in QuickLook),
/// and Approve (the tap, Face ID, the signature) and Deny. A refusal is an alert; the card stays.
@available(iOS 16.0, *)
@MainActor
final class PaiChangeScreen {
    private enum Busy {
        case approve
        case deny
    }

    private struct State {
        var review: PaiReview?
        /// Who asked and until when, as one line.
        var meta = ""
        var loadError: String?
        var busy: Busy?
        var approved = false
    }

    let hash: String
    private let context: AccountContext
    private let statePromise = Promise<State>(State())
    private var state = State() {
        didSet { statePromise.set(.single(state)) }
    }
    private weak var controller: ItemListController?
    private var done: ((PaiApprove.Outcome) -> Void)?
    private var signing: Task<Void, Never>?
    private var outcome: PaiApprove.Outcome = .closed

    /// How long "Approved" shows before the screen closes.
    private static let linger: Duration = .milliseconds(600)

    private init(hash: String, context: AccountContext, done: @escaping (PaiApprove.Outcome) -> Void) {
        self.hash = hash
        self.context = context
        self.done = done
    }

    /// Pushes card `hash`'s screen as a sheet; `done` hears how it ended, once.
    static func show(hash: String, context: AccountContext, navigationController: NavigationController, done: @escaping (PaiApprove.Outcome) -> Void) {
        let screen = PaiChangeScreen(hash: hash, context: context, done: done)
        let controller = screen.makeController()
        controller.navigationPresentation = .modal
        navigationController.pushViewController(controller)
        Task { await screen.load() }
    }

    private func makeController() -> ItemListController {
        let arguments = PaiListArguments(tap: { [weak self] key in
            MainActor.assumeIsolated { self?.tap(key) }
        })
        let cancel = ItemListNavigationButton(content: .text("Close"), style: .regular, enabled: true, action: { [weak self] in
            MainActor.assumeIsolated { self?.close() }
        })
        let hash = self.hash
        // The screen lives as long as its controller's state signal: the signal holds it, and its end finishes it.
        let signal = combineLatest(context.sharedContext.presentationData, statePromise.get())
        |> deliverOnMainQueue
        |> map { presentationData, state in
            let title = state.review.flatMap { PaiChangeFormat.title(kind: $0.kind, record: $0.record) } ?? "Approve"
            let empty: ItemListControllerEmptyStateItem?
            if state.review != nil {
                empty = nil
            } else if let error = state.loadError {
                empty = ItemListTextEmptyStateItem(text: error)
            } else {
                empty = ItemListLoadingIndicatorEmptyStateItem(theme: presentationData.theme)
            }
            return paiListState(presentationData, title: .text(title), rows: Self.rows(state), arguments: arguments, left: cancel, emptyState: empty)
        }
        |> afterDisposed { [self] in
            Queue.mainQueue().async { MainActor.assumeIsolated { self.finish() } }
        }
        let controller = ItemListController(context: context, state: signal)
        controller.didAppear = { _ in
            MainActor.assumeIsolated { PaiApprove.opened(hash) }
        }
        // However it closed (a button, a swipe down): off the navigation stack, the flow hears how it ended.
        controller.didDisappear = { [weak self, weak controller] _ in
            MainActor.assumeIsolated {
                let stacked = (controller?.navigationController as? NavigationController)?.viewControllers.contains { $0 === controller } ?? false
                if !stacked { self?.finish() }
            }
        }
        self.controller = controller
        return controller
    }

    // MARK: Rows

    private nonisolated static func rows(_ state: State) -> PaiListRows {
        var rows = PaiListRows()
        guard let review = state.review else { return rows }
        rows.section()
        rows.row(review.binding.quote ?? review.binding.headline, state.meta, style: .bold, below: true)
        if !review.binding.lines.isEmpty {
            rows.section()
            for entry in review.binding.lines {
                line(&rows, entry.flagged ? "⚠ \(entry.label)" : entry.label, entry.value)
            }
        }
        extra(&rows, review.extra)
        rows.section()
        let busy = state.busy != nil || state.approved
        rows.button(state.approved ? "Approved" : state.busy == .approve ? "Approving…" : "Approve", busy ? .disabled : .generic, key: "approve")
        rows.button(state.busy == .deny ? "Denying…" : "Deny", busy ? .disabled : .destructive, key: "deny")
        return rows
    }

    /// A label and its value: the value on the right when short, else under the label.
    private nonisolated static func line(_ rows: inout PaiListRows, _ label: String, _ value: String) {
        rows.row(label, value, below: value.count > 24)
    }

    private nonisolated static func extra(_ rows: inout PaiListRows, _ extra: PaiReview.Extra) {
        switch extra {
        case .none:
            break
        case let .script(lines, vet):
            rows.section("Script")
            rows.row(lines.joined(separator: "\n"), style: .mono)
            if let vet {
                rows.section("pai's reviewer")
                line(&rows, "Verdict", vet.verdict)
                line(&rows, "What", vet.what)
                line(&rows, "Risk", vet.risk)
            }
        case let .pins(pins):
            rows.section("Devices that approve")
            for pin in pins {
                rows.row(pinLabel(pin), [pin.kind == .watch ? nil : pin.name.map(PaiChangeFormat.escaped), pin.fingerprint].compactMap { $0 }.joined(separator: "\n"), below: true)
            }
            if !pins.contains(where: \.thisIPhone) {
                rows.footer("This iPhone is not in the list: after this, it approves nothing.")
            } else if pins.contains(where: { !$0.thisIPhone && !$0.approves }) {
                rows.footer("Approve only if the new device shows the same digits.")
            }
        case let .files(files):
            rows.section("Files")
            for (index, file) in files.enumerated() {
                rows.row(PaiChangeFormat.escaped(file.name), key: "file:\(index)")
            }
        }
    }

    nonisolated static func pinLabel(_ pin: PaiReview.Pin) -> String {
        if pin.thisIPhone { return "This iPhone" }
        let kind = pin.kind.name
        return pin.approves ? kind : "New \(kind)"
    }

    // MARK: Actions

    private func load() async {
        do {
            let review = try await PaiApprove.review(hash)
            let agent = review.record["agent"]?.string
            let who = PaiChat.agent(agent)?.name ?? agent.map(PaiChangeFormat.escaped)
            let until = review.change.expires.map { Date(timeIntervalSince1970: $0 / 1000) }.map(Self.until)
            state.meta = [who, until].compactMap { $0 }.joined(separator: " · ")
            state.review = review
        } catch {
            state.loadError = PaiApprove.words(error)
        }
    }

    private nonisolated static func until(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDateInToday(date) ? "until \(time)" : "until \(date.formatted(.dateTime.day().month(.abbreviated))) \(time)"
    }

    private func tap(_ key: String) {
        switch key {
        case "approve": approve()
        case "deny": deny()
        default:
            guard key.hasPrefix("file:"), let index = Int(key.dropFirst("file:".count)),
                  case let .files(files)? = state.review?.extra, files.indices.contains(index) else { return }
            PaiModal.present(PaiFilePreview(url: files[index].url))
        }
    }

    private func approve() {
        guard let review = state.review, state.busy == nil, !state.approved else { return }
        state.busy = .approve
        signing = Task {
            defer { signing = nil }
            do {
                try await PaiApprove.sign(review)
                guard !Task.isCancelled else { return }
                state.busy = nil
                state.approved = true
                outcome = .approved
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                try? await Task.sleep(for: Self.linger)
                close()
            } catch {
                guard !Task.isCancelled else { return }
                state.busy = nil
                refused(error)
            }
        }
    }

    private func deny() {
        guard state.busy == nil, !state.approved else { return }
        state.busy = .deny
        Task {
            do {
                try await PaiApprove.deny(hash)
                outcome = .denied
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                close()
            } catch {
                state.busy = nil
                refused(error)
            }
        }
    }

    /// Why the box or this iPhone refused, in an alert; a cancelled Face ID needs none.
    private func refused(_ error: Error) {
        if error is CancellationError || (error as? PaiDeviceKeyStore.KeyError) == .cancelled { return }
        controller?.present(textAlertController(context: context, title: nil, text: PaiApprove.words(error), actions: [TextAlertAction(type: .defaultAction, title: "OK", action: {})]), in: .window(.root))
    }

    private func close() {
        controller?.dismiss()
        finish()
    }

    /// Tells the flow how it ended, once.
    private func finish() {
        guard let done else { return }
        signing?.cancel()
        self.done = nil
        PaiApprove.closed(hash)
        done(outcome)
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
