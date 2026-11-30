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

/// An agent's words: markdown with record pills as links, then the pages and blocks the message delivered.
@available(iOS 16.0, *)
struct PaiGroupAgentBubble: View {
    let row: PaiLogMessage
    let tail: Bool
    let reply: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !row.body.isEmpty {
                MarkdownView(text: row.body)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(Color(.secondarySystemBackground), in: PaiBubbleShape(mine: false, tail: tail))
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

/// His message on the right: its pictures and files, his words on the accent, and under it the 👀 chip of the other
/// agents it reached and the pill of the dev session it went to.
@available(iOS 16.0, *)
struct PaiGroupMyBubble: View {
    let row: PaiLogMessage
    @ObservedObject var store: PaiStore
    let reply: () -> Void

    var body: some View {
        HStack {
            Spacer(minLength: 56)
            VStack(alignment: .trailing, spacing: 4) {
                if let images = row.meta.images, !images.isEmpty {
                    PaiImageStrip(paths: images.map { "/attachments/\($0)" })
                }
                ForEach(row.meta.files ?? [], id: \.file) { file in
                    Label(file.name, systemImage: "doc.fill").font(.footnote.weight(.medium))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
                if !row.body.isEmpty {
                    PaiMyWords(text: row.body)
                        .contentShape(.contextMenuPreview, PaiBubbleShape(mine: true, tail: true))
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
}

/// His message before the box has it: faded while it goes; refused, with the reason, Retry and Delete.
@available(iOS 16.0, *)
struct PaiGroupPendingBubble: View {
    let message: PaiGroupStore.Pending
    @ObservedObject var chat: PaiGroupStore

    var body: some View {
        HStack {
            Spacer(minLength: 56)
            VStack(alignment: .trailing, spacing: 4) {
                if !message.images.isEmpty {
                    PaiImageStrip(images: message.images.compactMap(UIImage.init(data:)))
                }
                if !message.text.isEmpty {
                    PaiMyWords(text: message.text).opacity(message.failed == nil ? 0.7 : 1)
                }
                if let failed = message.failed {
                    HStack(spacing: 10) {
                        Label(failed, systemImage: "exclamationmark.circle.fill").font(.caption).foregroundStyle(.red).lineLimit(2)
                        Button("Retry") { chat.retry(message.id) }.font(.caption.weight(.semibold))
                        Button("Delete", role: .destructive) { chat.discard(message.id) }.font(.caption)
                    }
                } else {
                    Image(systemName: "clock").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// His words in his bubble: white on the accent.
@available(iOS 16.0, *)
private struct PaiMyWords: View {
    let text: String

    var body: some View {
        MarkdownText(text: text)
            .font(.callout)
            .foregroundStyle(.white)
            .tint(.white)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.82)], startPoint: .topLeading, endPoint: .bottomTrailing), in: PaiBubbleShape(mine: true, tail: true))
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
