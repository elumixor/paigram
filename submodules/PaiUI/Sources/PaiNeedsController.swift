import AccountContext
import Display
import Foundation
import ItemListUI
import PresentationDataUtils
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import UIKit

/// The decisions the user's agents wait on, across all of them: one row per ask, a tap jumps to it in its chat.

private final class PaiNeedsArguments {
    let open: (PaiNeed) -> Void

    init(open: @escaping (PaiNeed) -> Void) {
        self.open = open
    }
}

private struct PaiNeedsEntry: ItemListNodeEntry {
    let index: Int
    let need: PaiNeed

    var section: ItemListSectionId { 0 }
    var stableId: String { need.id }

    static func <(lhs: PaiNeedsEntry, rhs: PaiNeedsEntry) -> Bool {
        return lhs.index < rhs.index
    }

    func item(presentationData: ItemListPresentationData, arguments: Any) -> ListViewItem {
        let arguments = arguments as! PaiNeedsArguments
        let agent = PaiChat.agent(need.agent)
        let need = self.need
        return ItemListDisclosureItem(presentationData: presentationData, systemStyle: .glass, icon: agent.map { PaiAgentList.portrait(agent: $0, size: 29.0) }, title: agent?.name ?? need.from, label: paiNeedExcerpt(need.question.paiPlain), labelStyle: .multilineDetailText, sectionId: self.section, style: .blocks, action: {
            arguments.open(need)
        })
    }
}

/// Questions arrive cut at a fixed length (often mid-word) or unbounded: show at most ~100 characters, ending on a word with an ellipsis.
private func paiNeedExcerpt(_ text: String) -> String {
    let flat = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    guard flat.count > 100 else { return flat }
    let head = String(flat.prefix(100))
    let cut = head.lastIndex(of: " ").map { String(head[..<$0]) } ?? head
    return cut.trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;-")) + "…"
}

public func paiNeedsController(context: AccountContext, navigationController: NavigationController) -> ViewController {
    let arguments = PaiNeedsArguments(open: { [weak navigationController] need in
        guard let navigationController else {
            return
        }
        openPaiNeed(need, context: context, navigationController: navigationController)
    })
    let signal = combineLatest(queue: .mainQueue(), context.sharedContext.presentationData, PaiChat.needsSignal)
    |> map { presentationData, needs -> (ItemListControllerState, (ItemListNodeState, Any)) in
        let title = needs.count == 1 ? "1 Decision" : "\(needs.count) Decisions"
        let controllerState = ItemListControllerState(presentationData: ItemListPresentationData(presentationData), title: .text(title), leftNavigationButton: nil, rightNavigationButton: nil, backNavigationButton: ItemListBackButton(title: presentationData.strings.Common_Back), animateChanges: false)
        let entries = needs.sorted { $0.createdAt > $1.createdAt }.enumerated().map { PaiNeedsEntry(index: $0.offset, need: $0.element) }
        let emptyState: ItemListControllerEmptyStateItem? = entries.isEmpty ? ItemListTextEmptyStateItem(text: "Nothing waits on you.") : nil
        let listState = ItemListNodeState(presentationData: ItemListPresentationData(presentationData), entries: entries, style: .blocks, emptyStateItem: emptyState, animateChanges: true)
        return (controllerState, (listState, arguments))
    }
    return ItemListController(context: context, state: signal)
}

/// Into the group chat, filtered to the asking agent, at the ask's card.
private func openPaiNeed(_ need: PaiNeed, context: AccountContext, navigationController: NavigationController) {
    guard #available(iOS 16.0, *) else {
        return
    }
    PaiGroupChat.open(context: context, navigationController: navigationController, agent: need.agent ?? PaiChat.rootSlug, ask: need.askId)
}
