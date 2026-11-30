import SwiftUI

/// An event (an agent made or closed, a routine fired, an item came in) as one quiet centred line with its icon:
/// the headline when the box wrote one, else the row's first line.
@available(iOS 16.0, *)
struct PaiGroupEventLine: View {
    let row: PaiLogMessage

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: PaiEventIcon.symbol(event: row.meta.event, icon: row.meta.icon)).font(.caption2.weight(.semibold))
            Text(row.meta.headline?.paiNonEmpty ?? row.firstLine).font(.caption).lineLimit(2).multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(Color(.tertiarySystemFill).opacity(0.7), in: Capsule())
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }
}

/// Back-to-back events as one line: the shared words with how many times ("Fresh session ×6"), else how many there
/// are, with the faces of the agents they are about; a tap lays them out.
@available(iOS 16.0, *)
struct PaiGroupEventRun: View {
    let rows: [PaiLogMessage]
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var label: String {
        let texts = Set(rows.map { $0.meta.headline?.paiNonEmpty ?? $0.firstLine })
        if texts.count == 1, let text = texts.first { return "\(text) ×\(rows.count)" }
        return "\(rows.count) updates"
    }

    private var agents: [PaiAgent] {
        var slugs: [String] = []
        for row in rows {
            let slug = row.meta.agent ?? row.from
            if !slugs.contains(slug) { slugs.append(slug) }
        }
        return slugs.compactMap(PaiChat.agent).prefix(3).map { $0 }
    }

    var body: some View {
        VStack(spacing: 4) {
            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8)) { open.toggle() }
            } label: {
                HStack(spacing: 6) {
                    PaiFaceStack(agents: agents, size: 18)
                    Text(label).font(.caption).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(open ? 180 : 0))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Color(.tertiarySystemFill).opacity(0.7), in: Capsule())
            }
            .buttonStyle(PaiPressStyle())
            if open {
                ForEach(rows, id: \.id) { PaiGroupEventLine(row: $0) }
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }
}
