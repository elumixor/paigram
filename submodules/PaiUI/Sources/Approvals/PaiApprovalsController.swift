import AccountContext
import Combine
import Display
import Foundation
import ItemListUI
import SwiftSignalKit
import TelegramPresentationData
import UIKit

/// The Approvals screen on Telegram's item list: a section per card waiting on his approval, soonest to lapse first.
/// Its header says the kind and whose it is; its row the question and its state (until when, Approved, Denied,
/// Expired), a tap opening the card's screen; then the page's picture when the step has one, and Approve and Deny
/// while it waits. Before the first list a spinner, empty a line saying so, with the box out of reach the cached list
/// under a line with Retry. The title counts what waits.
@available(iOS 16.0, *)
@MainActor
final class PaiApprovalsScreen {
    /// The screen on view, so a link refocuses it instead of pushing another.
    static weak var current: PaiApprovalsScreen?

    let model: PaiApprovalsModel
    private(set) weak var controller: ItemListController?
    private let context: AccountContext
    private let changed = ValuePromise<Int>(0, ignoreRepeated: false)
    private var version = 0
    private var subscription: AnyCancellable?

    init(context: AccountContext, model: PaiApprovalsModel) {
        self.context = context
        self.model = model
        // objectWillChange fires before the change: the rows are read on the next turn of the main queue.
        subscription = model.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.version += 1
                self.changed.set(self.version)
            }
    }

    func makeController() -> ItemListController {
        let arguments = PaiListArguments(tap: { [weak self] key in
            MainActor.assumeIsolated { self?.tap(key) }
        })
        let signal = combineLatest(context.sharedContext.presentationData, changed.get())
        |> deliverOnMainQueue
        |> map { [self] presentationData, _ in
            MainActor.assumeIsolated { self.state(presentationData, arguments) }
        }
        let controller = ItemListController(context: context, state: signal)
        controller.didAppear = { [weak self] first in
            MainActor.assumeIsolated {
                guard let self else { return }
                Self.current = self
                if first { Task { await self.model.start() } }
            }
        }
        self.controller = controller
        Self.current = self
        return controller
    }

    private func state(_ presentationData: PresentationData, _ arguments: PaiListArguments) -> (ItemListControllerState, (ItemListNodeState, PaiListArguments)) {
        let items = model.items
        let waiting = model.waitingCount
        let title: ItemListControllerTitle = items?.isEmpty == false ? .textWithSubtitle("Approvals", waiting > 0 ? "\(waiting) waiting" : "none waiting") : .text("Approvals")
        let empty: ItemListControllerEmptyStateItem?
        if items == nil {
            empty = ItemListLoadingIndicatorEmptyStateItem(theme: presentationData.theme)
        } else if items?.isEmpty == true, model.offlineSince == nil {
            empty = ItemListTextEmptyStateItem(text: "Nothing waits on you.")
        } else {
            empty = nil
        }
        // A link's card is scrolled to once it is listed.
        var visible: String?
        if let focus = model.focus, let item = items?.first(where: { $0.hash == focus }) {
            visible = "open:\(item.id)"
            DispatchQueue.main.async { [model] in if model.focus == focus { model.focus = nil } }
        }
        return paiListState(presentationData, title: title, rows: rows(items ?? []), arguments: arguments, emptyState: empty, visible: visible)
    }

    // MARK: Rows

    private func rows(_ items: [PaiApproval]) -> PaiListRows {
        var rows = PaiListRows()
        if let since = model.offlineSince {
            rows.section()
            rows.button("Retry", key: "retry")
            rows.footer("The box is out of reach. This list is from \(since.formatted(date: .omitted, time: .shortened)).")
        }
        for item in items {
            let outcome = model.outcomes[item.id]
            let open = outcome == nil && item.waits && (item.change.expires ?? .infinity) > model.now.timeIntervalSince1970 * 1000
            let busy = model.busy[item.id]
            rows.section("\(Self.kindLabel(item.kind)) · \(Self.owner(item))")
            rows.row(item.change.question(headline: item.step.title), [item.run.subtitle?.paiNonEmpty, stateText(item, outcome: outcome, open: open)].compactMap { $0 }.joined(separator: " · "), style: .bold, below: true, key: open ? "open:\(item.id)" : nil)
            if item.step.image != nil {
                rows.row("Page", key: "page:\(item.id)")
            }
            if open {
                rows.button(busy == .approve ? "Approving…" : "Approve", busy == nil ? .generic : .disabled, key: "approve:\(item.id)")
                rows.button(busy == .deny ? "Denying…" : "Deny", busy == nil ? .destructive : .disabled, key: "deny:\(item.id)")
            }
            rows.footer(model.errors[item.id])
        }
        return rows
    }

    private func stateText(_ item: PaiApproval, outcome: PaiApprovalsModel.Outcome?, open: Bool) -> String {
        switch outcome {
        case .approved?: return "Approved"
        case .denied?: return "Denied"
        case nil:
            guard open, let expires = item.change.expires else { return open ? "Waiting" : "Expired" }
            return "until \(Date(timeIntervalSince1970: expires / 1000).formatted(date: .omitted, time: .shortened))"
        }
    }

    private static func kindLabel(_ kind: PaiApproval.Kind) -> String {
        switch kind {
        case .grant: return "Browser task"
        case .root: return "Root script"
        case .datovka: return "Data box"
        case .change: return "Change"
        }
    }

    private static func owner(_ item: PaiApproval) -> String {
        PaiChat.agent(item.run.owner)?.name ?? item.run.owner.capitalized
    }

    // MARK: Actions

    private func tap(_ key: String) {
        if key == "retry" {
            model.reload()
            return
        }
        guard let colon = key.firstIndex(of: ":") else { return }
        let id = String(key[key.index(after: colon)...])
        guard let item = model.items?.first(where: { $0.id == id }) else { return }
        switch key[..<colon] {
        case "open", "approve": model.approve(item)
        case "deny": model.deny(item)
        case "page": if let path = item.step.image { PaiPageViewer.open(path: path, title: item.run.goal) }
        default: break
        }
    }
}

/// A step's picture of the page, full screen: pai's copy with this phone's sign-in (a fixture's drawn page in the
/// simulator); pinch to zoom, tap to close.
@available(iOS 16.0, *)
private final class PaiPageViewer: UIViewController, UIScrollViewDelegate {
    private let path: String
    private let scroll = UIScrollView()
    private let imageView = UIImageView()
    private static let cache = NSCache<NSString, UIImage>()

    @MainActor static func open(path: String, title: String) {
        let viewer = PaiPageViewer(path: path)
        viewer.title = title
        viewer.modalPresentationStyle = .fullScreen
        PaiModal.present(viewer)
    }

    private init(path: String) {
        self.path = path
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        scroll.frame = view.bounds
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scroll.delegate = self
        scroll.maximumZoomScale = 4
        imageView.frame = scroll.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        imageView.contentMode = .scaleAspectFit
        scroll.addSubview(imageView)
        view.addSubview(scroll)
        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(close)))
        load()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    @objc private func close() {
        dismiss(animated: true)
    }

    private func load() {
        if path == PaiApprovalsFixture.page {
            imageView.image = PaiApprovalsFixture.pageImage
            return
        }
        if let image = Self.cache.object(forKey: path as NSString) {
            imageView.image = image
            return
        }
        let path = self.path
        Task { @MainActor [weak self] in
            guard let data = try? await PaiHost.store.client.data(path), let image = UIImage(data: data) else { return }
            Self.cache.setObject(image, forKey: path as NSString)
            self?.imageView.image = image
        }
    }
}
