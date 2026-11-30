import SwiftUI

/// A speech bubble: round, with a tighter corner on the side of its author at the end of a run.
@available(iOS 16.0, *)
struct PaiBubbleShape: Shape {
    let mine: Bool
    let tail: Bool

    func path(in rect: CGRect) -> Path {
        let big = min(18, rect.height / 2, rect.width / 2)
        let small = tail ? min(5, big) : big
        let bottomLeft = mine ? big : small
        let bottomRight = mine ? small : big
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + big, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - big, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY + big), radius: big)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - bottomRight))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX - bottomRight, y: rect.maxY), radius: bottomRight)
        path.addLine(to: CGPoint(x: rect.minX + bottomLeft, y: rect.maxY))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY - bottomLeft), radius: bottomLeft)
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + big))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.minX + big, y: rect.minY), radius: big)
        path.closeSubpath()
        return path
    }
}

/// An agent's words on a bubble tinted by its hue (`PaiAgentColor`): the work its turn did before them folded into one
/// line on top (`PaiTurnLead`), markdown with record pills as links, then the pages and blocks the message delivered.
@available(iOS 16.0, *)
struct PaiGroupAgentBubble: View {
    let row: PaiLogMessage
    let lead: [PaiToolSummary.Tool]?
    let tail: Bool
    let reply: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !row.body.isEmpty || lead != nil {
                VStack(alignment: .leading, spacing: 6) {
                    if let lead { PaiTurnLead(tools: lead) }
                    if !row.body.isEmpty { MarkdownView(text: row.body) }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(PaiAgentColor.bubble(row.from), in: PaiBubbleShape(mine: false, tail: tail))
                .contentShape(.contextMenuPreview, PaiBubbleShape(mine: false, tail: tail))
                .contextMenu { PaiBubbleMenu(text: row.body, reply: reply) }
            }
            ForEach(row.meta.artifacts?.filter(\.isDrawable).prefix(PaiArtifact.maxPerMessage).map { $0 } ?? [], id: \.file) { artifact in
                PaiGroupArtifact(artifact: artifact)
            }
            if !row.blockPictures.isEmpty {
                PaiGroupBlocks(paths: row.blockPictures)
            }
        }
    }
}

/// His message on the right, his face beside the last of his run: what it answers, its pictures and files, his words
/// on the accent, and under it the 👀 chip of the other agents it reached and the pill of the dev session it went to.
@available(iOS 16.0, *)
struct PaiGroupMyBubble: View {
    let row: PaiLogMessage
    let last: Bool
    @ObservedObject var store: PaiStore
    let reply: () -> Void

    var body: some View {
        PaiMyLane(last: last) {
            if let quote = row.meta.quote {
                PaiQuoteLine(quote: quote)
            }
            if let images = row.meta.images, !images.isEmpty {
                PaiImageStrip(paths: images.map { "/attachments/\($0)" })
            }
            ForEach(row.meta.files ?? [], id: \.file) { PaiFileChip(name: $0.name) }
            if !row.body.isEmpty {
                PaiMyWords(text: row.body, tail: last)
                    .contentShape(.contextMenuPreview, PaiBubbleShape(mine: true, tail: last))
                    .contextMenu { PaiBubbleMenu(text: row.body, reply: reply) }
            }
            HStack(spacing: 6) {
                if let route = row.meta.route, route.session != nil {
                    PaiRoutePill(route: route, store: store)
                }
                if let reached = row.meta.reached, !reached.all.isEmpty {
                    PaiReachedChip(reached: reached, store: store)
                }
            }
        }
    }
}

/// His message before the box has it (`PaiOutbox`): faded while it goes, its pictures as their thumbnails; refused,
/// with the reason, Retry and Delete.
@available(iOS 16.0, *)
struct PaiGroupPendingBubble: View {
    let message: PaiOutbox.Message
    let last: Bool
    let outbox: PaiOutbox

    private var images: [UIImage] { message.uploads.compactMap(\.thumbnail) }

    var body: some View {
        PaiMyLane(last: last) {
            Group {
                if !images.isEmpty {
                    PaiImageStrip(images: images)
                }
                ForEach(Array(message.uploads.filter { $0.thumbnail == nil }.enumerated()), id: \.offset) { _, upload in PaiFileChip(name: upload.name) }
                if !message.text.isEmpty {
                    PaiMyWords(text: message.text, tail: last)
                }
            }
            .opacity(message.failed == nil ? 0.7 : 1)
            if let failed = message.failed {
                HStack(spacing: 10) {
                    Label(failed, systemImage: "exclamationmark.circle.fill").font(.caption).foregroundStyle(.red).lineLimit(2)
                    Button("Retry") { outbox.retry(message.id) }.font(.caption.weight(.semibold))
                    Button("Delete", role: .destructive) { outbox.discard(message.id) }.font(.caption)
                }
            } else {
                Image(systemName: "clock").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

/// His side of the chat: his things stacked on the right, his face beside the last of a run.
@available(iOS 16.0, *)
private struct PaiMyLane<Content: View>: View {
    let last: Bool
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Spacer(minLength: 48)
            VStack(alignment: .trailing, spacing: 4) { content }
            Group {
                if last { PaiMyFace(size: PaiGroupRow.face) } else { Color.clear }
            }
            .frame(width: PaiGroupRow.face, height: PaiGroupRow.face)
        }
    }
}

/// The message his answers, above his words: who wrote it and its first words.
@available(iOS 16.0, *)
private struct PaiQuoteLine: View {
    let quote: PaiLogMessage.Meta.Quote

    var body: some View {
        HStack(spacing: 8) {
            Capsule().fill(Color.accentColor).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(quote.from == "user" ? "You" : PaiChat.agent(quote.from)?.name ?? quote.from)
                    .font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                Text(quote.excerpt).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// A file he attached, by its name.
@available(iOS 16.0, *)
private struct PaiFileChip: View {
    let name: String

    var body: some View {
        Label(name, systemImage: "doc.fill").font(.footnote.weight(.medium))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color.accentColor.opacity(0.14), in: Capsule())
    }
}

/// His words in his bubble: white on the accent, darkening a little toward the corner (both ends opaque, so the
/// white keeps its contrast).
@available(iOS 16.0, *)
private struct PaiMyWords: View {
    let text: String
    let tail: Bool

    var body: some View {
        MarkdownText(text: text)
            .font(.callout)
            .foregroundStyle(.white)
            .tint(.white)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background {
                PaiBubbleShape(mine: true, tail: tail)
                    .fill(Color.accentColor)
                    .overlay(PaiBubbleShape(mine: true, tail: tail).fill(LinearGradient(colors: [.clear, .black.opacity(0.14)], startPoint: .topLeading, endPoint: .bottomTrailing)))
            }
    }
}

/// A bubble's long press: copy its words, or answer it.
@available(iOS 16.0, *)
private struct PaiBubbleMenu: View {
    let text: String
    let reply: () -> Void

    var body: some View {
        Button { UIPasteboard.general.string = text } label: { Label("Copy", systemImage: "doc.on.doc") }
        Button(action: reply) { Label("Reply", systemImage: "arrowshape.turn.up.left") }
    }
}
