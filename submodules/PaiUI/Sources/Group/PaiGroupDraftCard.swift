import SwiftUI

/// A message an agent wrote for him to send, as a card: the channel's mark, the recipient, an email's subject, the
/// email thread it answers folded to a line per message, the words, Send and Discard. Sent or dropped (no longer in
/// `/drafts`), it folds to one line saying so.
@available(iOS 16.0, *)
struct PaiGroupDraftCard: View {
    let row: PaiLogMessage
    let draftId: Int
    @ObservedObject var store: PaiStore
    @State private var fold: PaiDraftCard.Fold
    @State private var working = false
    @State private var error: String?

    init(row: PaiLogMessage, draftId: Int, store: PaiStore) {
        self.row = row
        self.draftId = draftId
        self.store = store
        self._fold = State(initialValue: PaiDraftCard.fold(draftId))
    }

    private var live: PaiDraft? { store.drafts.first { $0.id == draftId } }

    var body: some View {
        if let draft = live {
            open(draft)
        } else {
            settled
        }
    }

    private var settled: some View {
        let channel = row.meta.draft?.channel ?? "draft"
        let status = row.meta.draft?.status ?? "settled"
        return Label {
            Text("\(status == "sent" ? "Sent" : status == "discarded" ? "Discarded" : status.capitalized) · \(row.meta.draft?.fields?.to ?? channel)")
                .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
        } icon: {
            Image(systemName: PaiDraftCard.symbol(channel: channel)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Color(.secondarySystemBackground), in: Capsule())
    }

    private func open(_ draft: PaiDraft) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: PaiDraftCard.symbol(channel: draft.channel))
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 28, height: 28).background(Color.accentColor, in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(draft.fields.to ?? draft.channel.capitalized).font(.subheadline.weight(.semibold)).lineLimit(1)
                    if let subject = draft.fields.subject?.paiNonEmpty {
                        Text(subject).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            thread(draft.threadMessages)
            if let body = draft.fields.body?.paiNonEmpty {
                Text(body).font(.callout).textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.tertiarySystemFill).opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            HStack {
                Button("Discard", role: .destructive) { resolve(send: false) }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule)
                Spacer()
                Button { resolve(send: true) } label: {
                    if working { ProgressView() } else { Label("Send", systemImage: "paperplane.fill").fontWeight(.semibold) }
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            }
            .disabled(working)
        }
        .padding(12)
        .frame(maxWidth: 340, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder private func thread(_ messages: [PaiDraft.ThreadMessage]) -> some View {
        if !messages.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                if let earlier = PaiDraftCard.earlierLabel(messages, fold: fold) {
                    Button(earlier) { toggle { PaiDraftCard.toggleEarlier(draftId) } }
                        .font(.caption.weight(.medium))
                }
                ForEach(Array(PaiDraftCard.shown(messages, fold: fold)), id: \.self) { index in
                    let message = messages[index]
                    Button { toggle { PaiDraftCard.toggle(message: index, of: draftId) } } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(PaiDraftCard.senderName(message.from)).font(.caption.weight(.semibold))
                                Spacer()
                                Text(PaiDraftCard.ago(message.at)).font(.caption2).foregroundStyle(.secondary)
                            }
                            Text(fold.open.contains(index) ? message.text : PaiDraftCard.gist(message.text))
                                .font(.caption).foregroundStyle(.secondary)
                                .lineLimit(fold.open.contains(index) ? nil : 1)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
            .background(Color(.tertiarySystemFill).opacity(0.4), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func toggle(_ change: () -> Void) {
        change()
        withAnimation(.easeInOut(duration: 0.2)) { fold = PaiDraftCard.fold(draftId) }
    }

    private func resolve(send: Bool) {
        working = true
        error = nil
        if send { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        Task { @MainActor in
            do {
                try await store.resolve(draft: draftId, send: send)
            } catch {
                self.error = error.localizedDescription
            }
            working = false
        }
    }
}
