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
    }
    let channels: [Channel]
    let threads: [Row]
}

private struct History: Decodable {
    struct Message: Decodable, Identifiable {
        struct Part: Decodable { let kind: String }
        let id, direction, threadTitle, fromName, text, subject: String
        let parts: [Part]
        let at: Double
    }
    let messages: [Message]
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
    @Binding var key: String?
    @Binding var channel: String
    let full: (URL) -> Void
    @State private var page: InboxPage?
    @State private var loadedChannel = ""
    @State private var history: History?
    @State private var search = ""
    @State private var failed = false
    @State private var revision = UUID()
    @State private var generation = UUID()

    private func reload() async {
        let request = UUID()
        generation = request
        failed = false
        do {
            if let key {
                let fresh = try await DeskAPI.fetch(History.self, query: ["t": key])
                guard !Task.isCancelled, generation == request, self.key == key else { return }
                history = fresh
            } else {
                let filter = channel
                let fresh = try await DeskAPI.fetch(InboxPage.self, query: filter.isEmpty ? [:] : ["channel": filter])
                guard !Task.isCancelled, generation == request, channel == filter, key == nil else { return }
                loadedChannel = filter
                page = fresh
            }
        } catch {
            if !Task.isCancelled && generation == request { failed = true }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let key {
                HStack {
                    Button { self.key = nil } label: { Label("Inbox", systemImage: "chevron.left") }
                    Spacer()
                    Text(page?.threads.first(where: { $0.key == key })?.title ?? history?.messages.last?.threadTitle ?? "").font(.headline).lineLimit(1)
                    Spacer()
                    Button("Reply") { full(DeskThread.destination(key)) }
                }.padding(.horizontal).frame(minHeight: 46)
            } else {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Filter recent conversations", text: $search)
                    Button { full(DeskThread.home) } label: { Image(systemName: "square.and.pencil").padding(6) }.accessibilityLabel("Open full Messages")
                }.padding(.horizontal, 12).frame(minHeight: 42).background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14)).padding(.horizontal, 12)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip("", "All")
                        ForEach(page?.channels ?? [], id: \.name) { item in chip(item.name, item.title) }
                    }.padding(.horizontal, 12).padding(.vertical, 9)
                }.fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            if failed {
                Text("Messages is unavailable").font(.subheadline).padding(.top)
                HStack {
                    Button("Retry") { revision = UUID() }
                    Button("Full Messages") { full(key.map(DeskThread.destination) ?? DeskThread.home) }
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
        .onChange(of: key) { _ in history = nil; revision = UUID() }
        .onChange(of: channel) { _ in search = ""; revision = UUID() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in revision = UUID() }
        .onReceive(PaiHost.store.events.filter { $0.kind == "messages.message" }.debounce(for: .milliseconds(500), scheduler: RunLoop.main)) { _ in revision = UUID() }
    }

    private func chip(_ id: String, _ title: String) -> some View {
        Button { channel = id } label: {
            Text(title).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8)
                .foregroundColor(channel == id ? .white : .primary)
                .background(channel == id ? Color.accentColor : Color(uiColor: .secondarySystemBackground), in: Capsule())
        }.accessibilityAddTraits(channel == id ? .isSelected : [])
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
        let visible = page.threads.filter { search.isEmpty || ($0.title + " " + $0.preview).localizedCaseInsensitiveContains(search) }
        return List {
            if visible.isEmpty { Text("No matching conversations").foregroundStyle(.secondary) }
            ForEach(visible, id: \.key) { row in
                Button { key = row.key } label: {
                    HStack(spacing: 12) {
                        DeskPortrait(row: row)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(row.title).font(.headline).lineLimit(1)
                                Spacer()
                                Text(Self.stamp(row.last)).font(.caption).foregroundStyle(.secondary).fixedSize()
                            }
                            Text(page.channels.first { $0.name == row.channel }?.title ?? row.channel).font(.caption.weight(.medium)).foregroundStyle(Color.accentColor)
                            HStack {
                                Text(Self.preview(row.preview)).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                                Spacer(minLength: 0)
                                if row.unread > 0 {
                                    Text(row.unread > 99 ? "99+" : String(row.unread)).font(.caption.bold()).foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 3).background(Color.accentColor, in: Capsule())
                                }
                            }
                        }
                    }.padding(.vertical, 3).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.listStyle(.plain).refreshable { await reload() }
    }

    private func transcript(_ history: History) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 8) {
                    if history.messages.isEmpty { Text("No messages").foregroundStyle(.secondary) }
                    ForEach(history.messages) { message in
                        let own = message.direction == "out"
                        VStack(alignment: .leading, spacing: 4) {
                            if !own { Text(message.fromName).font(.caption.bold()).foregroundStyle(Color.accentColor) }
                            if !message.subject.isEmpty { Text(message.subject).font(.headline) }
                            Text(message.text).textSelection(.enabled)
                            ForEach(Array(message.parts.enumerated()), id: \.offset) { _, part in
                                Label(part.kind.capitalized, systemImage: "paperclip").font(.caption)
                            }
                            Text(Date(timeIntervalSince1970: message.at / 1000), style: .time).font(.caption2).foregroundStyle(.secondary)
                        }.padding(12).background(own ? Color.accentColor.opacity(0.17) : Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
                        .padding(own ? .leading : .trailing, 36).frame(maxWidth: .infinity, alignment: own ? .trailing : .leading).id(message.id)
                    }
                }.padding(12)
            }.refreshable { await reload() }
            .onAppear { if let last = history.messages.last { reader.scrollTo(last.id, anchor: .bottom) } }
        }
    }
}
