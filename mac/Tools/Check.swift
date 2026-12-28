import AppKit
import Combine
import SwiftUI
import UserNotifications

@main
struct Check {
    @MainActor static func checkDock(output: URL?) throws {
        precondition(PGDockBadge.needsTile(.denied, .enabled))
        precondition(PGDockBadge.needsTile(.notDetermined, .enabled))
        precondition(!PGDockBadge.needsTile(.denied, .disabled))
        precondition(!PGDockBadge.needsTile(.authorized, .enabled))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 128, height: 128),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let tile = window.dockTile
        let path = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/Paigram.app/Contents/Resources/Paigram.icns")
        let icon = NSImage(contentsOf: path) ?? NSImage(named: NSImage.applicationIconName)!
        for count in [1, 87, 181, 1000] {
            PGDockBadge.apply(count: count, drawCount: true, tile: tile, icon: icon)
            guard let view = tile.contentView, tile.badgeLabel == nil else { throw PGFailure("Missing custom Dock tile") }
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 256, pixelsHigh: 256, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            bitmap.size = NSSize(width: 128, height: 128)
            view.frame = NSRect(origin: .zero, size: bitmap.size)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            view.draw(view.bounds)
            NSGraphicsContext.restoreGraphicsState()
            if let output {
                try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("dock-\(count).png"))
            }
            var red = 0, white = 0
            for y in 12..<68 {
                for x in 188..<238 {
                    let color = bitmap.colorAt(x: x, y: y)!
                    if color.redComponent > 0.8 && color.greenComponent < 0.45 { red += 1 }
                    if color.greenComponent > 0.95 && color.alphaComponent > 0.95 { white += 1 }
                }
            }
            guard red > 900, white > 50 else { throw PGFailure("Unread count missing from rendered Dock tile") }
        }
        PGDockBadge.apply(count: 87, drawCount: false, tile: tile, icon: icon)
        precondition(tile.contentView == nil && tile.badgeLabel == "87")
        PGDockBadge.apply(count: 87, drawCount: true, tile: tile, icon: icon)
        PGDockBadge.apply(count: 0, drawCount: true, tile: tile, icon: icon)
        precondition(tile.contentView == nil && tile.badgeLabel == nil && !window.isVisible)
        print("Dock badge rendering, authorization changes and clearing passed")
    }

    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let sources = [PGSpace.telegram] + PGSpace.channels
        guard sources.map(\.channel) == ["telegram", "email", "whatsapp", "viber", "linkedin", "datovka"],
              sources.map(\.title) == ["Telegram", "Email", "WhatsApp", "Viber", "LinkedIn", "Datovka"],
              [PGSpace.archive, .muted, .spam].map(\.channel) == ["archived", "muted", "spam"] else {
            throw PGFailure("Unexpected folder label or API identifier.")
        }
        let choices = PGSpace.folders.map { PGFolderChoice(id: .source($0), title: $0.title) } + [
            PGFolderChoice(id: .personal(7), title: "Práce"),
            PGFolderChoice(id: .personal(8), title: "LinkedIn Jobs")
        ]
        for choice in choices {
            precondition(PGFolderChoice.matches(choice.title, in: choices).first == choice)
        }
        for (query, expected) in [("EMAILS", PGSpace.email), (" e-mail ", .email), ("mail", .email),
                                  ("linked in", .linkedin), ("vib", .viber), ("wa", .whatsapp), ("tg", .telegram)] {
            precondition(PGFolderChoice.matches(query, in: choices).first?.id == .source(expected))
        }
        precondition(PGFolderChoice.matches("prace", in: choices).first?.id == .personal(7))
        precondition(PGFolderChoice.matches("linkedin", in: choices).count == 2)
        precondition(PGFolderChoice.matches("", in: choices).isEmpty)
        precondition(PGFolderChoice.matches("https://t.me/example", in: choices).isEmpty)
        for html in ["<IMG SRC='https://example.com/image'>", "<td background=https://example.com/bg>", "url(https://example.com/bg)"] {
            precondition(PGOriginalEmail(html: html, text: nil).hasRemoteImages)
        }
        for html in ["<a href='https://example.com'>Link</a>", "<img src='data:image/png;base64,cG5n'>"] {
            precondition(!PGOriginalEmail(html: html, text: nil).hasRemoteImages)
        }
        if let mode = CommandLine.arguments.dropFirst().first, mode == "live" || mode == "live-folders" {
            try await checkLive(foldersOnly: mode == "live-folders")
            return
        }
        let folder = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let folder { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try checkDock(output: folder)
        let bg = Color(red: 0.095, green: 0.14, blue: 0.19)
        let input = Color(red: 0.13, green: 0.19, blue: 0.25)
        let palette = PGPalette(background: bg, text: .white, secondary: .gray, line: .gray.opacity(0.25),
            input: input, accent: .cyan, selected: .blue, selectedText: .white, incoming: input, outgoing: .blue,
            inText: .white, outText: .white, inLink: .cyan, outLink: .white, dark: true)
        let service = PGService(preview: true)
        service.fixture = mock
        var notifications = 0
        let updates = service.objectWillChange.sink { notifications += 1 }
        defer { updates.cancel() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 660),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        let welcome = PGWelcome(service: service, palette: palette, nativeTelegram: {})
        let root = NSHostingView(rootView: AnyView(welcome))
        window.contentView = root
        @MainActor func render(_ name: String) async throws {
            try await Task.sleep(nanoseconds: 240_000_000)
            root.layoutSubtreeIfNeeded()
            guard !window.isVisible, !window.isKeyWindow, let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) else {
                throw PGFailure("Could not render offscreen.")
            }
            root.cacheDisplay(in: root.bounds, to: rep)
            if let folder {
                try rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
            }
            print("Rendered", name, Int(root.bounds.width), Int(root.bounds.height))
        }
        try await render("initial")
        guard service.space == .all, service.inboxes["telegram"]?.threads.count == 1 else {
            throw PGFailure("Pai-only login did not load the linked Telegram inbox in All Chats.")
        }
        guard notifications > 0 else { throw PGFailure("Loading conversations did not notify the chat list") }
        for (text, destination) in [("emails", PGSpace.email), ("linked in", .linkedin)] {
            welcome.focusFolderSearch.send()
            try await Task.sleep(nanoseconds: 160_000_000)
            guard !window.isVisible, !window.isKeyWindow, let editor = window.firstResponder as? NSTextView else {
                throw PGFailure("Quick Switcher did not focus the offscreen folder search")
            }
            editor.insertText(text, replacementRange: editor.selectedRange())
            try await render("find " + text)
            editor.insertNewline(nil)
            try await render("switch " + text)
            guard service.space == destination else { throw PGFailure("Return did not select " + text) }
        }
        for tab in PGSpace.tabs + [.archive, .all] {
            let previous = notifications
            service.space = tab
            guard notifications > previous else { throw PGFailure("Folder selection did not notify the chat list") }
            try await render(tab.title.lowercased())
        }
        guard let email = service.inboxes["email"]?.threads.first,
              service.inboxes["telegram"]?.threads.count == 1, service.agents.count == 1, service.needs.count == 1 else {
            throw PGFailure("The inbox did not refresh after switching spaces.")
        }
        try await checkFolders(service)
        try await checkIdentities(service)
        try await checkReplies(service, email)
        let generation = service.generation
        root.rootView = AnyView(PGSessionDetail(service: service, generation: generation, destination: .thread(email), palette: palette)
            .background(bg))
        try await render("summary")
        guard service.history[email.id]?.first?.summary != nil else { throw PGFailure("Summary missing.") }
        service.drafts[email.id] = String(repeating: "A longer draft that wraps. ", count: 6)
        service.replyTargets[email.id] = service.history[email.id]?.first
        root.rootView = AnyView(PGSessionDetail(service: service, generation: generation, destination: .thread(email), palette: palette)
            .background(bg).frame(width: 350, height: 480).id("narrow"))
        try await render("reply-narrow")
        root.rootView = AnyView(PGWelcome(service: PGService(preview: false), palette: palette, nativeTelegram: {}))
        try await render("welcome")
    }

    @MainActor static func checkFolders(_ service: PGService) async throws {
        func rows(_ folder: PGSpace) -> [PGConversation] { service.folderData.visible(folder) }
        guard let email = rows(.email).first else { throw PGFailure("Missing fixture email") }
        func included(_ folder: PGSpace) -> Bool { rows(folder).contains { $0.id == email.id } }
        func change(_ flag: PGFlag) {
            let current = email.applying(service.preferences)
            service.configure { $0.toggle(flag, row: current) }
        }
        let all = rows(.all)
        let total = service.folderData.unreadTotal()
        let afterReading = total - Int32(email.unread)
        precondition(total == 13 && service.folderData.unreadTotal(chats: true) == 7)
        precondition(PGFolderData().unreadTotal() == 0)
        precondition(Set(all.map(\.id)).count == all.count && Set(all.map(\.source)) == Set(PGSpace.sources))
        precondition(service.folderData.visible(.all, query: "mIRA").count == 6)
        service.configure { $0.toggleSource(.email) }
        precondition(!included(.all) && included(.email))
        precondition(service.folderData.unreadTotal() == total)
        service.configure { $0.toggleSource(.email) }
        change(.pinned)
        change(.muted)
        precondition(included(.muted) && service.folderData.count(.email) == 0)
        precondition(service.folderData.unreadTotal() == afterReading)
        precondition(service.folderData.unreadTotal(includeMuted: true) == total)
        service.configure { $0.hideMuted = true }
        precondition(!included(.all))
        change(.archived)
        precondition(included(.archive) && !included(.email) && !included(.muted))
        precondition(service.folderData.unreadTotal(includeMuted: true) == afterReading)
        change(.spam)
        precondition(included(.spam) && !included(.archive))
        precondition(service.folderData.unreadTotal(includeMuted: true) == afterReading)
        change(.spam)
        change(.archived)
        change(.muted)
        let otherUnread = service.folderData.count(.whatsapp)
        service.configure { $0.toggleUnread(.email) }
        precondition(included(.email) && !service.preferences.filtersUnread(.all))
        service.markAllRead(.email)
        precondition(!included(.email) && service.folderData.count(.whatsapp) == otherUnread)
        precondition(service.folderData.unreadTotal() == afterReading)
        service.configure { $0.toggleUnread(.email) }
        precondition(included(.email))
        let legacy = Data(#"{"excluded":[],"flags":{},"hideMuted":false,"unreadOnly":true}"#.utf8)
        let prior = try JSONDecoder().decode(PGPreferences.self, from: legacy)
        precondition(prior.filtersUnread(.all) && !prior.filtersUnread(.email))
        service.configure { $0.unreadOnly = true }
        precondition(!included(.all) && included(.email))
        var fresh = email
        fresh.last += 1000
        fresh.unread += 1
        precondition(fresh.applying(service.preferences).unread == 1)
        fresh.unread += 1
        precondition(fresh.applying(service.preferences).unread == 2)
        await service.refreshFolders(initial: false)
        precondition(rows(.email).first?.state.pinned == true && rows(.email).first?.unread == 0)
        precondition(rows(.archive).contains { $0.id == "email:older" })
        let prefs = try JSONDecoder().decode(PGPreferences.self, from: JSONEncoder().encode(service.preferences))
        precondition(prefs == service.preferences)
        let metrics = PGRevealMetrics(rowWidth: 330, actionWidth: PGRevealMetrics.cell * 3)
        precondition(metrics.stage(74) == 0 && metrics.stage(75) == 1 && metrics.stage(225) == 2)
        precondition(metrics.progress(125, index: 2) == 0.5 && metrics.progress(150, index: 2) == 1)
        print("Folder filtering, state restoration, warm refresh and swipe thresholds passed")
    }

    @MainActor static func checkIdentities(_ service: PGService) async throws {
        let agents = service.agents
        let need = service.needs[0]
        precondition(need.owner(in: agents)?.slug == "echo")
        let nameOnly = try JSONDecoder().decode(PGNeed.self, from: Data(#"{"id":"2","from":"Echo","question":"?","kind":"question","options":[],"createdAt":0}"#.utf8))
        precondition(nameOnly.owner(in: agents) == agents[0])
        precondition(nameOnly.owner(in: agents + agents) == nil)
        service.agents = []
        let cold = service.folderData.visible(.requests)[0]
        precondition(cold.destination.agentAvatar == nil)
        service.agents = agents
        let warm = service.folderData.visible(.requests)[0]
        precondition(cold.id == warm.id && cold != warm && warm.destination.agentAvatar == "/avatars/echo.png")
        let image = await service.portrait(for: warm.destination)
        let same = await service.portrait(for: .agent(agents[0]))
        precondition(image != nil && image === same)
        print("Request portraits follow the owner across late loads and share the agent cache")
    }

    @MainActor static func checkReplies(_ service: PGService, _ email: PGInbox.Thread) async throws {
        let signIn = PGReplySession()
        let page = "<script>window.Clerk = { session: { getToken: async () => 'fixture-person' } }</script>"
        for host in ["example.org", "pai.desk.atmagaming.com"] {
            signIn.web.loadHTMLString(page, baseURL: URL(string: "https://" + host + "/link"))
            for _ in 0..<120 where signIn.web.isLoading { try await Task.sleep(nanoseconds: 50_000_000) }
            let token = await signIn.token()
            guard token == (host == "example.org" ? nil : "fixture-person") else { throw PGFailure("Sign-in origin or token mismatch") }
        }
        let history: PGHistory = try await service.read("/phone/messages", ["t":email.key])
        let target = history.messages[0]
        precondition(email.displayTitle == "Mira" && email.title == "Design review")
        precondition(service.inboxes["datovka"]?.threads.first?.canReply == false)
        let whatsapp = service.inboxes["whatsapp"]!.threads.first!
        precondition((try? whatsapp.sendRequest(reply: target, source: nil, text: "hello", attachment: nil, session: "test")) == nil)
        let chat = try JSONDecoder().decode(PGHistory.Message.self, from: Data(#"{"id":"wa-42","channel":"whatsapp","direction":"in","text":"Are we meeting at ten?","at":1788000000000}"#.utf8))
        for isReply in [false, true] {
            let request = try whatsapp.sendRequest(reply: isReply ? chat : nil, source: chat, text: "Yes", attachment: nil, session: "test")
            let body = try JSONDecoder().decode([String:String].self, from: request.httpBody!)
            precondition(request.url?.lastPathComponent == (isReply ? "reply" : "send"))
            precondition(body == (isReply ? ["via": chat.id, "text": "Yes"] : ["channel": "whatsapp", "source": chat.id, "text": "Yes"]))
        }
        var gesture = PGReplyGesture()
        gesture.message = target
        precondition(gesture.move(101, ended: true)?.id == target.id)
        gesture.message = target
        precondition(gesture.move(90, ended: true) == nil && gesture.message == nil)
        let input = " Review this tomorrow? "
        service.drafts[email.id] = input
        service.fixtureReply = { request in
            precondition(request.url?.absoluteString == "https://messages.desk.atmagaming.com/api/threads/email%3Am%2Bx%40example.org%2F42/send")
            let body = try JSONDecoder().decode([String:String].self, from: request.httpBody!)
            precondition(body == ["channel":"email", "source":"3", "text":"Review this tomorrow?"])
            return (Data(#"{"ok":true,"state":"verified"}"#.utf8), 200)
        }
        let fresh = try await service.send(email, reply: nil, source: target, input: input)
        precondition(fresh == .verified && service.drafts[email.id] == nil && service.replyTargets[email.id] == nil)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        try Data("test".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let fileRequest = try email.sendRequest(reply: nil, source: target, text: input, attachment: file, session: "test")
        let json = try JSONSerialization.jsonObject(with: fileRequest.httpBody!) as! [String:Any]
        let files = json["files"] as! [[String:String]]
        precondition(files.first?["b64"] == "dGVzdA==" && files.first?["name"] == file.lastPathComponent)
        service.drafts[email.id] = input
        service.replyTargets[email.id] = target
        var sent = 0
        service.fixtureReply = { request in
            sent += 1
            precondition(request.httpMethod == "POST")
            precondition(request.url?.absoluteString == "https://messages.desk.atmagaming.com/api/threads/email%3Am%2Bx%40example.org%2F42/reply")
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-person")
            let body = try JSONDecoder().decode([String:String].self, from: request.httpBody!)
            precondition(body == ["via":"3", "text":"Review this tomorrow?"])
            return (Data(#"{"ok":true,"state":"verified"}"#.utf8), 200)
        }
        let result = try await service.send(email, reply: target, input: input)
        precondition(result == .verified && sent == 1 && service.drafts[email.id] == nil && service.replyTargets[email.id] == nil)
        service.drafts[email.id] = input
        service.fixtureReply = { _ in (Data(), 401) }
        let expired = try await service.send(email, reply: target, input: input)
        precondition(expired == .signIn && service.drafts[email.id] == input && service.signedIn)
        service.fixtureReply = { _ in (Data(), 502) }
        do {
            _ = try await service.send(email, reply: target, input: input)
            preconditionFailure("Accepted failed reply")
        } catch is PGFailure {}
        precondition(service.drafts[email.id] == input && service.replying.isEmpty)
        service.fixtureReply = { _ in (Data(#"{"ok":true,"state":"unverified"}"#.utf8), 200) }
        let uncertain = try await service.send(email, reply: target, input: input)
        precondition(uncertain == .unverified && service.drafts[email.id] == input)
        service.fixtureReply = { _ in (Data(), 403) }
        let denied = try await service.send(email, reply: target, input: input)
        precondition(denied == .signIn && service.drafts[email.id] == input)
        service.drafts[email.id] = nil
        service.fixtureReply = nil
        print("Sign-in isolation, reply routing, receipts and draft recovery passed with fixtures")
    }

    static func mock(_ path: String, _ query: [String: String]) throws -> Data {
        let channel = query["channel"] ?? "telegram"
        switch path {
        case "/agents":
            return Data(#"[{"slug":"echo","name":"Echo","kind":"agent","avatar":"/avatars/echo.png","status":"working","role":"Research"}]"#.utf8)
        case "/avatars/echo.png":
            return NSImage(systemSymbolName: "person.crop.circle.fill", accessibilityDescription: nil)!.tiffRepresentation!
        case "/needs":
            return Data(#"[{"id":"1","from":"Echo","agent":"echo","question":"Which time works?","kind":"question","options":["Monday"],"createdAt":1788000000000}]"#.utf8)
        case "/phone/messages" where query["t"] != nil:
            return Data(#"{"messages":[{"id":"3","channel":"email","subject":"Design review","fromName":"Mira","direction":"in","text":"Here is the complete message.","summary":"Meet at **10 am** to [review the design](https://example.org/).","at":1788000000000}]}"#.utf8)
        case "/phone/messages" where channel == "email" && query["box"] == "archived":
            return Data(#"{"channels":[],"threads":[{"key":"older","title":"Elena","channel":"email","preview":"Trip itinerary","unread":1,"last":1688000000000,"state":{"archived":true,"spam":false,"muted":false,"pinned":false}}]}"#.utf8)
        case "/phone/messages" where channel == "email":
            return Data(#"{"channels":[],"threads":[{"key":"email:m+x@example.org/42","title":"Design review","correspondent":"Mira","channel":"email","preview":"Design review tomorrow at 10","unread":2,"last":1788000000000}]}"#.utf8)
        case "/phone/messages":
            return Data(#"{"channels":[],"threads":[{"key":"1","title":"Mira","channel":"\#(channel)","preview":"Design review tomorrow at 10","unread":2,"last":1788000000000}]}"#.utf8)
        default: throw PGFailure("Unexpected API path.")
        }
    }

    @MainActor static func checkLive(foldersOnly: Bool) async throws {
        let service = PGService(preview: false, live: true)
        guard service.signedIn else { throw PGFailure("No linked Pai session.") }
        await service.refreshFolders(initial: true)
        let data = service.folderData
        guard data.failures.isEmpty else { throw PGFailure("Failed to refresh " + data.failures.map(\.title).joined(separator: ", ")) }
        print(data.unreadTotal(), "unread messages and requests across", data.unreadTotal(chats: true), "loaded conversations")
        for source in [PGSpace.telegram] + PGSpace.channels {
            let channel = source.channel
            guard let inbox = service.inboxes[channel] else { throw PGFailure("Missing " + channel + " inbox") }
            let rows = data.visible(source)
            print(source.title, inbox.threads.count, "received,", rows.count, "visible,", data.count(source), "unread")
            if foldersOnly { continue }
            if let first = rows.first, case let .thread(thread) = first.destination {
                let history: PGHistory = try await service.read("/phone/messages", ["channel": channel, "t": thread.key])
                print(history.messages.filter { $0.channel == channel }.count, "messages in first thread")
            }
        }
        if foldersOnly { return }
        let agents = service.agents
        var portraits = 0
        for row in data.visible(.requests) {
            if await service.portrait(for: row.destination) != nil { portraits += 1 }
        }
        print(portraits, "request portraits loaded for", data.visible(.requests).count, "requests")
        print(service.inboxes["email"]?.threads.filter { $0.correspondent != nil }.count ?? 0, "email correspondent fields")
        let sessions: PGSessions = try await service.read("/sessions", ["limit": "1"])
        let routines: [PGRoutine] = try await service.read("/routines")
        print(agents.count, "agents,", service.needs.count, "requests,", sessions.live.count, "live sessions,", routines.count, "routines")
    }
}
