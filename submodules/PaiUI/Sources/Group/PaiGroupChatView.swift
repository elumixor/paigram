import SwiftUI

/// The group chat's screen, drawn over Telegram's wallpaper (`PaiGroupChatController`): the header, the filter chips,
/// the rows (bottom-anchored: the list is drawn upside down, so it opens at the newest and pages back as it scrolls up)
/// and the composer. Only what comes live pops in (a row the stream or his send brought, his message on its way, a
/// working line); pages, reloads and chip changes just appear. While the newest item is on screen, every change to the
/// rows marks the shown agents' chats read. A pai link tapped in it (a message, `?selected=`) opens here, in place.
@available(iOS 16.0, *)
struct PaiGroupChatView: View {
    @ObservedObject var store: PaiStore
    @ObservedObject var chat: PaiGroupStore
    @EnvironmentObject private var insets: PaiInsets
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let team: Bool
    let openProfile: (String) -> Void
    let openApprovals: () -> Void

    @State private var expanded = false
    private var showsFilters: Bool { team || expanded || chat.filters.count != 1 || chat.pendingOnly }

    @State private var replyTo: PaiLogMessage?
    /// The items on screen now: "to the latest" shows while the newest is not.
    @State private var onScreen: Set<String> = []
    @State private var flashed: Int?

    var body: some View {
        let items = PaiGroupItems.build(rows: chat.rows, pending: chat.pending, busy: chat.busy, newSince: chat.marksAtOpen)
        let atNewest = items.last.map { onScreen.contains($0.id) } ?? true
        VStack(spacing: 0) {
            PaiGroupHeader(store: store, chat: chat, showsFilters: showsFilters, expanded: $expanded, openProfile: openProfile, openApprovals: openApprovals)
            ScrollViewReader { proxy in
                ZStack(alignment: .bottomTrailing) {
                    list(items)
                        .overlay {
                            if chat.refreshing && items.isEmpty { PaiChatProgress() }
                        }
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
        .environment(\.openURL, OpenURLAction { url in
            guard let link = PaiLink(url) else { return .systemAction }
            chat.open(agents: link.agents, spot: link.spot)
            return .handled
        })
        .animation(motion, value: chat.arrived)
        .animation(motion, value: chat.pending)
        .animation(motion, value: chat.busy.map { $0.slug })
        .animation(motion, value: atNewest)
        .onChange(of: chat.rows.map(\.id)) { _ in
            if atNewest { chat.read() }
        }
        .onChange(of: atNewest) { now in
            if now { chat.read() }
        }
    }

    private var motion: Animation? {
        reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.86)
    }

    private func list(_ items: [PaiGroupItems.Item]) -> some View {
        ScrollView {
            LazyVStack(spacing: 3) {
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
                if !chat.refreshing, chat.rows.isEmpty, chat.pending.isEmpty {
                    PaiGroupEmpty(agents: store.agents, error: chat.error, pending: chat.pendingOnly).flipped()
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
        }
        .flipped()
        .chatScrollEdge(enabled: !showsFilters)
        .scrollDismissesKeyboard(.interactively)
    }

    /// The top of what is loaded: a spinner that pages back whenever the oldest row changes (a short page leaves it on
    /// screen), or Retry once a page failed.
    @ViewBuilder private var olderPage: some View {
        if chat.olderFailed {
            Button { Task { await chat.loadOlder() } } label: {
                PaiServicePill { Text("Couldn't load older messages · Retry") }
            }
            .buttonStyle(.plain)
        } else {
            PaiChatProgress().task(id: chat.rows.first?.id) { await chat.loadOlder() }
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
        case let .pending(message, place):
            PaiGroupPendingBubble(message: message, place: place, outbox: store.outbox)
        case let .working(slug, turn):
            PaiGroupWorkingLine(agent: store.agent(slug), slug: slug, turn: turn, openProfile: openProfile)
        }
    }

    /// What came live pops up from its own side (his row only fades in, taking the place of his message on its way);
    /// with less motion it only fades in. Everything else just appears.
    private func transition(for item: PaiGroupItems.Item) -> AnyTransition {
        guard item.isLive(arrived: chat.arrived) else { return .identity }
        guard !reduceMotion, !item.isMineRow else { return .opacity }
        let anchor: UnitPoint = item.isMine ? .bottomTrailing : .bottomLeading
        return .asymmetric(insertion: .scale(scale: 0.88, anchor: anchor).combined(with: .opacity), removal: .opacity)
    }

    private func newestButton(_ proxy: ScrollViewProxy, newest: String) -> some View {
        Button {
            withAnimation(motion) { proxy.scrollTo(newest, anchor: .bottom) }
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 40, height: 40)
                .paiGlass(in: Circle())
        }
        .buttonStyle(PaiPressStyle())
        .accessibilityLabel("Jump to latest message")
    }

    /// A push opened the chat onto a row: page back to it, scroll there and flash it.
    private func openOnFocus(_ proxy: ScrollViewProxy) async {
        guard let spot = chat.focus else { return }
        defer { chat.focused() }
        guard let id = await chat.reveal(where: spot.matches) else { return }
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
