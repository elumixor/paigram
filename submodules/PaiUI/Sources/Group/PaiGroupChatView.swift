import SwiftUI

/// The group chat's screen: the header, the filter chips, the rows (bottom-anchored: the list is drawn upside down,
/// so it opens at the newest and pages back as it scrolls up) and the composer.
@available(iOS 16.0, *)
struct PaiGroupChatView: View {
    @ObservedObject var store: PaiStore
    @StateObject private var chat: PaiGroupStore
    @EnvironmentObject private var insets: PaiInsets
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let focus: PaiGroupFocus?
    let back: () -> Void
    let openProfile: (String) -> Void

    @State private var replyTo: PaiLogMessage?
    /// The newest item while it is on screen: "to the latest" shows when it is not.
    @State private var newestOnScreen: String?
    @State private var flashed: Int?
    /// His read marks when the chat opened: the "New" line stays where it was while he reads on.
    @State private var newSince: [String: Double]?

    init(store: PaiStore, agent: String?, focus: PaiGroupFocus?, back: @escaping () -> Void, openProfile: @escaping (String) -> Void) {
        self.store = store
        self._chat = StateObject(wrappedValue: PaiGroupStore(store: store, agent: agent))
        self.focus = focus
        self.back = back
        self.openProfile = openProfile
    }

    var body: some View {
        let items = PaiGroupItems.build(rows: chat.rows, pending: chat.pending, working: chat.working, agents: store.agents, newSince: newSince)
        VStack(spacing: 0) {
            PaiGroupHeader(store: store, chat: chat, back: back, openProfile: openProfile)
            PaiGroupFilters(store: store, chat: chat)
            ScrollViewReader { proxy in
                ZStack(alignment: .bottomTrailing) {
                    list(items)
                    if let newest = items.last?.id, newestOnScreen != newest {
                        newestButton(proxy, newest: newest).padding(14).transition(.scale.combined(with: .opacity))
                    }
                }
                .task { await openOnFocus(proxy) }
            }
            PaiGroupComposer(chat: chat, replyTo: $replyTo)
                .padding(.bottom, insets.bottom)
        }
        .ignoresSafeArea(.keyboard)
        .background(PaiGroupBackground())
        .animation(motion, value: chat.rows.map(\.id))
        .animation(motion, value: chat.pending)
        .animation(motion, value: Array(chat.working.keys).sorted())
        .onChange(of: chat.marks) { marks in
            if newSince == nil, !marks.isEmpty { newSince = marks }
        }
    }

    private var motion: Animation? {
        reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.72)
    }

    private func list(_ items: [PaiGroupItems.Item]) -> some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(Array(items.reversed().enumerated()), id: \.element.id) { index, item in
                    row(item, index: index)
                        .flipped()
                        .id(item.id)
                        .transition(transition(for: item))
                }
                if chat.hasOlder, !chat.rows.isEmpty {
                    ProgressView().padding(16).flipped().onAppear { chat.loadOlder() }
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

    @ViewBuilder private func row(_ item: PaiGroupItems.Item, index: Int) -> some View {
        Group {
            switch item {
            case let .day(date):
                PaiGroupDayLine(date: date)
            case .newLine:
                PaiGroupNewLine()
            case let .events(rows):
                PaiGroupEventRun(rows: rows)
            case let .row(row, place):
                PaiGroupRow(row: row, place: place, store: store, chat: chat, flashed: flashed == row.id, reply: { replyTo = row }, openProfile: openProfile)
            case let .pending(message):
                PaiGroupPendingBubble(message: message, chat: chat)
            case let .working(slug, turn):
                PaiGroupWorkingLine(agent: store.agent(slug), slug: slug, turn: turn, openProfile: openProfile)
            }
        }
        .onAppear {
            guard index == 0 else { return }
            withAnimation(motion) { newestOnScreen = item.id }
            if let newest = chat.rows.last { chat.read(upTo: newest) }
        }
        .onDisappear {
            if newestOnScreen == item.id { withAnimation(motion) { newestOnScreen = nil } }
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

    /// A push or Decisions opened the chat onto a row: page back to it, scroll there and flash it.
    private func openOnFocus(_ proxy: ScrollViewProxy) async {
        guard let focus else { return }
        try? await Task.sleep(nanoseconds: 400_000_000)
        let id: Int?
        switch focus {
        case let .message(message): id = await chat.reveal { $0.id == message }
        case let .ask(ask): id = await chat.reveal { $0.meta.askId == ask && $0.kind == "ask" }
        }
        guard let id else { return }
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
