import AppKit
import SwiftUI

extension PGSpace {
    /// Match the source badges in PaiUI's DeskMessages on iOS.
    var folderIcon: NSImage? { Self.folderIcons[self] }

    private static let folderIcons: [Self: NSImage] = {
        func badge(_ color: NSColor, _ symbol: String?) -> NSImage {
            let size = NSSize(width: 18, height: 18)
            let glyph = symbol.flatMap { name in
                NSImage(systemSymbolName: name, accessibilityDescription: nil)
                    ?? NSImage(systemSymbolName: name == "phone.bubble.fill" ? "phone.fill" : "bubble.left.fill", accessibilityDescription: nil)
            }?
                .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))?
                .withSymbolConfiguration(.init(paletteColors: [.white]))
            return NSImage(size: size, flipped: false) { rect in
                let circle = NSBezierPath(ovalIn: rect)
                let light = color.blended(withFraction: 0.18, of: .white) ?? color
                NSGradient(starting: color, ending: light)?.draw(in: circle, angle: 90)
                if let glyph {
                    let scale = min(12 / glyph.size.width, 11 / glyph.size.height)
                    let w = glyph.size.width * scale
                    let h = glyph.size.height * scale
                    glyph.draw(in: NSRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h))
                } else if symbol == nil {
                    let mark = NSAttributedString(string: "in", attributes: [
                        .font: NSFont.systemFont(ofSize: 11, weight: .heavy), .foregroundColor: NSColor.white
                    ])
                    mark.draw(at: NSPoint(x: rect.midX - mark.size().width / 2, y: rect.midY - mark.size().height / 2))
                }
                return true
            }
        }
        return [
            .telegram: badge(.systemCyan, "paperplane.fill"),
            .agents: badge(.systemBlue, "person.2.fill"),
            .requests: badge(.systemOrange, "checklist"),
            .email: badge(.systemRed, "envelope.fill"),
            .whatsapp: badge(.systemGreen, "phone.fill"),
            .viber: badge(.systemPurple, "phone.bubble.fill"),
            .linkedin: badge(NSColor(srgbRed: 0.03, green: 0.4, blue: 0.76, alpha: 1), nil),
            .datovka: badge(.systemIndigo, "building.columns.fill")
        ]
    }()
}

struct PGPalette {
    let background, text, secondary, line, input, accent, selected, selectedText: Color
    let incoming, outgoing, inText, outText, inLink, outLink: Color
    let dark: Bool
}

enum PGRich {
    static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    static func safe(_ raw: String?) -> URL? {
        guard let raw, let url = URL(string: raw) else { return nil }
        switch url.scheme?.lowercased() {
        case "http", "https": return url.host?.isEmpty == false ? url : nil
        case "mailto", "tel", "tg": return url
        default: return nil
        }
    }

    static func body(_ source: String) -> AttributedString {
        let input = source.replacingOccurrences(of: "<u>", with: "\u{E000}").replacingOccurrences(of: "</u>", with: "\u{E001}")
        var value = (try? AttributedString(markdown: input, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(input)
        while let a = value.range(of: "\u{E000}"), let b = value.range(of: "\u{E001}"), a.upperBound <= b.lowerBound {
            value[a.upperBound..<b.lowerBound].underlineStyle = .single
            value.removeSubrange(b)
            value.removeSubrange(a)
        }
        let text = String(value.characters)
        detector?.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { result, _, _ in
            guard let result, let url = safe(result.url?.absoluteString), let range = Range(result.range, in: value),
                  !value[range].runs.contains(where: { $0.link != nil || $0.inlinePresentationIntent?.contains(.code) == true }) else { return }
            value[range].link = url
        }
        for run in value.runs {
            if let url = run.link, safe(url.absoluteString) == nil { value[run.range].link = nil }
        }
        return value
    }

    static func preview(_ value: String) -> String {
        let single = value.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: #"\[([^\]]+)\]\((?:https?://|mailto:|tg:|tel:)(?:[^\s()]|\([^)]*\))*\)?"#, with: "$1", options: .regularExpression)
        return single.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "<u>", with: "").replacingOccurrences(of: "</u>", with: "")
    }
    static func time(_ at: Double) -> String {
        let date = Date(timeIntervalSince1970: at / 1000)
        if Calendar.current.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}

private struct PGSignIn: View {
    @ObservedObject var service: PGService
    let palette: PGPalette
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "bubble.left.and.bubble.right.fill").font(.system(size: 38)).foregroundColor(palette.accent)
            Text("Connect Pai").font(.title2.bold())
            Text("Access your linked Telegram chats, email, other inboxes and agents.").multilineTextAlignment(.center).foregroundColor(palette.secondary)
            if service.hasLinkedMac {
                Button("Use this Mac’s Pai account") { service.useLinkedMac() }.buttonStyle(.borderedProminent)
                Button("Link another account") { service.connect() }.buttonStyle(.link)
            } else {
                Button("Sign in to Pai") { service.connect() }.buttonStyle(.borderedProminent)
            }
            if let error = service.loginError { Text(error).font(.caption).foregroundColor(.red) }
        }.padding(16).frame(maxWidth: 290).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension PGConversation {
    var symbol: String? {
        switch destination {
        case .agent(nil): return "person.3.fill"
        case .request: return "questionmark.bubble.fill"
        case .controls: return "slider.horizontal.3"
        default: return nil
        }
    }
}

private struct PGPortrait: View {
    let item: PGConversation
    let service: PGService
    let palette: PGPalette
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                let tones: [Color] = [.blue, .teal, .orange, .purple, .pink, .indigo, .green]
                let tone = item.symbol == nil ? tones[item.id.utf8.reduce(0) { ($0 + Int($1)) % tones.count }] : palette.accent
                Circle().fill(LinearGradient(colors: [tone.opacity(0.75), tone], startPoint: .top, endPoint: .bottom))
                if let symbol = item.symbol {
                    Image(systemName: symbol).font(.system(size: 21, weight: .medium))
                } else {
                    Text(item.destination.title.split(separator: " ").prefix(2).map { String($0.prefix(1)) }.joined().uppercased())
                        .font(.system(size: 18, weight: .medium)).lineLimit(1)
                }
            }
        }.frame(width: 50, height: 50).clipShape(Circle()).foregroundColor(.white).accessibilityHidden(true)
        .task(id: item.id) {
            switch item.destination {
            case .thread(let thread): image = await service.portrait(thread.avatar, agent: nil)
            case .agent(let agent): image = await service.portrait(nil, agent: agent?.avatar)
            default: break
            }
        }
    }
}

private struct PGRow: View {
    let item: PGConversation
    let service: PGService
    let palette: PGPalette
    let selected: Bool
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                PGPortrait(item: item, service: service, palette: palette)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(verbatim: item.destination.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 0)
                        if item.last > 0 {
                            Text(PGRich.time(item.last)).font(.system(size: 12)).foregroundColor(selected ? palette.selectedText : palette.secondary).fixedSize()
                        }
                    }
                    HStack(alignment: .center, spacing: 6) {
                        (Text(verbatim: [.all, .muted, .archive, .spam].contains(service.space) ? item.source.title + " · " : "")
                            .foregroundColor(selected ? palette.selectedText : palette.accent) + Text(verbatim: item.preview))
                            .font(.system(size: 13)).lineLimit(2).multilineTextAlignment(.leading)
                            .foregroundColor(selected ? palette.selectedText : palette.secondary).frame(maxWidth: .infinity, alignment: .leading)
                        if item.unread > 0 {
                            Text(String(item.unread)).font(.system(size: 12, weight: .medium)).fixedSize()
                                .foregroundColor(selected ? palette.selected : .white).padding(.horizontal, 6).frame(minWidth: 20, minHeight: 20)
                                .background(selected ? palette.selectedText : item.state.muted ? palette.secondary : palette.accent, in: Capsule())
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.horizontal, 10).frame(height: 70).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .foregroundColor(selected ? palette.selectedText : palette.text)
        .background(selected ? palette.selected : hovered ? palette.secondary.opacity(0.09) : .clear)
        .overlay(alignment: .bottom) {
            if !selected { Rectangle().fill(palette.line).frame(height: 0.5).padding(.leading, 70) }
        }.onHover { hovered = $0 }.accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct PGChatBubble: View {
    let message: PGHistory.Message
    let palette: PGPalette
    let width: CGFloat
    let agent: Bool
    let expanded: Bool
    let toggle: () -> Void

    private var summary: String? {
        guard message.channel == "email" else { return nil }
        return [message.summary, message.digest?.summary, message.excerpt].compactMap { $0 }.first { !$0.isEmpty }
    }
    private var outgoing: Bool { message.direction == "out" }
    private var accent: Color { outgoing ? palette.outLink : palette.inLink }

    @ViewBuilder private var content: some View {
        let reading = expanded ? nil : summary
        let text = reading ?? message.text
        let excerpt = message.excerpt != nil && message.summary == nil && message.digest?.summary == nil
        if let sender = message.fromName, !sender.isEmpty, !outgoing, agent || message.channel == "email" {
            Text(verbatim: sender).font(.system(size: 13, weight: .semibold)).foregroundColor(accent)
        }
        if let subject = message.subject, !subject.isEmpty {
            Text(verbatim: subject).font(.system(size: 15, weight: .semibold)).textSelection(.enabled)
        }
        if !text.isEmpty {
            Text(reading != nil && excerpt ? AttributedString(text) : PGRich.body(text))
                .font(.system(size: 14)).lineSpacing(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        if let reading {
            ForEach(Array((message.digest?.actions ?? []).enumerated()), id: \.offset) { _, action in
                if let url = PGRich.safe(action.url), url.scheme == "https", !reading.contains(action.url) {
                    Link(action.label, destination: url).font(.system(size: 13, weight: .medium))
                }
            }
        }
        ForEach(Array((message.parts ?? []).enumerated()), id: \.offset) { _, part in
            if let url = PGRich.safe(part.url) {
                if !text.contains(url.absoluteString) {
                    Link(destination: url) { Label(part.name ?? part.text ?? url.host ?? part.kind, systemImage: "link") }
                }
            } else {
                Label(part.name ?? part.text ?? part.kind.capitalized, systemImage: "paperclip").font(.callout)
            }
        }
        if summary != nil && !message.text.isEmpty {
            Button(expanded ? (excerpt ? "Show excerpt" : "Show summary") : "Show full email", action: toggle)
                .font(.system(size: 13, weight: .medium)).buttonStyle(.plain).foregroundColor(accent).padding(.vertical, 3)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            if outgoing { Spacer(minLength: 0) }
            VStack(alignment: .leading, spacing: 5) {
                content
                Text(Date(timeIntervalSince1970: message.at / 1000), style: .time)
                    .font(.system(size: 11)).opacity(0.65).frame(minWidth: 42, alignment: .trailing)
            }.foregroundColor(outgoing ? palette.outText : palette.inText).tint(accent)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(outgoing ? palette.outgoing : palette.incoming, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .frame(maxWidth: min(660, max(160, width - 72)), alignment: outgoing ? .trailing : .leading)
            .contextMenu {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(message.text, forType: .string)
                }
            }
            if !outgoing { Spacer(minLength: 0) }
        }.padding(.horizontal, 15)
    }
}

private struct PGTimeline: View {
    let messages: [PGHistory.Message]
    let palette: PGPalette
    let agent: Bool
    @State private var expanded = Set<String>()
    @State private var atEnd = true

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                            let day = Date(timeIntervalSince1970: message.at / 1000)
                            if index == 0 || !Calendar.current.isDate(day, inSameDayAs: Date(timeIntervalSince1970: messages[index-1].at / 1000)) {
                                Text(day.formatted(.dateTime.month(.wide).day())).font(.system(size: 12, weight: .medium))
                                    .foregroundColor(.white).padding(.horizontal, 10).padding(.vertical, 4)
                                    .background(Color.black.opacity(0.28), in: Capsule()).padding(.vertical, 6)
                            }
                            PGChatBubble(message: message, palette: palette, width: geo.size.width, agent: agent, expanded: expanded.contains(message.id)) {
                                if !expanded.insert(message.id).inserted { expanded.remove(message.id) }
                                DispatchQueue.main.async { reader.scrollTo(message.id, anchor: .top) }
                            }.id(message.id)
                        }
                        Color.clear.frame(height: 1).id("end").onAppear { atEnd = true }.onDisappear { atEnd = false }
                    }.padding(.vertical, 10).frame(minHeight: geo.size.height, alignment: .bottom)
                }
                .onAppear { DispatchQueue.main.async { reader.scrollTo("end", anchor: .bottom) } }
                .onChange(of: messages.last?.id) { _ in
                    if atEnd || messages.last?.direction == "out" {
                        withAnimation(.easeOut(duration: 0.18)) { reader.scrollTo("end", anchor: .bottom) }
                    }
                }
            }
        }
    }
}

private struct PGComposer: View {
    @Binding var text: String
    let placeholder: String
    let palette: PGPalette
    let busy: Bool
    let send: () -> Void
    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField(placeholder, text: $text, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 14)).lineLimit(1...7)
                .padding(.vertical, 6).onSubmit { if !busy && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { send() } }
            if busy { ProgressView().controlSize(.small).padding(6) }
            else {
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 25)).foregroundColor(palette.accent)
                }.buttonStyle(.plain).help("Send").accessibilityLabel("Send")
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(.horizontal, 15).padding(.vertical, 10).background(palette.background)
    }
}

private struct PGCommand: Identifiable {
    let title: String
    let detail: String
    let run: () -> Void
    var id: String { title }
}

struct PGDetailView: View {
    @ObservedObject var service: PGService
    let destination: PGDestination
    let palette: PGPalette
    @State private var messages = [PGHistory.Message]()
    @State private var loaded = false
    @State private var error: String?
    @State private var draft = ""
    @State private var sending = false
    @State private var command: PGCommand?
    @State private var refreshKey = 0
    @State private var health: PGHealth?
    @State private var paused: Bool?
    @State private var tasks = [PGSessions.Item]()
    @State private var routines = [PGRoutine]()
    @State private var older = false
    @State private var more = true
    @State private var operation: (String, UUID)?

    private var agent: PGAgent? {
        guard case let .agent(item) = destination else { return nil }
        return service.agents.first(where: { $0.slug == item?.slug }) ?? item
    }

    private func renderLog(_ rows: [PGLog]) -> [PGHistory.Message] {
        rows.compactMap { row in
            guard let body = row.body, !body.isEmpty else { return nil }
            let name = service.agents.first(where: { $0.slug == row.from })?.name ?? row.from
            return PGHistory.Message(id: String(row.id), direction: row.from == "user" ? "out" : "in",
                text: body, fromName: name, subject: nil, channel: nil, summary: nil, excerpt: nil,
                digest: nil, parts: nil, at: row.createdAt)
        }
    }

    @MainActor private func load(earlier: Bool = false) async {
        let id = destination.id
        do {
            switch destination {
            case .thread(let thread):
                let result: PGHistory = try await service.read("/phone/messages", ["t":thread.key, "channel":thread.channel])
                let rows = result.messages.filter { $0.channel == thread.channel }
                if service.history.count > 30 { service.history.removeAll() }
                service.history[id] = rows
                messages = rows
            case .agent(let a):
                var query = ["group":"1","limit":"60"]
                if let a { query["agents"] = a.slug }
                if earlier, let first = messages.first { query["before"] = first.id }
                let rows: [PGLog] = try await service.read("/messages", query)
                if earlier || !loaded { more = rows.count == 60 }
                let existing = service.logs[id] ?? []
                let combined = earlier ? rows + existing : existing.filter { entry in
                    guard let first = rows.first else { return false }
                    return existing.count > 60 && entry.id < first.id
                } + rows
                service.logs[id] = combined
                messages = renderLog(combined)
            case .controls:
                let status: PGPause = try await service.read("/pause")
                paused = status.soft.paused
                health = try await service.read("/health")
                let work: PGSessions = try await service.read("/sessions", ["limit":"1"])
                tasks = work.live
                routines = try await service.read("/routines")
            case .request: break
            }
            loaded = true
            error = nil
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func submit(_ path: String, _ body: [String:Any], then: @escaping () -> Void = {}) {
        guard !sending else { return }
        sending = true
        error = nil
        Task { @MainActor in
            defer { sending = false }
            do {
                try await service.post(path, body)
                then()
                refreshKey += 1
            } catch { self.error = error.localizedDescription }
        }
    }

    private func sendAgent(_ a: PGAgent?) {
        let input = draft
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let key = operation?.0 == input ? operation!.1 : UUID()
        operation = (input, key)
        submit("/group/message", ["text":text, "showing":a.map { [$0.slug] } ?? [], "operationId":key.uuidString]) {
            if draft == input { draft = "" }
            operation = nil
        }
    }

    private func answer(_ n: PGNeed, _ text: String) {
        command = PGCommand(title: "Send answer", detail: text) {
            submit("/needs/answer", ["id":n.id, "text":text]) {
                service.answers[n.id] = text
                service.needs.removeAll { $0.id == n.id }

                draft = ""
            }
        }
    }

    @ViewBuilder private func request(_ n: PGNeed) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(n.from).font(.headline).foregroundColor(palette.accent)
                Text(PGRich.body(n.question)).font(.system(size: 15)).textSelection(.enabled)
                if let sent = service.answers[n.id] {
                    Label(sent, systemImage: "checkmark.circle.fill").foregroundColor(.green)
                } else if n.kind == "card" {
                    Text("Review this card on your paired device.").foregroundColor(palette.secondary)
                } else {
                    ForEach(Array(n.options.enumerated()), id: \.offset) { _, option in
                        Button(option) { answer(n, option) }.disabled(sending)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            .background(palette.background, in: RoundedRectangle(cornerRadius: 15)).padding(18)
        }
        if n.kind != "card" && service.answers[n.id] == nil && (n.freeText != false || n.options.isEmpty) {
            PGComposer(text: $draft, placeholder: "Your answer", palette: palette, busy: sending) { answer(n, draft) }
        }
    }

    private var controls: some View {
        Form {
            Section("Pai") {
                if let health { LabeledContent("Version", value: health.version) }
                if let paused {
                    HStack {
                        Label(paused ? "Work paused" : "Work enabled", systemImage: paused ? "pause.circle" : "checkmark.circle")
                        Spacer()
                        let title = paused ? "Resume work" : "Pause work"
                        Button(title) {
                            command = PGCommand(title: title, detail: "This affects all Pai agents.") {
                                submit("/pause", ["paused":!paused])
                            }
                        }.disabled(sending)
                    }
                }
                Button("Disconnect Pai") {
                    command = PGCommand(title: "Disconnect Pai", detail: "Remove Pai access from this app on this Mac.") { service.disconnect() }
                }
            }
            Section("Live sessions · " + String(tasks.count)) {
                ForEach(tasks) { task in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: task.title ?? task.project ?? "Session")
                        Text([task.agent, task.state].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .foregroundColor(palette.secondary).font(.callout)
                    }
                }
            }
            Section("Routines · " + String(routines.count)) {
                ForEach(routines) { routine in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(verbatim: routine.name)
                            Text([routine.agent,routine.schedule].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                .foregroundColor(palette.secondary).font(.callout)
                        }
                        Spacer()
                        Text(routine.enabled ? "On" : "Off").foregroundColor(palette.secondary)
                    }
                }
            }
        }.formStyle(.grouped)
    }

    private func agentControl(_ a: PGAgent, _ action: String, _ title: String, _ description: String) -> some View {
        Button(title) {
            command = PGCommand(title: title + " " + a.name, detail: description) {
                submit("/agents/" + a.slug + "/" + action, [:]) {
                    Task { @MainActor in
                        do { service.agents = try await service.read("/agents") }
                        catch { self.error = error.localizedDescription }
                    }
                }
            }
        }
    }

    @ViewBuilder private func conversation(_ isAgent: Bool) -> some View {
        if let a = agent {
            HStack {
                Text(a.status?.capitalized ?? a.name).foregroundColor(palette.secondary)
                Spacer()
                if ["paused", "working", "queued"].contains(a.status ?? "") {
                    Menu("Actions") {
                        if a.status == "paused" {
                            agentControl(a, "resume", "Resume", "Resume this agent and its work.")
                        } else if a.status == "queued" {
                            agentControl(a, "run-now", "Run now", "Bring this agent’s queued turns forward.")
                        } else if a.status == "working" {
                            agentControl(a, "stop", "Stop", "Stop this agent and its children until resumed.")
                        }
                    }.fixedSize().disabled(sending)
                }
            }.padding(.horizontal, 14).padding(.vertical, 7).background(palette.background)
        }
        if isAgent && more && !messages.isEmpty {
            Button(older ? "Loading…" : "Earlier messages") {
                older = true
                Task { await load(earlier: true); older = false }
            }.buttonStyle(.link).disabled(older).padding(5).frame(maxWidth: .infinity).background(palette.background)
        }
        if !messages.isEmpty {
            PGTimeline(messages: messages, palette: palette, agent: isAgent)
        } else {
            Spacer()
            if !loaded && error == nil { ProgressView().controlSize(.small) }
            if loaded { Text("No messages").padding(8).background(palette.background, in: Capsule()) }
            Spacer()
        }
        if isAgent {
            PGComposer(text: $draft, placeholder: "Message " + destination.title, palette: palette, busy: sending) { sendAgent(agent) }
        } else if case let .thread(thread) = destination {
            Button {
                var url = URLComponents(string: "https://messages.desk.atmagaming.com/")
                url?.queryItems = [URLQueryItem(name:"t", value: thread.key)]
                if let target = url?.url { NSWorkspace.shared.open(target) }
            } label: { Label("Reply in Messages", systemImage: "arrowshape.turn.up.left") }
            .buttonStyle(.link).frame(maxWidth: .infinity).padding(.vertical, 14).background(palette.background)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if service.signedIn {
                if let error {
                    Button(error + " Retry") { refreshKey += 1 }.buttonStyle(.link).padding(10)
                        .frame(maxWidth: .infinity).background(palette.background)
                }
                switch destination {
                case .controls: controls
                case .thread: conversation(false)
                case .agent: conversation(true)
                case .request(let n): request(n)
                }
            } else { PGSignIn(service: service, palette: palette).background(palette.background) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundColor(palette.text).tint(palette.accent).preferredColorScheme(palette.dark ? .dark : .light)
        .alert(command?.title ?? "", isPresented: Binding(get: { command != nil }, set: { if !$0 { command = nil } }), presenting: command) { action in
            Button("Confirm", action: action.run)
            Button("Cancel", role: .cancel) {}
        } message: { action in Text(verbatim: action.detail) }
        .onAppear {
            draft = service.drafts[destination.id] ?? ""
            messages = service.history[destination.id] ?? renderLog(service.logs[destination.id] ?? [])
        }
        .onChange(of: draft) { value in service.drafts[destination.id] = value }
        .task(id: String(service.signedIn) + String(refreshKey)) {
            while service.signedIn && !Task.isCancelled {
                if !older { await load() }
                do { try await Task.sleep(nanoseconds: 12_000_000_000) } catch { break }
            }
        }
    }
}

/// Before Telegram authorization there is no AccountContext. Reuse the same folder data and actions.
struct PGHome: View {
    @ObservedObject var service: PGService
    let palette: PGPalette
    let open: (PGDestination) -> Void
    @State private var search = ""
    @Namespace private var tabs

    var body: some View {
        let data = service.folderData
        let space = service.space
        let list = data.visible(space, query: search).sorted {
            if $0.canOrganize != $1.canOrganize { return !$0.canOrganize }
            if $0.state.pinned != $1.state.pinned { return $0.state.pinned }
            return $0.last > $1.last
        }
        VStack(spacing: 0) {
            ZStack(alignment: .trailing) {
                Text("Chats").font(.system(size: 15, weight: .medium)).frame(maxWidth: .infinity)
                Button { open(.controls) } label: {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 17)).frame(width: 38, height: 38)
                }.buttonStyle(.plain).foregroundColor(palette.accent).help("Pai controls").padding(.trailing, 7)
            }.frame(height: 50)
            HStack {
                Image(systemName: "magnifyingglass").foregroundColor(palette.secondary)
                TextField("Search", text: $search).textFieldStyle(.plain)
            }.padding(.horizontal, 12).frame(height: 30).background(palette.input, in: Capsule()).padding(.horizontal, 10)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 20) {
                    ForEach([PGSpace.all] + PGSpace.tabs + [.archive]) { tab in
                        Button {
                            withAnimation(.easeOut(duration: 0.18)) { service.space = tab }
                        } label: {
                            HStack(spacing: 5) {
                                if let icon = tab.folderIcon {
                                    Image(nsImage: icon).accessibilityHidden(true)
                                }
                                Text(tab.title).font(.system(size: 14))
                            }.frame(height: 42)
                                .overlay(alignment: .bottom) {
                                    if tab == space {
                                        Capsule().fill(palette.accent).frame(height: 2).matchedGeometryEffect(id: "tab", in: tabs)
                                    }
                                }
                        }.buttonStyle(.plain).foregroundColor(tab == space ? palette.accent : palette.secondary)
                        .accessibilityAddTraits(tab == space ? .isSelected : [])
                        .contextMenu {
                            if tab == .all {
                                ForEach(PGSpace.sources) { source in
                                    Button { service.configure { $0.toggleSource(source) } } label: {
                                        Label(source.title, systemImage: data.preferences.excluded.contains(source) ? "circle" : "checkmark")
                                    }
                                }
                                Divider()
                                Toggle("Exclude Muted", isOn: Binding(get: { service.preferences.hideMuted },
                                    set: { value in service.configure { $0.hideMuted = value } }))
                                Toggle("Unread Only", isOn: Binding(get: { service.preferences.unreadOnly },
                                    set: { value in service.configure { $0.unreadOnly = value } }))
                            }
                        }
                    }
                }.padding(.horizontal, 10)
            }.fixedSize(horizontal: false, vertical: true)
            Divider()
            ScrollView {
                LazyVStack(spacing: 0) {
                    if list.isEmpty {
                        if data.loading.contains(space) || (space == .all && !data.loading.isEmpty) {
                            ProgressView().controlSize(.small).padding()
                        } else if data.failures.contains(space) {
                            Button("Retry") { Task { await service.refresh(space) } }.padding()
                        } else { Text(search.isEmpty ? "No conversations" : "No results").foregroundColor(palette.secondary).padding() }
                    }
                    ForEach(list) { item in
                        PGRow(item: item, service: service, palette: palette, selected: service.selection == item.id) {
                            service.markRead(item)
                            open(item.destination)
                        }.contextMenu {
                            if item.canOrganize {
                                ForEach(item.actions, id: \.0) { flag, title in
                                    Button(title) { service.configure { $0.toggle(flag, row: item) } }
                                }
                            }
                        }
                    }
                }
            }.id(space)
            .task(id: space) { await service.loadBox(space) }
        }.foregroundColor(palette.text).background(palette.background).ignoresSafeArea(.container, edges: .top)
        .task {
            var initial = service.inboxes.isEmpty
            while !Task.isCancelled {
                await service.refreshFolders(initial: initial)
                initial = false
                do { try await Task.sleep(nanoseconds: 45_000_000_000) } catch { break }
            }
        }
    }
}

/// Pai can read linked conversations before any native Telegram account exists.
struct PGWelcome: View {
    @ObservedObject var service: PGService
    let palette: PGPalette
    let nativeTelegram: () -> Void
    @State private var detail: PGDestination?

    var body: some View {
        GeometryReader { geo in
            let narrow = geo.size.width < 670
            if service.signedIn {
                HStack(spacing: 0) {
                    if !narrow || detail == nil {
                        VStack(spacing: 0) {
                            PGHome(service: service, palette: palette) { item in
                                service.selection = item.id
                                detail = item
                            }
                            Divider()
                            Button("Connect native Telegram") { service.prepareTransfer(); nativeTelegram() }.buttonStyle(.link).padding()
                        }.frame(width: narrow ? geo.size.width : 330)
                        Divider()
                    }
                    if let detail {
                        VStack(spacing: 0) {
                            HStack {
                                if narrow {
                                    Button { self.detail = nil; service.selection = nil } label: {
                                        Image(systemName: "chevron.left")
                                    }.buttonStyle(.plain).padding(.leading, 94)
                                }
                                Text(detail.title).font(.headline).lineLimit(1).frame(maxWidth: .infinity)
                            }.frame(height: 50)
                            Divider()
                            PGDetailView(service: service, destination: detail, palette: palette).id(detail.id)
                        }
                    } else if !narrow {
                        Text("Select a chat to start messaging").foregroundColor(palette.secondary)
                            .padding(.vertical, 4).padding(.horizontal, 10)
                            .background(palette.background.opacity(0.65), in: Capsule())
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(LinearGradient(colors: [palette.input, palette.background, palette.accent.opacity(0.08)], startPoint: .topTrailing, endPoint: .bottomLeading))
                    }
                }
            } else {
                VStack(spacing: 0) {
                    PGSignIn(service: service, palette: palette)
                    Button("Continue with Telegram", action: nativeTelegram).buttonStyle(.link).padding(.bottom, 28)
                }
            }
        }.foregroundColor(palette.text).background(palette.background).tint(palette.accent)
        .ignoresSafeArea(.container, edges: .top)
        .preferredColorScheme(palette.dark ? .dark : .light)
        .onChange(of: service.generation) { _ in detail = nil }
    }
}

struct PGSessionDetail: View {
    @ObservedObject var service: PGService
    let generation: UUID
    let destination: PGDestination
    let palette: PGPalette
    var body: some View {
        if service.signedIn && generation == service.generation {
            PGDetailView(service: service, destination: destination, palette: palette)
        }
    }
}
