import SwiftUI

/// One row of the group chat, by what it is: an event as a service pill, his message on the right, an agent's on the
/// left with its face beside the last of a run, as words (its name in its hue inside the first bubble, `PaiAgentColor`)
/// or, under its name, an ask, a connector card, a passkey change card, a draft or a call's card.
@available(iOS 16.0, *)
struct PaiGroupRow: View {
    let row: PaiLogMessage
    let place: PaiGroupItems.Place
    @ObservedObject var store: PaiStore
    @ObservedObject var chat: PaiGroupStore
    let flashed: Bool
    let reply: () -> Void
    let openProfile: (String) -> Void
    let openChange: (String) -> Void

    static let face: CGFloat = 34
    @Environment(\.paiLook) private var look

    var body: some View {
        Group {
            if PaiGroupItems.isEvent(row) {
                PaiGroupEventLine(row: row)
            } else if row.from == "user" {
                PaiGroupMyBubble(row: row, place: place, store: store, reply: reply)
            } else {
                agentRow
            }
        }
        .padding(.top, place.first ? 6 : 0)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.accentColor.opacity(flashed ? 0.18 : 0))
                .padding(.horizontal, -6)
        )
    }

    private var agent: PaiAgent? { store.agent(row.from) ?? row.meta.agent.flatMap(store.agent) }

    private var name: String {
        if let agent { return agent.name }
        if row.from.hasPrefix("routine:") { return "Routine" }
        if row.from.hasPrefix("watcher:") { return String(row.from.dropFirst("watcher:".count)).capitalized }
        return row.from
    }

    private var agentRow: some View {
        HStack(alignment: .bottom, spacing: 2) {
            Group {
                if place.last {
                    Button { if let agent { openProfile(agent.slug) } } label: {
                        AgentFace(who: agent.map(AgentFace.Who.of) ?? .init(slug: row.from, name: name, avatar: nil), size: Self.face)
                    }
                    .buttonStyle(PaiPressStyle())
                } else {
                    Color.clear
                }
            }
            .frame(width: Self.face, height: Self.face)
            VStack(alignment: .leading, spacing: 3) {
                if place.first, !PaiGroupItems.isWords(row) {
                    Text(name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(look.serviceText)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(look.serviceFill, in: Capsule())
                        .padding(.leading, 6)
                }
                content
            }
            Spacer(minLength: 36)
        }
    }

    @ViewBuilder private var content: some View {
        if let card = PaiAsk.Card(row) {
            PaiGroupAskCard(row: row, card: card, answer: chat.answer(ask: card.askId))
        } else if let view = row.meta.card?.view {
            PaiGroupConnectorCard(row: row, view: view)
        } else if let change = row.meta.change {
            PaiGroupChangeCard(row: row, change: change, review: openChange)
        } else if let draft = row.meta.draftId {
            PaiGroupDraftCard(row: row, draftId: draft, store: store)
        } else if row.meta.event == "call.ended" {
            PaiCallEndedCard(row: row, slug: row.meta.agent ?? row.from)
        } else {
            PaiGroupAgentBubble(row: row, name: name, lead: chat.leads[row.id], place: place, reply: reply)
        }
    }
}
