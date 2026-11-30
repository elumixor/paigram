import SwiftUI

/// The Claude limit that runs out first (the session window, or a weekly one further along) as a ring with its
/// percentage, the time to its reset under it; warm colours only when high, "—" when the plan could not be read.
@available(iOS 16.0, *)
struct PaiUsageRing: View {
    let usage: PaiUsage?

    var body: some View {
        let window = usage?.limiting
        let percent = max(0, min(100, window?.percent ?? 0))
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.18), lineWidth: 3)
            if window != nil {
                Circle()
                    .trim(from: 0, to: percent / 100)
                    .stroke(Self.color(percent), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.5), value: percent)
            }
            VStack(spacing: -1) {
                Text(window.map { _ in "\(Int(percent.rounded()))%" } ?? (usage == nil ? "" : "—"))
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                if let reset = window?.resetsIn {
                    Text(reset).font(.system(size: 7, weight: .medium).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 36, height: 36)
        .padding(4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(window.map { "\($0.name) \(Int($0.percent.rounded())) percent" } ?? "Limits unknown")
    }

    static func color(_ percent: Double) -> Color {
        percent >= 95 ? .red : percent >= 80 ? .orange : .accentColor
    }
}

/// Every limit with its bar and reset, and what the sessions cost: what a tap on the ring shows.
@available(iOS 16.0, *)
struct PaiUsageSheet: View {
    let usage: PaiUsage?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Limits").font(.headline)
            if let usage, !usage.windows.isEmpty {
                ForEach(usage.windows) { UsageRow(window: $0) }
            } else {
                Text("The plan could not be read.").font(.footnote).foregroundStyle(.secondary)
            }
            if let line = usage?.holdLine {
                Text(line).font(.footnote).foregroundStyle(.secondary)
            }
            if let cost = usage?.costUsd {
                Text(String(format: "Sessions cost $%.2f", cost)).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .frame(minWidth: 260)
        .fixedSize(horizontal: false, vertical: true)
        .modifier(PaiPopoverOnPhone())
    }
}

/// A popover stays one on the phone, sized to what it holds, where iOS would make it a sheet.
@available(iOS 16.0, *)
private struct PaiPopoverOnPhone: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.presentationCompactAdaptation(.popover)
        } else {
            content
        }
    }
}
