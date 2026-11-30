import SwiftUI

/// What an agent's turn ran, a line per tool under the sentence that sums them ("Ran 3 commands, read a file").
@available(iOS 16.0, *)
struct PaiToolList: View {
    let tools: [PaiToolSummary.Tool]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(PaiToolSummary.line(tools)).font(.caption.weight(.semibold))
            ForEach(Array(tools.enumerated()), id: \.offset) { _, tool in
                Label(PaiToolSummary.title(tool), systemImage: PaiToolSummary.symbol(tool))
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

/// The work a turn did before its answer, folded into the top of the answer's bubble as one quiet line; a tap lays
/// the tools out.
@available(iOS 16.0, *)
struct PaiTurnLead: View {
    let tools: [PaiToolSummary.Tool]
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8)) { open.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "bolt.fill").font(.system(size: 9, weight: .bold))
                    Text(PaiToolSummary.line(tools)).font(.caption).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            if open {
                PaiToolList(tools: tools).transition(.opacity)
            }
        }
    }
}
