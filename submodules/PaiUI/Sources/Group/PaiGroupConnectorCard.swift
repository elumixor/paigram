import SwiftUI

/// A connector's card (the dev connector's build card and its kin): its title, then each row with its state, words,
/// progress and buttons, then the card's own buttons. A press runs the row at once ("Starting…", `PaiPressed`) and
/// the connector's redraw comes as `message.updated`; a closed card folds to its title and closure.
@available(iOS 16.0, *)
struct PaiGroupConnectorCard: View {
    let row: PaiLogMessage
    let view: PaiCardView
    @State private var pressed = 0
    @State private var error: String?
    @Environment(\.openURL) private var openURL

    var body: some View {
        let _ = pressed
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: PaiCardView.symbol(view.icon) ?? "square.stack.3d.up.fill")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.accentColor)
                    .frame(width: 28, height: 28).background(Color.accentColor.opacity(0.14), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(view.title).font(.subheadline.weight(.semibold))
                    if let closure = PaiCardView.closure(view.state, by: view.supersededBy) {
                        Text(closure).font(.caption).foregroundStyle(.secondary)
                    } else if let subtitle = view.subtitle?.paiNonEmpty {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if !view.isClosed {
                ForEach(view.rows.map { PaiPressed.shown($0, card: row.id) }, id: \.id) { cardRow in
                    rowView(cardRow)
                }
                if !view.buttons.isEmpty {
                    buttons(view.buttons, row: nil, state: nil)
                }
                if let error {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: 340, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onReceive(NotificationCenter.default.publisher(for: PaiPressed.changed)) { _ in pressed += 1 }
    }

    private func rowView(_ cardRow: PaiCardView.Row) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                stateIcon(cardRow.state)
                Text(cardRow.title).font(.footnote.weight(.semibold)).lineLimit(2)
                Spacer(minLength: 4)
                if let label = PaiCardView.closure(cardRow.state, by: cardRow.supersededBy) ?? PaiCardView.label(cardRow.state) {
                    Text(label).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                }
            }
            if let message = cardRow.message?.paiNonEmpty {
                Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(4)
            }
            if let progress = cardRow.progress, cardRow.state == "running" {
                ProgressView(value: max(0, min(1, progress))).tint(.accentColor)
            }
            if !cardRow.isClosed, !cardRow.buttons.isEmpty {
                buttons(cardRow.buttons, row: cardRow.id, state: cardRow.state)
            }
        }
        .padding(10)
        .background(Color(.tertiarySystemFill).opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func buttons(_ list: [PaiCardView.Button], row rowId: String?, state: String?) -> some View {
        PaiFlowLayout(spacing: 6) {
            ForEach(list, id: \.id) { button in
                Button {
                    press(button, row: rowId, state: state)
                } label: {
                    Label(button.label, systemImage: PaiCardView.symbol(button.icon) ?? (button.url != nil ? "arrow.up.right.square" : "circle.fill"))
                        .labelStyle(PaiCardButtonLabel(icon: button.icon != nil || button.url != nil))
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(button.primary ? Color.accentColor : Color(.tertiarySystemFill), in: Capsule())
                        .foregroundStyle(button.primary ? Color.white : Color.primary)
                }
                .buttonStyle(PaiPressStyle())
            }
        }
    }

    @ViewBuilder private func stateIcon(_ state: String?) -> some View {
        switch state {
        case "running", "pending":
            ProgressView().controlSize(.mini)
        case "succeeded":
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.caption)
        case "failed", "interrupted":
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red).font(.caption)
        default:
            Image(systemName: "circle").foregroundStyle(.secondary).font(.caption)
        }
    }

    private func press(_ button: PaiCardView.Button, row rowId: String?, state: String?) {
        if let link = button.url, let url = URL(string: link) {
            openURL(url)
            return
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        error = nil
        if let rowId { PaiPressed.press(card: row.id, row: rowId, was: state) }
        let card = row.id
        Task { @MainActor in
            do {
                try await PaiHost.store.client.press(card: card, button: button.id, row: rowId)
            } catch {
                if let rowId { PaiPressed.release(card: card, row: rowId) }
                self.error = error.localizedDescription
            }
        }
    }
}

/// A card button shows its icon only when the connector gave it one.
@available(iOS 16.0, *)
private struct PaiCardButtonLabel: LabelStyle {
    let icon: Bool

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            if icon { configuration.icon }
            configuration.title
        }
    }
}
