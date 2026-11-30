import SwiftUI

/// A day's start in the chat: "Today", "Yesterday", else the date.
@available(iOS 16.0, *)
struct PaiGroupDayLine: View {
    let date: Date

    private var label: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    var body: some View {
        Text(label)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(.thinMaterial, in: Capsule())
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
    }
}

/// Where what he has not read begins.
@available(iOS 16.0, *)
struct PaiGroupNewLine: View {
    var body: some View {
        HStack(spacing: 8) {
            Rectangle().fill(Color.accentColor.opacity(0.4)).frame(height: 1)
            Text("New").font(.caption2.weight(.bold)).foregroundStyle(Color.accentColor)
            Rectangle().fill(Color.accentColor.opacity(0.4)).frame(height: 1)
        }
        .padding(.vertical, 6)
    }
}

/// The chat's backdrop: the plain background with a faint wash of the accent from the top.
@available(iOS 16.0, *)
struct PaiGroupBackground: View {
    var body: some View {
        LinearGradient(colors: [Color.accentColor.opacity(0.07), Color(.systemBackground)], startPoint: .top, endPoint: .center)
            .background(Color(.systemBackground))
            .ignoresSafeArea()
    }
}

/// A chat with nothing in it yet: the agents' faces and a nudge, or why the rows could not load.
@available(iOS 16.0, *)
struct PaiGroupEmpty: View {
    let agents: [PaiAgent]
    let error: String?

    var body: some View {
        VStack(spacing: 12) {
            PaiFaceStack(agents: Array(agents.filter { !$0.isClosed }.prefix(3)), size: 64)
            Text(error == nil ? "Say hi to your agents" : "Could not load the chat").font(.headline)
            Text(error ?? "Whatever you write here goes to the agents it concerns.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(.vertical, 60)
        .frame(maxWidth: .infinity)
    }
}

/// A press that squeezes a little and springs back.
@available(iOS 16.0, *)
struct PaiPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.92 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Chips that wrap onto the next line when a row is full.
@available(iOS 16.0, *)
struct PaiFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
            if x > 0, x + size.width > width {
                y += line + spacing
                x = 0
                line = 0
            }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, width), height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += line + spacing
                x = bounds.minX
                line = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}
