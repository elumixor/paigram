import Foundation
import SwiftUI
import Combine

private struct InboxPage: Decodable {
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

private struct History: Decodable {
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
    let row: InboxPage.Row
    @State private var image: UIImage?
    var body: some View {
        Image(uiImage: image ?? PaiAvatars.placeholder(name: row.title, slug: row.key, size: 52))
            .resizable().scaledToFill().frame(width: 52, height: 52).clipShape(Circle())
            .task(id: row.avatar) {
                image = nil
                if let ref = row.avatar, let loaded = await DeskAPI.portrait(ref), !Task.isCancelled { image = loaded }
            }
    }
}

@available(iOS 16.0, *)
struct DeskMessages: View {
    @ObservedObject var telegram: DeskTelegramNavigation
    @Binding var key: String?
    @Binding var source: String
    @Binding var reply: Bool
    @Binding var event: String?
    @Binding var channel: String
    let openTelegram: () -> Void
    @Binding var unread: Bool
    @Binding var searching: Bool
    let subject: (String) -> Void
    let catalog: ([(String, String)]) -> Void
    let full: (URL) -> Void
    @State private var page: InboxPage?
    @State private var loadedChannel = ""
    @State private var history: History?
    @State private var search = ""
    @FocusState private var focused: Bool
    @State private var failed = false
    @State private var revision = UUID()
    @State private var generation = UUID()

    private func open(_ row: InboxPage.Row, replying: Bool = false) {
        let service = channel.isEmpty ? row.channel : channel
        focused = false
        telegram.cancel()
        if service == "telegram", let target = row.telegram {
            telegram.open(target, key: row.key, reply: replying)
        } else if replying && service != "telegram" {
            full(DeskThread.destination(row.key))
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
                // A refresh in a mixed person thread must never replace a conversation or
                // render Telegram messages as static bubbles in another service's history.
                if let service { source = service }
                let messages = fresh.messages.filter {
                    $0.channel != "telegram" && ($0.channel == nil || service == nil || $0.channel == service)
                }
                history = History(messages: messages, telegram: fresh.telegram)
                if let message = messages.last {
                    subject(message.subject.isEmpty ? message.threadTitle : message.fromName)
                }
            } else {
                let filter = channel
                let fresh = try await DeskAPI.fetch(InboxPage.self, query: filter.isEmpty ? [:] : ["channel": filter])
                guard !Task.isCancelled, generation == request, channel == filter, key == nil else { return }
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
            if searching && key == nil {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Filter recent conversations", text: $search)
                        .focused($focused).submitLabel(.search)
                    Button { searching = false } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }.accessibilityLabel("Close search")
                }.padding(.leading, 14).padding(.trailing, 8)
                .onAppear { focused = true }
            }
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
            if key != nil, let history {
                transcript(history)
            } else if key == nil, loadedChannel == channel, let page {
                rows(page)
            } else {
                Spacer()
                if !failed { ProgressView() }
                Spacer()
            }
        }.task(id: revision) { await reload() }
        .alert("Telegram", isPresented: Binding(get: { telegram.error != nil }, set: { if !$0 { telegram.error = nil } })) {
            Button("Telegram chats", action: openTelegram)
            Button("Cancel", role: .cancel) {}
        } message: { Text(telegram.error ?? "") }
        .onDisappear { telegram.cancel() }
        .onChange(of: searching) { if !$0 { search = "" } }
        .onChange(of: event) { _ in if key != nil { history = nil; revision = UUID() } }
        .onChange(of: key) { _ in history = nil; revision = UUID() }
        .onChange(of: channel) { _ in search = ""; revision = UUID() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in revision = UUID() }
        .onReceive(PaiHost.store.events.filter { $0.kind == "messages.message" }.debounce(for: .milliseconds(500), scheduler: RunLoop.main)) { _ in revision = UUID() }
    }

    private static func stamp(_ milliseconds: Double) -> String {
        let date = Date(timeIntervalSince1970: milliseconds / 1000)
        return Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.month(.abbreviated).day())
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
                Button { open(row) } label: {
                    HStack(spacing: 12) {
                        DeskPortrait(row: row).overlay(alignment: .bottomTrailing) {
                            if channel.isEmpty {
                                ChannelMark(name: row.channel, size: 20)
                                    .overlay(Circle().stroke(Color(uiColor: .systemBackground), lineWidth: 2))
                                    .offset(x: 2, y: 1)
                            }
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(row.title).font(.headline).lineLimit(1)
                                Spacer()
                                if telegram.pending == row.key { ProgressView().controlSize(.small) }
                                Text(Self.stamp(row.last)).font(.caption).foregroundStyle(.secondary).fixedSize()
                            }
                            HStack {
                                Text(Self.preview(row.preview)).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                                Spacer(minLength: 8)
                                if row.unread > 0 {
                                    Text(row.unread > 99 ? "99+" : String(row.unread)).font(.caption.bold()).foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 3).background(Color.accentColor, in: Capsule())
                                }
                            }
                        }
                    }.padding(.vertical, 3).contentShape(Rectangle())
                }.buttonStyle(.plain)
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
        }.listStyle(.plain).refreshable { await reload() }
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

    private func transcript(_ history: History) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 8) {
                    if let target = history.telegram, let key {
                        Button { telegram.open(target, key: key, reply: false) } label: {
                            Label("Open Telegram chat", systemImage: "paperplane")
                        }.buttonStyle(.bordered)
                    }
                    if history.messages.isEmpty { Text("No messages").foregroundStyle(.secondary) }
                    ForEach(history.messages) { message in
                        let own = message.direction == "out"
                        VStack(alignment: .leading, spacing: 4) {
                            if !own { Text(message.fromName).font(.caption.bold()).foregroundStyle(Color.accentColor) }
                            if !message.subject.isEmpty { Text(message.subject).font(.headline) }
                            messageBody(message)
                            ForEach(Array(message.parts.enumerated()), id: \.offset) { _, part in
                                Label(part.kind.capitalized, systemImage: "paperclip").font(.caption)
                            }
                            Text(Date(timeIntervalSince1970: message.at / 1000), style: .time).font(.caption2).foregroundStyle(.secondary)
                        }.padding(12).background(own ? Color.accentColor.opacity(0.17) : Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
                        .padding(own ? .leading : .trailing, 36).frame(maxWidth: .infinity, alignment: own ? .trailing : .leading).id(message.id)
                    }
                }.padding(12)
            }.refreshable { await reload() }
            .onAppear { if let last = history.messages.last { reader.scrollTo(last.id, anchor: last.subject.isEmpty ? .bottom : .top) } }
        }
    }
}
