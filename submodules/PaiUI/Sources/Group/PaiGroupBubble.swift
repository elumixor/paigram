import SwiftUI

/// Content on a Telegram bubble (`PaiChatLook.bubble`): the side's picture stretched behind it (a gradient fill
/// masked by it), the tail on the last of a run, padded so the words clear the tail.
@available(iOS 16.0, *)
struct PaiBubble<Content: View>: View {
    let incoming: Bool
    let place: PaiGroupItems.Place
    @ViewBuilder let content: Content
    @Environment(\.paiLook) private var look

    var body: some View {
        content
            .padding(.leading, incoming ? PaiBubbleInset.tailSide : PaiBubbleInset.bodySide)
            .padding(.trailing, incoming ? PaiBubbleInset.bodySide : PaiBubbleInset.tailSide)
            .padding(.vertical, PaiBubbleInset.vertical)
            .background(background)
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: look.mainRadius, style: .continuous))
    }

    @ViewBuilder private var background: some View {
        let fill = look.side(incoming: incoming).fill
        if fill.count > 1 {
            LinearGradient(colors: fill.map(Color.init), startPoint: .top, endPoint: .bottom)
                .mask(stretched(look.bubble(incoming: incoming, place: place, mask: true)))
        } else {
            stretched(look.bubble(incoming: incoming, place: place, mask: false))
        }
    }

    private func stretched(_ image: UIImage) -> some View {
        let caps = image.capInsets
        return Image(uiImage: image).resizable(capInsets: EdgeInsets(top: caps.top, leading: caps.left, bottom: caps.bottom, trailing: caps.right), resizingMode: .stretch)
    }
}

/// How far a bubble's words keep from its picture's edges: the body sits 2 points in, its tail side 6 more, and the
/// words keep 10 from the body (8 above and below).
private enum PaiBubbleInset {
    static let bodySide: CGFloat = 12
    static let tailSide: CGFloat = 18
    static let vertical: CGFloat = 8
}

/// When a message was said, in its bubble's corner.
@available(iOS 16.0, *)
struct PaiBubbleTime: View {
    let date: Date
    let color: Color

    var body: some View {
        Text(date, format: .dateTime.hour().minute()).font(.caption2.monospacedDigit()).foregroundStyle(color)
    }
}

/// An agent's words on its bubble: its name in its hue on the first of a run, the work its turn did before them folded
/// into one line (`PaiTurnLead`), markdown with record pills, the time; then the pages and blocks the message delivered.
@available(iOS 16.0, *)
struct PaiGroupAgentBubble: View {
    let row: PaiLogMessage
    let name: String
    let lead: [PaiToolSummary.Tool]?
    let place: PaiGroupItems.Place
    let reply: () -> Void
    @Environment(\.paiLook) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !row.body.isEmpty || lead != nil {
                words.modifier(PaiBubbleMenu(text: row.body, reply: reply, preview: words))
            }
            ForEach(row.meta.artifacts?.filter(\.isDrawable).prefix(PaiArtifact.maxPerMessage).map { $0 } ?? [], id: \.file) { artifact in
                PaiGroupArtifact(artifact: artifact)
            }
            if !row.blockPictures.isEmpty {
                PaiGroupBlocks(paths: row.blockPictures)
            }
        }
    }

    private var words: some View {
        PaiBubble(incoming: true, place: place) {
            VStack(alignment: .leading, spacing: 4) {
                if place.first {
                    Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(PaiAgentColor.name(row.from))
                }
                if let lead { PaiTurnLead(tools: lead) }
                if !row.body.isEmpty { MarkdownView(text: row.body) }
                PaiBubbleTime(date: row.date, color: look.incoming.secondary).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .foregroundStyle(look.incoming.text)
            .tint(look.incoming.link)
        }
    }
}

/// His message on the right: its pictures, then his bubble with what it answers, his files and words (a long press also
/// offers how it was classified, `PaiClassified`); under it where it was sent (`PaiDestinationLine`), the pill of the dev
/// session it went to and the 👀 chip of the agents that only keep it in mind.
@available(iOS 16.0, *)
struct PaiGroupMyBubble: View {
    let row: PaiLogMessage
    let place: PaiGroupItems.Place
    @ObservedObject var store: PaiStore
    let reply: () -> Void

    var body: some View {
        PaiMyLane {
            if let images = row.meta.images, !images.isEmpty {
                PaiImageStrip(paths: images.map { "/attachments/\($0)" })
            }
            if !row.body.isEmpty || row.meta.quote != nil || !(row.meta.files ?? []).isEmpty {
                words.modifier(PaiBubbleMenu(text: row.body, reply: reply, preview: words, classify: classify))
            }
            HStack(spacing: 6) {
                if let destination = row.destination {
                    PaiDestinationLine(destination: destination)
                }
                if let route = row.meta.route, route.session != nil {
                    PaiRoutePill(route: route, store: store)
                }
                if let reached = row.meta.reached, !reached.know.isEmpty {
                    PaiReachedChip(reached: reached, store: store)
                }
            }
        }
    }

    /// "How was it classified": his chat message once the box has it.
    private var classify: (() -> Void)? {
        guard row.kind == "chat", row.id > 0 else { return nil }
        let id = row.id
        return { PaiClassified.open(messageId: id) }
    }

    private var words: some View {
        PaiMyWords(text: row.body, quote: row.meta.quote, files: (row.meta.files ?? []).map(\.name), place: place) {
            PaiBubbleTime(date: row.date, color: $0)
        }
    }
}

/// His message before the box has it (`PaiOutbox`): faded while it goes, a clock in place of its time, its pictures as
/// their thumbnails; refused, with the reason, Retry and Delete.
@available(iOS 16.0, *)
struct PaiGroupPendingBubble: View {
    let message: PaiOutbox.Message
    let place: PaiGroupItems.Place
    let outbox: PaiOutbox
    @Environment(\.paiLook) private var look

    private var images: [UIImage] { message.uploads.compactMap(\.thumbnail) }

    var body: some View {
        PaiMyLane {
            Group {
                if !images.isEmpty {
                    PaiImageStrip(images: images)
                }
                PaiMyWords(text: message.text, quote: nil, files: message.uploads.filter { $0.thumbnail == nil }.map(\.name), place: place) {
                    Image(systemName: message.failed == nil ? "clock" : "exclamationmark.circle.fill").font(.caption2).foregroundStyle($0)
                }
            }
            .opacity(message.failed == nil ? 0.7 : 1)
            if let failed = message.failed {
                HStack(spacing: 10) {
                    Label(failed, systemImage: "exclamationmark.circle.fill").font(.caption).foregroundStyle(.red).lineLimit(2)
                    Button("Retry") { outbox.retry(message.id) }.font(.caption.weight(.semibold))
                    Button("Delete", role: .destructive) { outbox.discard(message.id) }.font(.caption)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(look.serviceFill, in: Capsule())
            }
        }
    }
}

/// His side of the chat: his things stacked on the right, as Telegram draws one's own messages (no face).
@available(iOS 16.0, *)
private struct PaiMyLane<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            Spacer(minLength: 56)
            VStack(alignment: .trailing, spacing: 4) { content }
        }
    }
}

/// His bubble: the message it answers, his files and his words with the time (or his message's state) beside a
/// one-line message and under a longer one.
@available(iOS 16.0, *)
private struct PaiMyWords<Status: View>: View {
    let text: String
    let quote: PaiLogMessage.Meta.Quote?
    let files: [String]
    let place: PaiGroupItems.Place
    @ViewBuilder let status: (Color) -> Status
    @Environment(\.paiLook) private var look

    var body: some View {
        let side = look.outgoing
        PaiBubble(incoming: false, place: place) {
            VStack(alignment: .leading, spacing: 5) {
                if let quote {
                    PaiQuote(name: quote.from == "user" ? "You" : PaiChat.agent(quote.from)?.name ?? quote.from, excerpt: quote.excerpt, color: side.accent)
                }
                ForEach(files, id: \.self) { name in
                    Label(name, systemImage: "doc.fill").font(.subheadline.weight(.medium)).foregroundStyle(side.text)
                }
                // The time beside a one-line message, under a longer one.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .lastTextBaseline, spacing: 8) { words(side); status(side.secondary) }
                    VStack(alignment: .trailing, spacing: 2) {
                        words(side).frame(maxWidth: .infinity, alignment: .leading)
                        status(side.secondary)
                    }
                }
            }
        }
    }

    private func words(_ side: PaiChatLook.Side) -> some View {
        PaiPillText.inline(text).font(.body).foregroundStyle(side.text).tint(side.link)
    }
}

/// The message a reply answers, at the top of its bubble as Telegram draws it: a bar and a wash of its author's colour,
/// the name, the first words.
@available(iOS 16.0, *)
struct PaiQuote: View {
    let name: String
    let excerpt: String
    let color: Color

    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(color).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(color)
                Text(excerpt).font(.subheadline).lineLimit(1)
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(color.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// A bubble's long press: copy its words, or answer it. The preview is the bubble drawn afresh at its size on screen:
/// the list is drawn upside down (`PaiGroupChatView`), and the system's own preview took the row's flip without the
/// list's, so it showed the bubble mirrored and folded it through zero height on the way back.
@available(iOS 16.0, *)
private struct PaiBubbleMenu<Preview: View>: ViewModifier {
    let text: String
    let reply: () -> Void
    let preview: Preview
    var classify: (() -> Void)? = nil
    @State private var size: CGSize = .zero
    @Environment(\.paiLook) private var look

    func body(content: Content) -> some View {
        content
            .background(GeometryReader { proxy in
                Color.clear
                    .onAppear { size = proxy.size }
                    .onChange(of: proxy.size) { size = $0 }
            })
            .contextMenu {
                Button { UIPasteboard.general.string = text } label: { Label("Copy", systemImage: "doc.on.doc") }
                Button(action: reply) { Label("Reply", systemImage: "arrowshape.turn.up.left") }
                if let classify {
                    Button(action: classify) { Label("How was it classified", systemImage: "questionmark.circle") }
                }
            } preview: {
                preview.frame(width: size.width, height: size.height).environment(\.paiLook, look)
            }
    }
}
