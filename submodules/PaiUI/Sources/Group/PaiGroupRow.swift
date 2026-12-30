import SwiftUI

/// One row of the group chat, by what it is: an event as a service pill, his message on the right, an agent's on the
/// left with its face beside the last of a run, as words (its name in its hue inside the first bubble, `PaiAgentColor`)
/// or, under its name, an ask, a run, a draft or a call's card.
@available(iOS 16.0, *)
struct PaiGroupRow: View {
    let row: PaiLogMessage
    let place: PaiGroupItems.Place
    @ObservedObject var store: PaiStore
    @ObservedObject var chat: PaiGroupStore
    let flashed: Bool
    let reply: () -> Void
    let openProfile: (String) -> Void

    static let face: CGFloat = 34
    @Environment(\.paiLook) private var look

    var body: some View {
        let plain = isPlainMessage
        Group {
            if plain {
                let groupSender = row.from != "user" && !isDirect
                PaiTextMessage(text: row.body, incoming: row.from != "user", sender: groupSender ? name : nil,
                               date: row.date, place: place, reply: reply)
                    .overlay(alignment: .bottomLeading) {
                        if groupSender && place.last { faceButton.padding(.leading, 4) }
                    }
                    .padding(.horizontal, -9)
            } else if PaiGroupItems.isEvent(row) {
                PaiGroupEventLine(row: row)
            } else if row.from == "user" {
                PaiGroupMyBubble(row: row, place: place, store: store, reply: reply)
            } else if isDirect {
                content.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, -7).padding(.trailing, 48)
            } else {
                agentRow
            }
        }
        .padding(.top, !plain && place.first ? 6 : 0)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.accentColor.opacity(flashed ? 0.18 : 0))
                .padding(.horizontal, -6)
        )
    }

    // A plain text exchange uses Telegram's own layout. Keep the markdown,
    // reply, media and interactive card views whenever the row needs any of them.
    private var isPlainMessage: Bool {
        guard row.kind == "chat", !row.body.isEmpty, !PaiGroupItems.isEvent(row),
              chat.leads[row.id] == nil, row.meta.event == nil, row.meta.askId == nil,
              row.meta.draftId == nil, row.meta.run == nil, row.meta.quote == nil,
              row.meta.route?.session == nil, row.meta.reached?.all.isEmpty != false,
              row.meta.files?.isEmpty != false, row.meta.images?.isEmpty != false,
              row.meta.artifacts?.isEmpty != false, row.blockPictures.isEmpty else { return false }
        return PaiTextMessage.isPlain(row.body)
    }

    private var isDirect: Bool { chat.filters == [row.from] }

    private var agent: PaiAgent? { store.agent(row.from) ?? row.meta.agent.flatMap(store.agent) }

    private var name: String {
        if let agent { return agent.name }
        if row.from.hasPrefix("routine:") { return "Routine" }
        if row.from.hasPrefix("watcher:") { return String(row.from.dropFirst("watcher:".count)).capitalized }
        return row.from
    }

    private var faceButton: some View {
        Button { if let agent { openProfile(agent.slug) } } label: {
            AgentFace(who: agent.map(AgentFace.Who.of) ?? .init(slug: row.from, name: name, avatar: nil), size: Self.face)
                .frame(width: 40, height: 44, alignment: .bottom).contentShape(Rectangle())
        }
        .buttonStyle(PaiPressStyle())
        .accessibilityLabel("Open \(name) profile")
        .disabled(agent == nil)
    }

    /// Reserve the same avatar column throughout a run, including rows without the face.
    private var agentRow: some View {
        HStack(alignment: .bottom, spacing: 3) {
            if place.last {
                faceButton
            } else {
                Color.clear.frame(width: 40, height: 1)
            }
            content
            Spacer(minLength: 36)
        }
    }

    private func agentCard<Body: View>(@ViewBuilder body: () -> Body) -> some View {
        PaiBubble(incoming: true, place: place) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    if !isDirect {
                        Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(PaiAgentColor.name(row.from))
                    }
                    Spacer(minLength: 4)
                    PaiBubbleTime(date: row.date, color: look.incoming.secondary)
                }
                body()
            }
            .foregroundStyle(look.incoming.text)
            .tint(look.incoming.link)
        }.frame(maxWidth: 380, alignment: .leading)
    }

    @ViewBuilder private var content: some View {
        if let card = PaiAsk.Card(row) {
            agentCard { PaiGroupAskCard(row: row, card: card, answer: chat.answer(ask: card.askId)) }
        } else if let run = row.meta.run {
            let card = PaiGroupRunCard(row: row, run: run, owner: run.owner == row.from ? nil : store.agent(run.owner)?.name ?? run.owner)
            if run.compactBrowser {
                card.padding(.vertical, 2)
            } else {
                agentCard { card }
            }
        } else if let draft = row.meta.draftId {
            agentCard { PaiGroupDraftCard(row: row, draftId: draft, store: store) }
        } else if row.meta.event == "call.ended" {
            agentCard { PaiCallEndedCard(row: row, slug: row.meta.agent ?? row.from) }
        } else {
            PaiGroupAgentBubble(row: row, name: isDirect ? nil : name, lead: chat.leads[row.id], place: place, reply: reply)
        }
    }
}
