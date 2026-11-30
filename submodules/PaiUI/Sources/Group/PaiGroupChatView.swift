import SwiftUI

/// The group chat's screen: the header, the filter chips, the rows (bottom-anchored: the list is drawn upside down,
/// so it opens at the newest and pages back as it scrolls up) and the composer. While the newest item is on screen,
/// every row that arrives marks the shown agents' chats read.
@available(iOS 16.0, *)
struct PaiGroupChatView: View {
    @ObservedObject var store: PaiStore
    @ObservedObject var chat: PaiGroupStore
    @EnvironmentObject private var insets: PaiInsets
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let back: () -> Void
    let openProfile: (String) -> Void

    @State private var replyTo: PaiLogMessage?
    /// The items on screen now: "to the latest" shows while the newest is not.
    @State private var onScreen: Set<String> = []
    @State private var flashed: Int?
    /// His read marks when the chat opened: the "New" line stays where it was while he reads on.
    @State private var newSince: [String: Double]?

    var body: some View {
        let items = PaiGroupItems.build(rows: chat.rows, pending: chat.pending, busy: chat.busy, newSince: newSince)
        let atNewest = items.last.map { onScreen.contains($0.id) } ?? true
        VStack(spacing: 0) {
            PaiGroupHeader(store: store, chat: chat, back: back, openProfile: openProfile)
            PaiGroupFilters(store: store, chat: chat)
            ScrollViewReader { proxy in
                ZStack(alignment: .bottomTrailing) {
                    list(items)
                    if let newest = items.last?.id, !atNewest {
                        newestButton(proxy, newest: newest).padding(14)
                            .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                    }
                }
                .task(id: chat.focus) { await openOnFocus(proxy) }
            }
            PaiGroupComposer(chat: chat, replyTo: $replyTo)
                .padding(.bottom, insets.bottom)
        }
        .ignoresSafeArea(.keyboard)
        .background(PaiGroupBackground())
        .animation(motion, value: chat.rows.map(\.id))
        .animation(motion, value: chat.pending)
        .animation(motion, value: chat.busy.map { $0.slug })
        .animation(motion, value: atNewest)
        .onChange(of: chat.marks) { marks in
            if newSince == nil, !marks.isEmpty { newSince = marks }
        }
        .onChange(of: chat.rows.last?.id) { _ in
            if atNewest { readNewest() }
        }
        .onChange(of: atNewest) { now in
            if now { readNewest() }
        }
    }

    private var motion: Animation? {
        reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.72)
    }

    private func readNewest() {
        if let newest = chat.rows.last { chat.read(upTo: newest) }
    }

    private func list(_ items: [PaiGroupItems.Item]) -> some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(items.reversed()) { item in
                    row(item)
                        .flipped()
                        .id(item.id)
                        .transition(transition(for: item))
                        .onAppear { onScreen.insert(item.id) }
                        .onDisappear { onScreen.remove(item.id) }
                }
                if chat.hasOlder, !chat.rows.isEmpty {
                    olderPage.padding(16).flipped()
                }
                if chat.rows.isEmpty, chat.pending.isEmpty {
                    PaiGroupEmpty(agents: store.agents, error: chat.error).flipped()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .flipped()
        .scrollDismissesKeyboard(.interactively)
    }

    /// The top of what is loaded: a spinner that pages back whenever the oldest row changes (a short page leaves it on
    /// screen), or Retry once a page failed.
    @ViewBuilder private var olderPage: some View {
        if chat.olderFailed {
            Button("Couldn't load older messages · Retry") { Task { await chat.loadOlder() } }
                .font(.footnote)
        } else {
            ProgressView().task(id: chat.rows.first?.id) { await chat.loadOlder() }
        }
    }

    @ViewBuilder private func row(_ item: PaiGroupItems.Item) -> some View {
        switch item {
        case let .day(date):
            PaiGroupDayLine(date: date)
        case .newLine:
            PaiGroupNewLine()
        case let .events(rows):
            PaiGroupEventRun(rows: rows)
        case let .row(row, place):
            PaiGroupRow(row: row, place: place, store: store, chat: chat, flashed: flashed == row.id, reply: { replyTo = row }, openProfile: openProfile)
        case let .pending(message, last):
            PaiGroupPendingBubble(message: message, last: last, chat: chat)
        case let .working(slug, turn):
            PaiGroupWorkingLine(agent: store.agent(slug), slug: slug, turn: turn, openProfile: openProfile)
        }
    }

    /// New bubbles pop up from their own side; with less motion they only fade in.
    private func transition(for item: PaiGroupItems.Item) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        let anchor: UnitPoint = item.isMine ? .bottomTrailing : .bottomLeading
        return .asymmetric(insertion: .scale(scale: 0.6, anchor: anchor).combined(with: .opacity), removal: .opacity)
    }

    private func newestButton(_ proxy: ScrollViewProxy, newest: String) -> some View {
        Button {
            withAnimation(motion) { proxy.scrollTo(newest, anchor: .bottom) }
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 40, height: 40)
                .background(.regularMaterial, in: Circle())
                .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
        }
        .buttonStyle(PaiPressStyle())
    }

    /// A push opened the chat onto a row: page back to it, scroll there and flash it.
    private func openOnFocus(_ proxy: ScrollViewProxy) async {
        guard let message = chat.focus else { return }
        defer { chat.focused() }
        guard let id = await chat.reveal(where: { $0.id == message }) else { return }
        withAnimation(motion) { proxy.scrollTo(PaiGroupItems.Item.rowId(id), anchor: .center) }
        flashed = id
        try? await Task.sleep(nanoseconds: 1_600_000_000)
        withAnimation(.easeOut(duration: 0.6)) { flashed = nil }
    }
}

@available(iOS 16.0, *)
private extension View {
    /// Upside down, for the bottom-anchored list: the list and each row turn, so the rows read the right way up.
    func flipped() -> some View {
        scaleEffect(x: 1, y: -1, anchor: .center)
    }
}
