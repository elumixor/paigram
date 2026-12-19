import AsyncDisplayKit
import SwiftUI
import UIKit

/// Only the service-specific avatar or options button is hosted. Telegram owns the bar,
/// its back action, the title and their interactive transitions.
@available(iOS 16.0, *)
final class PaiChatAccessory: ASDisplayNode {
    private let host = UIHostingController(rootView: AnyView(EmptyView()))

    override init() {
        super.init()
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
    }

    override func calculateSizeThatFits(_ constrainedSize: CGSize) -> CGSize {
        CGSize(width: 44, height: 44)
    }

    override func layout() {
        super.layout()
        host.view.frame = bounds
    }

    func update(_ actions: AnyView, dark: Bool) {
        host.overrideUserInterfaceStyle = dark ? .dark : .light
        host.rootView = actions
    }
}

@available(iOS 16.0, *)
struct PaiChatNavigation<Actions: View>: UIViewRepresentable {
    @EnvironmentObject private var look: PaiChatLookHolder
    let title: String
    let subtitle: String
    var tap: (() -> Void)? = nil
    var options: (label: String, action: () -> Void)? = nil
    @ViewBuilder let actions: Actions

    func makeUIView(context: Context) -> UIView { UIView() }

    func updateUIView(_ uiView: UIView, context: Context) {
        look.controller?.updateHeader(title: title, subtitle: subtitle, tap: tap, options: options, actions: AnyView(actions))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context: Context) -> CGSize? { .zero }
}

@available(iOS 16.0, *)
extension View {
    /// Let history pass under Telegram's floating controls while keeping the composer clear.
    @ViewBuilder func chatScrollEdge(enabled: Bool = true) -> some View {
        if #available(iOS 17.0, *) {
            let barHeight: CGFloat = enabled ? 60 : 0
            scrollClipDisabled(enabled)
                .padding(.top, barHeight)
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black.opacity(0.08), .black.opacity(0.25), .black], startPoint: .top, endPoint: .bottom)
                            .frame(height: barHeight)
                        Color.black
                    }
                }
                .padding(.top, -barHeight)
        } else {
            self
        }
    }
}

/// Fast requests finish during navigation. Reserve the same space throughout a slower load.
@available(iOS 16.0, *)
struct PaiChatProgress: View {
    @State private var visible = false

    var body: some View {
        Color.clear.frame(width: 32, height: 32)
            .overlay {
                if visible {
                    ProgressView().accessibilityLabel("Loading messages")
                        .padding(6).background(.regularMaterial, in: Circle())
                }
            }
            .task {
                do { try await Task.sleep(nanoseconds: 300_000_000) } catch { return }
                visible = true
            }
    }
}
