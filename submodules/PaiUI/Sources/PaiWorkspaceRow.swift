import Display
import SwiftUI
import TelegramPresentationData
import UIKit

/// A display-only summary. Selection still belongs to the service that supplied it.
public struct PaiRowSummary: Equatable {
    public let key: String
    public let title: String
    public let preview: String
    public var milliseconds: Double?
    public var count = 0
    public var failed = false
}

/// ChatListUI supplies its own item node without introducing a reverse dependency.
public protocol PaiRowRendering: UIView {
    func update(summary: PaiRowSummary, highlighted: Bool, presentation: PresentationData)
}

final class WorkspaceStyle: ObservableObject {
    @Published var data: PresentationData
    var makeRow: (() -> (any PaiRowRendering)?)?
    var makeLoadingList: (() -> UIView?)?

    init(_ data: PresentationData) {
        self.data = data
    }
}

@available(iOS 16.0, *)
struct WorkspaceLoadingList: UIViewRepresentable {
    @EnvironmentObject private var style: WorkspaceStyle

    func makeUIView(context: Context) -> UIView {
        style.makeLoadingList?() ?? UIView()
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        uiView.setNeedsLayout()
    }
}

@available(iOS 16.0, *)
private struct NativeSummary: UIViewRepresentable {
    @EnvironmentObject var style: WorkspaceStyle
    @Environment(\.isEnabled) var enabled
    let summary: PaiRowSummary
    let highlighted: Bool

    func makeUIView(context: Context) -> UIView {
        let view = style.makeRow?() ?? UIView()
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        (view as? any PaiRowRendering)?.update(summary: summary, highlighted: enabled && highlighted, presentation: style.data)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return uiView.sizeThatFits(CGSize(width: width, height: 100))
    }
}

@available(iOS 16.0, *)
private struct SummaryButtonStyle: ButtonStyle {
    let summary: PaiRowSummary

    func makeBody(configuration: Configuration) -> some View {
        NativeSummary(summary: summary, highlighted: configuration.isPressed)
            .overlay(alignment: .leading) { configuration.label.padding(.leading, 16).accessibilityHidden(true) }
            .contentShape(Rectangle())
    }
}

@available(iOS 16.0, *)
struct WorkspaceRow<Portrait: View>: View {
    @EnvironmentObject private var style: WorkspaceStyle
    let summary: PaiRowSummary
    var countLabel = "unread"
    let action: () -> Void
    @ViewBuilder let portrait: (CGFloat) -> Portrait

    var body: some View {
        Button(action: action) {
            portrait(min(60, floor(style.data.listsFontSize.baseDisplaySize * 60 / 17)))
        }
        .buttonStyle(SummaryButtonStyle(summary: summary))
        .accessibilityLabel(Text(verbatim: [summary.title, summary.preview].joined(separator: ", ")))
        .accessibilityValue(summary.count > 0 ? "\(summary.count) \(countLabel)" : "")
    }
}

@available(iOS 16.0, *)
extension View {
    func workspaceCell() -> some View {
        listRowInsets(EdgeInsets()).listRowSeparator(.hidden).listRowBackground(Color.clear)
    }

    func workspaceList(_ style: WorkspaceStyle) -> some View {
        listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color(uiColor: style.data.theme.chatList.backgroundColor))
            .scrollDismissesKeyboard(.interactively)
    }
}
