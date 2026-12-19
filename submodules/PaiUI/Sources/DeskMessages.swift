import AccountContext
import Combine
import Display
import Foundation
import SwiftUI

struct InboxPage: Decodable {
    struct Channel: Decodable { let name, title: String }
    struct Avatar: Decodable, Hashable { let channel, account, peer: String }
    struct Row: Decodable {
        let key, title, preview, channel: String
        let unread: Int
        let last: Double
        let avatar: Avatar?
        let telegram: DeskTelegramTarget?
    }
    let channels: [Channel]
    let threads: [Row]
}

struct History: Decodable {
    /// A person can link multiple channels. Keep the chosen service fixed across refreshes.
    func scoped(to service: String) -> History {
        History(messages: messages.filter {
            $0.channel != "telegram" && ($0.channel == nil || service.isEmpty || $0.channel == service)
        }, telegram: telegram)
    }

    struct Message: Decodable, Identifiable {
        struct Part: Decodable { let kind: String }
        let id, direction, threadTitle, fromName, text, subject: String
        let channel, thread, topic, link: String?
        let isGroup: Bool?
        var telegram: DeskTelegramTarget? {
            guard channel == "telegram", let thread, let isGroup else { return nil }
            return DeskTelegramTarget(thread: thread, isGroup: isGroup, topic: topic, link: link, id: id, owner: nil)
        }
        let parts: [Part]
        let at: Double
    }
    let messages: [Message]
    let telegram: DeskTelegramTarget?
}

/// Memory only. A workspace replaces its snapshots when the Pai sign-in changes.
final class DeskSnapshots {
    private final class Page {
        let history: History
        init(_ history: History) { self.history = history }
    }

    var inboxes: [String: InboxPage] = [:]
    private let histories = NSCache<NSArray, Page>()
    private let portraits = NSCache<NSArray, UIImage>()

    init() {
        histories.countLimit = 12
        portraits.countLimit = 100
    }

    subscript(thread: DeskConversation) -> History? {
        get { histories.object(forKey: [thread.service, thread.key])?.history }
        set {
            if let newValue { histories.setObject(Page(newValue), forKey: [thread.service, thread.key]) }
            else { histories.removeObject(forKey: [thread.service, thread.key]) }
        }
    }

    subscript(ref: InboxPage.Avatar) -> UIImage? {
        get { portraits.object(forKey: [ref.channel, ref.account, ref.peer]) }
        set {
            if let newValue { portraits.setObject(newValue, forKey: [ref.channel, ref.account, ref.peer]) }
            else { portraits.removeObject(forKey: [ref.channel, ref.account, ref.peer]) }
        }
    }
}

@available(iOS 16.0, *)
private enum DeskAPI {
    static let client = PaiClient()

    static func fetch<T: Decodable>(_ type: T.Type, query: [String: String]) async throws -> T {
        #if targetEnvironment(simulator)
        if let fixture = sample(query["t"] == nil ? (query["channel"] ?? "all") : "history") {
            return try JSONDecoder().decode(type, from: fixture)
        }
        #endif
        return try await client.call(type, "/phone/messages", query: query, timeout: 12)
    }

    #if targetEnvironment(simulator)
    static func sample(_ name: String) -> Data? {
        guard ProcessInfo.processInfo.environment["DESK_SAMPLE"] == "1", !name.contains("/") else { return nil }
        return try? Data(contentsOf: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("desk-" + name))
    }
    #endif

    static func portrait(_ ref: InboxPage.Avatar) async -> UIImage? {
        #if targetEnvironment(simulator)
        if let sample = sample(ref.peer) { return UIImage(data: sample) }
        #endif
        guard var url = URLComponents(string: PaiSecrets.baseURL + "/message-avatar"), let token = PaiAuth.token else { return nil }
        url.queryItems = [URLQueryItem(name: "channel", value: ref.channel), URLQueryItem(name: "account", value: ref.account), URLQueryItem(name: "peer", value: ref.peer)]
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let address = url.url else { return nil }
        var request = URLRequest(url: address, timeoutInterval: 5)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, let image = UIImage(data: data) else { return nil }
        return image.preparingThumbnail(of: CGSize(width: 156, height: 156)) ?? image
    }
}

@available(iOS 16.0, *)
private struct ChannelMark: View {
    let name: String
    let size: CGFloat

    private var style: (Color, String) {
        switch name {
        case "telegram": return (.cyan, "paperplane.fill")
        case "email": return (.red, "envelope.fill")
        case "whatsapp": return (.green, "phone.fill")
        case "viber": return (.purple, "phone.bubble.fill")
        case "linkedin": return (Color(red: 0.03, green: 0.4, blue: 0.76), "")
        case "datovka": return (.indigo, "building.columns.fill")
        default: return (.blue, "square.grid.2x2.fill")
        }
    }

    var body: some View {
        ZStack {
            Circle().fill(style.0.gradient)
            if name == "linkedin" {
                Text("in").font(.system(size: size * 0.62, weight: .heavy))
            } else {
                Image(systemName: style.1).font(.system(size: size * 0.47, weight: .semibold))
            }
        }.frame(width: size, height: size).foregroundStyle(.white).accessibilityHidden(true)
    }
}

@available(iOS 16.0, *)
private struct DeskPortrait: View {
    let snapshots: DeskSnapshots
    let key: String
    let title: String
    let avatar: InboxPage.Avatar?
    let size: CGFloat
    @State private var loaded: (InboxPage.Avatar, UIImage)?
    var body: some View {
        let image = avatar.flatMap { ref in loaded?.0 == ref ? loaded?.1 : snapshots[ref] }
        Image(uiImage: image ?? PaiAvatars.placeholder(name: title, slug: key, size: size))
            .resizable().scaledToFill().frame(width: size, height: size).clipShape(Circle())
            .task(id: avatar) {
                guard let ref = avatar, let fresh = await DeskAPI.portrait(ref), !Task.isCancelled else { return }
                snapshots[ref] = fresh
                loaded = (ref, fresh)
            }
    }
}

@available(iOS 16.0, *)
struct DeskMessages: View {
    let snapshots: DeskSnapshots
    @ObservedObject var telegram: DeskTelegramNavigation
    @Binding var key: String?
    @Binding var source: String
    @Binding var reply: Bool
    @Binding var event: String?
    @Binding var channel: String
    let openTelegram: () -> Void
    @Binding var unread: Bool
    @Binding var search: String
    @EnvironmentObject private var style: WorkspaceStyle
    let conversation: (DeskConversation) -> Void
    let catalog: ([(String, String)]) -> Void
    let full: (URL) -> Void
    @State private var page: InboxPage?
    @State private var loadedChannel = ""
    @State private var failed = false
    @State private var revision = UUID()
    @State private var generation = UUID()

    private func open(_ row: InboxPage.Row, replying: Bool = false) {
        let service = channel.isEmpty ? row.channel : channel
        telegram.cancel()
        if service == "telegram", let target = row.telegram {
            telegram.open(target, key: row.key, reply: replying)
        } else if replying && service != "telegram" {
            full(DeskThread.destination(row.key))
        } else if service != "telegram" {
            conversation(DeskConversation(key: row.key, service: service, title: row.title, avatar: row.avatar))
        } else {
            // Older Pai deployments only include peer details on the history endpoint.
            event = nil
            source = service
            reply = replying
            key = row.key
        }
    }

    @MainActor private func reload() async {
        let request = UUID()
        generation = request
        failed = false
        do {
            if let key {
                var query = ["t": key]
                let tapped = event
                if !source.isEmpty { query["channel"] = source }
                if let tapped { query["event"] = tapped }
                let fresh = try await DeskAPI.fetch(History.self, query: query)
                guard !Task.isCancelled, generation == request, self.key == key, event == tapped else { return }
                let service = source.isEmpty ? fresh.messages.last?.channel : source
                if service == "telegram" || key.hasPrefix("telegram:") {
                    let target = fresh.telegram ?? fresh.messages.last(where: { $0.channel == "telegram" })?.telegram
                    self.key = nil
                    telegram.open(target, key: key, reply: reply, event: tapped)
                    return
                }
                let scoped = fresh.scoped(to: service ?? "")
                let last = scoped.messages.last
                let title = last.map { $0.subject.isEmpty ? $0.threadTitle : $0.fromName } ?? "Conversation"
                self.key = nil
                conversation(DeskConversation(key: key, service: service ?? "", title: title, initial: scoped))
            } else {
                let filter = channel
                let fresh = try await DeskAPI.fetch(InboxPage.self, query: filter.isEmpty ? [:] : ["channel": filter])
                guard !Task.isCancelled, generation == request, channel == filter, key == nil else { return }
                snapshots.inboxes[filter] = fresh
                loadedChannel = filter
                page = fresh
                catalog(fresh.channels.map { ($0.name, $0.title) })
            }
        } catch {
            if !Task.isCancelled && generation == request { failed = true }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if failed {
                Text("Messages is unavailable").font(.subheadline).padding(.top)
                HStack {
                    Button("Retry") { revision = UUID() }
                    if key == nil {
                        Button("Full Messages") { full(DeskThread.home) }
                    } else {
                        Button("Back") { key = nil }
                    }
                }.buttonStyle(.bordered)
            }
            if key == nil, let visible = (loadedChannel == channel ? page : nil) ?? snapshots.inboxes[channel] {
                rows(visible).id(channel)
            } else if key == nil && !failed && style.makeLoadingList != nil {
                WorkspaceLoadingList()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Loading conversations")
            } else {
                Spacer()
                if !failed { PaiChatProgress() }
                Spacer()
            }
        }.task(id: revision) { await reload() }
        .alert("Telegram", isPresented: Binding(get: { telegram.error != nil }, set: { if !$0 { telegram.error = nil } })) {
            Button("Telegram chats", action: openTelegram)
            Button("Cancel", role: .cancel) {}
        } message: { Text(telegram.error ?? "") }
        .onDisappear { telegram.cancel() }
        .onChange(of: event) { _ in if key != nil { revision = UUID() } }
        .onChange(of: key) { _ in revision = UUID() }
        .onChange(of: channel) { _ in search = ""; revision = UUID() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in revision = UUID() }
        .onReceive(PaiHost.store.events.filter { $0.kind == "messages.message" }.debounce(for: .milliseconds(500), scheduler: RunLoop.main)) { _ in revision = UUID() }
    }

    private static func preview(_ text: String) -> String {
        text.replacingOccurrences(of: #"\[([^\]]+)\]\(https?://[^)]*\)?"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private func rows(_ page: InboxPage) -> some View {
        let visible = page.threads.filter { (!unread || $0.unread > 0) && (search.isEmpty || ($0.title + " " + $0.preview).localizedCaseInsensitiveContains(search)) }
        return List {
            if visible.isEmpty {
                Text(!search.isEmpty ? "No matching conversations" : unread ? "No unread conversations" : "No conversations yet").foregroundStyle(.secondary)
            }
            ForEach(visible, id: \.key) { row in
                WorkspaceRow(summary: PaiRowSummary(key: row.key, title: row.title, preview: Self.preview(row.preview),
                    milliseconds: row.last, count: row.unread), action: { open(row) }) { size in
                    DeskPortrait(snapshots: snapshots, key: row.key, title: row.title, avatar: row.avatar, size: size).overlay(alignment: .bottomTrailing) {
                        if channel.isEmpty {
                            ChannelMark(name: row.channel, size: 22)
                                .overlay(Circle().stroke(Color(uiColor: style.data.theme.chatList.itemBackgroundColor), lineWidth: 2))
                        }
                    }.overlay {
                        if telegram.pending == row.key { PaiChatProgress() }
                    }
                }
                .workspaceCell()
                .id(row.key == visible.first?.key ? "scope-start" : row.key)
                .accessibilityHint(page.channels.first { $0.name == row.channel }?.title ?? row.channel)
                .contextMenu {
                    Button { open(row) } label: { Label("Open", systemImage: "bubble.left") }
                    if row.key.hasPrefix("person:") && (channel.isEmpty ? row.channel : channel) != "telegram" {
                        // The service composer lets people choose among all linked services.
                        Button { open(row, replying: true) } label: { Label("Full Messages", systemImage: "bubble.left.and.bubble.right") }
                    } else {
                        Button { open(row, replying: true) } label: { Label("Reply", systemImage: "arrowshape.turn.up.left") }
                    }
                    Button {
                        if row.channel == "telegram" { openTelegram() }
                        else { channel = row.channel; unread = false }
                    } label: { Label(page.channels.first { $0.name == row.channel }?.title ?? row.channel, systemImage: "line.3.horizontal.decrease.circle") }
                }
            }
        }.workspaceList(style).refreshable { await reload() }
    }

}

struct DeskConversation {
    let key: String
    let service: String
    let title: String
    var avatar: InboxPage.Avatar?
    var initial: History?
}

@available(iOS 16.0, *)
private final class DeskHistory: ObservableObject {
    @Published private(set) var history: History?
    @Published private(set) var failed = false
    let refreshOnOpen: Bool
    private var generation = UUID()
    private let thread: DeskConversation
    private let snapshots: DeskSnapshots

    init(thread: DeskConversation, snapshots: DeskSnapshots) {
        self.thread = thread
        self.snapshots = snapshots
        let initialPage = thread.initial ?? snapshots[thread]
        refreshOnOpen = thread.initial == nil && initialPage != nil
        history = initialPage
        if let initial = thread.initial { snapshots[thread] = initial }
    }

    @MainActor func reload() async {
        let request = UUID()
        generation = request
        failed = false
        var query = ["t": thread.key]
        if !thread.service.isEmpty { query["channel"] = thread.service }
        do {
            let fresh = try await DeskAPI.fetch(History.self, query: query)
            guard !Task.isCancelled, generation == request else { return }
            let scoped = fresh.scoped(to: thread.service)
            snapshots[thread] = scoped
            history = scoped
        } catch {
            if !Task.isCancelled && generation == request { failed = true }
        }
    }
}

@available(iOS 16.0, *)
final class DeskConversationController: PaiConversationController {
    private var firstPage: Task<Void, Never>?

    init(context: AccountContext, navigation: NavigationController, snapshots: DeskSnapshots, thread: DeskConversation, channelName: String, reply: @escaping () -> Void) {
        super.init(context: context)
        let telegram = DeskTelegramNavigation(context: context, navigation: navigation, presenter: self)
        let back: () -> Void = { [weak self] in
            _ = (self?.navigationController as? NavigationController)?.popViewController(animated: true)
        }
        let look = self.look
        NotificationCenter.default.addObserver(self, selector: #selector(endSession), name: PaiAuth.didChange, object: nil)
        let feed = DeskHistory(thread: thread, snapshots: snapshots)
        if feed.history == nil {
            waitForFirstPage()
            firstPage = Task { @MainActor [weak self] in
                await feed.reload()
                self?.firstPageReady()
            }
        }
        host(PaiSignInGate(close: back) {
            PaiLookedChat(look: look) {
                DeskTranscript(snapshots: snapshots, feed: feed, thread: thread, channelName: channelName, telegram: telegram, reply: reply)
            }
        }, placesOverKeyboard: true)
    }

    @objc private func endSession() {
        firstPage?.cancel()
        (navigationController as? NavigationController)?.filterController(self, animated: false)
    }

    deinit { firstPage?.cancel() }

    required init(coder: NSCoder) { fatalError() }
}

@available(iOS 16.0, *)
private struct DeskTranscript: View {
    let snapshots: DeskSnapshots
    @ObservedObject var feed: DeskHistory
    let thread: DeskConversation
    let channelName: String
    @ObservedObject var telegram: DeskTelegramNavigation
    let reply: () -> Void
    @EnvironmentObject private var insets: PaiInsets
    @Environment(\.paiLook) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var failed: Bool { feed.failed }
    @State private var revision = UUID()
    @State private var newestVisible = true
    @State private var opened = false

    private var title: String {
        if let latest = feed.history?.messages.last, !latest.subject.isEmpty, !latest.fromName.isEmpty,
           latest.direction != "out" { return latest.fromName }
        return thread.title
    }

    var body: some View {
        VStack(spacing: 0) {
            PaiChatNavigation(title: title, subtitle: channelName) {
                DeskPortrait(snapshots: snapshots, key: thread.key, title: title, avatar: thread.avatar, size: 38)
                    .accessibilityHidden(true)
            }
            if failed {
                Button { revision = UUID() } label: { PaiServicePill { Text("Couldn’t load messages · Retry") } }
            }
            if let history = feed.history {
                transcript(history)
            } else {
                Spacer()
                if !failed { PaiChatProgress() }
                Spacer()
            }
            Button(action: reply) {
                Label("Reply in Messages", systemImage: "arrowshape.turn.up.left.fill")
                    .font(.body.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                    .paiGlass(in: Capsule())
            }
            .buttonStyle(PaiPressStyle())
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
        .padding(.bottom, insets.bottom)
        .task(id: revision) {
            let refresh = opened || feed.refreshOnOpen
            opened = true
            if refresh { await feed.reload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in revision = UUID() }
        .onReceive(PaiHost.store.events.filter { $0.kind == "messages.message" }.debounce(for: .milliseconds(500), scheduler: RunLoop.main)) { _ in revision = UUID() }
        .alert("Telegram", isPresented: Binding(get: { telegram.error != nil }, set: { if !$0 { telegram.error = nil } })) {
            Button("OK") { telegram.cancel() }
        } message: { Text(telegram.error ?? "") }
        .onDisappear { telegram.cancel() }
    }

    private func transcript(_ history: History) -> some View {
        let messages = history.messages
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let target = history.telegram {
                        Button { telegram.open(target, key: thread.key, reply: false) } label: {
                            PaiServicePill { Label("Open Telegram chat", systemImage: "paperplane") }
                        }
                    }
                    if messages.isEmpty { PaiServicePill { Text("No messages") } }
                    ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                        let previous = index > 0 ? messages[index - 1] : nil
                        let next = index + 1 < messages.count ? messages[index + 1] : nil
                        if previous?.day != message.day { PaiGroupDayLine(date: message.day) }
                        bubble(message, place: .init(first: !message.joins(previous), last: !message.joins(next)))
                            .id(message.id)
                    }
                    Color.clear.frame(height: 1)
                        .onAppear { newestVisible = true }.onDisappear { newestVisible = false }
                }.padding(.vertical, 6)
            }
            .alignShortHistory()
            .chatScrollEdge()
            .refreshable { await feed.reload() }
            .onAppear {
                if let last = messages.last { reader.scrollTo(last.id, anchor: last.subject.isEmpty ? .bottom : .top) }
            }
            .onChange(of: messages.last?.id) { latest in
                guard newestVisible, let latest else { return }
                withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.88)) {
                    reader.scrollTo(latest, anchor: .bottom)
                }
            }
        }
    }

    @ViewBuilder private func bubble(_ message: History.Message, place: PaiGroupItems.Place) -> some View {
        let incoming = message.direction != "out"
        if message.subject.isEmpty && message.parts.isEmpty && !message.text.isEmpty {
            let sender = message.groupSender(title: title)
            PaiTextMessage(text: message.text, incoming: incoming, sender: sender, date: message.date, place: place, reply: reply)
                .overlay(alignment: .bottomLeading) {
                    if let sender, place.last {
                        Image(uiImage: PaiAvatars.placeholder(name: sender, slug: sender, size: 34))
                            .resizable().frame(width: 34, height: 34).clipShape(Circle())
                            .padding(.leading, 7).accessibilityHidden(true)
                    }
                }
        } else {
            detailBubble(message, incoming: incoming, place: place)
                .padding(.horizontal, 9).padding(.vertical, 2)
        }
    }

    private func detailBubble(_ message: History.Message, incoming: Bool, place: PaiGroupItems.Place) -> some View {
        let side = look.side(incoming: incoming)
        return PaiBubble(incoming: incoming, place: place) {
            VStack(alignment: .leading, spacing: 3) {
                if incoming && place.first && message.fromName != title && !message.fromName.isEmpty {
                    Text(message.fromName).font(.subheadline.weight(.semibold)).foregroundStyle(side.accent)
                }
                if !message.subject.isEmpty { Text(message.subject).font(.headline) }
                messageBody(message)
                ForEach(Array(message.parts.enumerated()), id: \.offset) { _, part in
                    Label(part.kind.capitalized, systemImage: "paperclip").font(.subheadline).foregroundStyle(side.accent)
                }
                PaiBubbleTime(date: message.date, color: side.secondary).frame(maxWidth: .infinity, alignment: .trailing)
            }.foregroundStyle(side.text).tint(side.link)
        }
        .padding(incoming ? .trailing : .leading, 50)
        .padding(.top, place.first ? 4 : 0)
        .frame(maxWidth: .infinity, alignment: incoming ? .leading : .trailing)
        .contextMenu {
            Button { UIPasteboard.general.string = message.text } label: { Label("Copy", systemImage: "doc.on.doc") }
            Button(action: reply) { Label("Reply", systemImage: "arrowshape.turn.up.left") }
        }
    }

    @ViewBuilder private func messageBody(_ message: History.Message) -> some View {
        if message.subject.isEmpty {
            Text(message.text).textSelection(.enabled)
        } else {
            let readable = message.text
                .replacingOccurrences(of: #"\[([^\]]+)\]\(https?://[^)\s]+\)"#, with: "$1", options: .regularExpression)
                .replacingOccurrences(of: #"https?://([^/\s]+)/[^\s]{70,}"#, with: "$1/…", options: .regularExpression)
                .replacingOccurrences(of: #"\*\*([^*\n]+)\*\*"#, with: "$1", options: .regularExpression)
            Text(verbatim: readable).textSelection(.enabled)
            if readable != message.text {
                DisclosureGroup("Original text") {
                    Text(message.text).font(.footnote).textSelection(.enabled)
                }.font(.caption)
            }
        }
    }

}

extension History.Message {
    var date: Date { Date(timeIntervalSince1970: at / 1000) }
    var day: Date { Calendar.current.startOfDay(for: date) }

    func groupSender(title: String) -> String? {
        guard direction != "out", !fromName.isEmpty, isGroup != false, fromName != title else { return nil }
        return fromName
    }

    func joins(_ neighbor: Self?) -> Bool {
        guard let neighbor, subject.isEmpty, neighbor.subject.isEmpty, parts.isEmpty, neighbor.parts.isEmpty else { return false }
        return channel == neighbor.channel && direction == neighbor.direction && fromName == neighbor.fromName &&
            day == neighbor.day && abs(at - neighbor.at) < 300_000
    }
}

@available(iOS 16.0, *)
private extension View {
    @ViewBuilder func alignShortHistory() -> some View {
        if #available(iOS 18.0, *) {
            defaultScrollAnchor(.bottom, for: .alignment)
        } else {
            self
        }
    }
}
