import SwiftUI

/// An agent's question as a card: the question (or each of several, with its header), its options as chips or, when
/// they carry details, as rows with a picture, a line and a page; a typed answer where it takes words; one Send. The
/// card settles at once (`PaiSettled`) and comes back if the box refuses. Its state comes from the row and the box:
/// withdrawn (`meta.withdrawn`), answered (his answer's own row, `answer`), snoozed (`meta.snoozedUntil`), open while
/// `/needs` lists it, closed once a list from the box does not; nothing is claimed before this phone has seen one.
@available(iOS 16.0, *)
struct PaiGroupAskCard: View {
    let row: PaiLogMessage
    let card: PaiAsk.Card
    let answer: String?
    @State private var draft: PaiAsk.Draft
    @State private var needs = PaiChat.needs
    @State private var needsKnown = PaiChat.needsKnown
    @Environment(\.openURL) private var openURL

    init(row: PaiLogMessage, card: PaiAsk.Card, answer: String?) {
        self.row = row
        self.card = card
        self.answer = answer
        self._draft = State(initialValue: PaiAsk.draft(card.askId))
    }

    private enum Status {
        case open, unknown, closed
        case answered(String)
        case snoozed(Date)
        case withdrawn(String)
    }

    private var status: Status {
        if let withdrawn = row.meta.withdrawn { return .withdrawn(withdrawn) }
        if let answer = answer ?? (draft.sent ? draft.text(card) : nil) { return .answered(answer) }
        if let until = row.meta.snoozedUntil.map({ Date(timeIntervalSince1970: $0 / 1000) }), until > Date() { return .snoozed(until) }
        guard needsKnown else { return .unknown }
        return needs.contains { $0.askId == card.askId } ? .open : .closed
    }

    private var isOpen: Bool {
        if case .open = status { return true }
        return false
    }

    private var head: (symbol: String, color: Color, text: String) {
        switch status {
        case .open: return ("hand.raised.fill", .paiWaiting, "Waiting on you")
        case .unknown: return ("questionmark.bubble", .secondary, "Question")
        case .closed: return ("checkmark.circle", .secondary, "Closed")
        case .answered: return ("checkmark.circle.fill", .green, "Answered")
        case let .snoozed(until): return ("alarm", .secondary, "Snoozed until \(until.formatted(.dateTime.weekday(.abbreviated).hour().minute()))")
        case let .withdrawn(why): return ("arrow.uturn.backward.circle", .secondary, why)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: head.symbol).foregroundStyle(head.color)
                Text(head.text).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(2)
                if row.meta.priority == "urgent" {
                    Text("Urgent").font(.caption2.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2).background(Color.red, in: Capsule())
                }
            }
            MarkdownView(text: row.body)
            if isOpen {
                ForEach(Array(card.questions.enumerated()), id: \.offset) { index, question in
                    questionView(question, index)
                }
                footer
            } else if case let .answered(answer) = status {
                Text(answer).font(.callout.weight(.medium))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Color.green.opacity(0.14), in: Capsule())
            }
        }
        .padding(12)
        .frame(maxWidth: 340, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(isOpen ? Color.paiWaiting.opacity(0.5) : .clear, lineWidth: 1))
        .onReceive(NotificationCenter.default.publisher(for: PaiChat.needsChanged)) { _ in
            needs = PaiChat.needs
            needsKnown = PaiChat.needsKnown
        }
        .onChange(of: draft.picked) { _ in keep() }
        .onChange(of: draft.typed) { _ in keep() }
    }

    @ViewBuilder private func questionView(_ question: PaiCardQuestion, _ index: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let header = question.header?.paiNonEmpty {
                Text(header.uppercased()).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
            }
            if !question.question.isEmpty {
                Text(question.question).font(.subheadline.weight(.semibold))
            }
            if let details = PaiOptionDetail.aligned(question.details, count: question.options.count) {
                ForEach(Array(question.options.enumerated()), id: \.offset) { option, label in
                    detailRow(label, details[option], picked: picked(index, option)) { pick(index, option, multi: question.multiSelect) }
                }
            } else {
                PaiFlowLayout(spacing: 6) {
                    ForEach(Array(question.options.enumerated()), id: \.offset) { option, label in
                        chip(label, picked: picked(index, option)) { pick(index, option, multi: question.multiSelect) }
                    }
                }
            }
            if question.freeText || question.options.isEmpty {
                TextField("Your answer", text: Binding(get: { draft.typed[index] ?? "" }, set: { draft.typed[index] = $0 }), axis: .vertical)
                    .lineLimit(1 ... 4)
                    .font(.callout)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private var footer: some View {
        HStack {
            if let error = draft.error {
                Text(error).font(.caption).foregroundStyle(.red).lineLimit(2)
            }
            Spacer()
            Button(action: send) {
                if draft.sending { ProgressView() } else { Text("Send").fontWeight(.semibold) }
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .disabled(draft.sending || draft.text(card) == nil || (card.isMulti && draft.answered(card) == 0))
        }
    }

    private func chip(_ label: String, picked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.footnote.weight(.medium)).multilineTextAlignment(.leading)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(picked ? Color.accentColor : Color(.tertiarySystemFill), in: Capsule())
                .foregroundStyle(picked ? Color.white : Color.primary)
        }
        .buttonStyle(PaiPressStyle())
    }

    private func detailRow(_ label: String, _ detail: PaiOptionDetail?, picked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let image = detail?.image, let url = URL(string: image) {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color(.tertiarySystemFill) }
                        .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(.footnote.weight(.semibold))
                    if let subtitle = detail?.subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    if let domain = detail?.domain, let page = detail?.url.flatMap(URL.init(string:)) {
                        Button(domain) { openURL(page) }.font(.caption2).buttonStyle(.borderless)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: picked ? "checkmark.circle.fill" : "circle").foregroundStyle(picked ? Color.accentColor : Color.secondary)
            }
            .padding(8)
            .background(Color(.tertiarySystemFill).opacity(picked ? 1 : 0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PaiPressStyle())
    }

    private func picked(_ question: Int, _ option: Int) -> Bool {
        draft.picked[question]?.contains(option) ?? false
    }

    private func pick(_ question: Int, _ option: Int, multi: Bool) {
        UISelectionFeedbackGenerator().selectionChanged()
        var picks = draft.picked[question] ?? []
        if multi {
            if picks.contains(option) { picks.remove(option) } else { picks.insert(option) }
        } else {
            picks = picks == [option] ? [] : [option]
        }
        draft.picked[question] = picks
        // One question, one pick, no words to add: the pick is the answer.
        if !card.isMulti, !multi, card.questions.first.map({ !$0.freeText }) == true, !picks.isEmpty { send() }
    }

    private func keep() {
        let current = draft
        PaiAsk.updateDraft(card.askId) { $0 = current }
    }

    private func send() {
        guard let text = draft.text(card), !draft.sending else { return }
        draft.sending = true
        draft.sent = true
        draft.error = nil
        let key = "ask:\(card.askId)"
        PaiSettled.add(key)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        Task { @MainActor in
            do {
                try await PaiHost.store.client.answer(ask: card.askId, text: text)
            } catch {
                PaiHost.store.unsettle(key)
                draft.sent = false
                draft.error = error.localizedDescription
            }
            draft.sending = false
            keep()
        }
    }
}
