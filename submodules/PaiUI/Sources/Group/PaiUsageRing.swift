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

/// One limit window: a ring for how much of it is used (like the menu bar app's quota rings), the name,
/// and when it resets.
@available(iOS 16.0, *)
struct UsageRow: View {
    let window: PaiUsageWindow

    private var resetDate: Date? { window.resetDate }

    private var resets: String? {
        guard let date = resetDate, date.timeIntervalSinceNow > 0 else { return nil }
        return "resets in \(paiDuration(date.timeIntervalSinceNow))"
    }

    /// How much of the window's own length is still left before it resets, for the ring's outer arc.
    private var timeRemainingFraction: Double? {
        guard let date = resetDate, window.length > 0 else { return nil }
        return min(max(date.timeIntervalSinceNow / window.length, 0), 1)
    }

    var body: some View {
        HStack(spacing: 12) {
            UsageRing(percent: window.percent, timeRemainingFraction: timeRemainingFraction)
            VStack(alignment: .leading, spacing: 2) {
                Text(window.name)
                if let resets { Text(resets).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
        }
        .padding(.vertical, 2)
    }
}

/// Two concentric arcs, the way the menu bar app draws a quota: the thin outer one counts down the
/// window's own time left, the thicker inner one is how much of it has been used.
@available(iOS 16.0, *)
private struct UsageRing: View {
    let percent: Double
    let timeRemainingFraction: Double?

    private var usedFraction: Double { min(max(percent, 0), 100) / 100 }
    private var color: Color { percent >= 90 ? .red : percent >= 70 ? .paiWaiting : .accentColor }

    var body: some View {
        ZStack {
            if let timeRemainingFraction {
                Circle().stroke(Color(.tertiarySystemFill), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: timeRemainingFraction)
                    .stroke(Color.secondary, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Circle().stroke(Color(.tertiarySystemFill), lineWidth: 5).padding(5)
            Circle()
                .trim(from: 0, to: usedFraction)
                .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(5)
            Text("\(Int(percent))%").font(.system(size: 11, weight: .semibold)).foregroundStyle(.primary)
        }
        .frame(width: 40, height: 40)
    }
}

/// "45m", "3h 12m", "2d 4h".
func paiDuration(_ seconds: Double) -> String {
    let s = Int(seconds)
    if s < 3600 { return "\(s / 60)m" }
    if s < 86400 { return "\(s / 3600)h \(s % 3600 / 60)m" }
    return "\(s / 86400)d \(s % 86400 / 3600)h"
}
