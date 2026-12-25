import AppKit
import SwiftUI

@main
struct Check {
    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        if CommandLine.arguments.dropFirst().first == "live" {
            try await checkLive()
            return
        }
        let folder = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let folder { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        let bg = Color(red: 0.095, green: 0.14, blue: 0.19)
        let input = Color(red: 0.13, green: 0.19, blue: 0.25)
        let palette = PGPalette(background: bg, text: .white, secondary: .gray, line: .gray.opacity(0.25),
            input: input, accent: .cyan, selected: .blue, selectedText: .white, incoming: input, outgoing: .blue,
            inText: .white, outText: .white, inLink: .cyan, outLink: .white, dark: true)
        let service = PGService(preview: true)
        service.fixture = mock
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 940, height: 660),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        let root = NSHostingView(rootView: AnyView(PGWelcome(service: service, palette: palette, nativeTelegram: {})))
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
        guard service.space == .telegram, service.inboxes["telegram"]?.threads.count == 1 else {
            throw PGFailure("Pai-only login did not open the linked Telegram inbox.")
        }
        for tab in [PGSpace.agents, .requests, .email, .whatsapp, .more, .telegram] {
            service.space = tab
            try await render(tab.title.lowercased())
        }
        guard let email = service.inboxes["email"]?.threads.first,
              service.inboxes["telegram"]?.threads.count == 1, service.agents.count == 1, service.needs.count == 1 else {
            throw PGFailure("The inbox did not refresh after switching spaces.")
        }
        let generation = service.generation
        root.rootView = AnyView(PGSessionDetail(service: service, generation: generation, destination: .thread(email), palette: palette)
            .background(bg))
        try await render("summary")
        guard service.history[email.id]?.first?.summary != nil else { throw PGFailure("Summary missing.") }
        root.rootView = AnyView(PGWelcome(service: PGService(preview: false), palette: palette, nativeTelegram: {}))
        try await render("welcome")
    }

    static func mock(_ path: String, _ query: [String: String]) throws -> Data {
        let channel = query["channel"] ?? "telegram"
        switch path {
        case "/agents":
            return Data(#"[{"slug":"echo","name":"Echo","kind":"agent","status":"working","role":"Research"}]"#.utf8)
        case "/needs":
            return Data(#"[{"id":"1","from":"Echo","question":"Which time works?","kind":"question","options":["Monday"],"createdAt":1788000000000}]"#.utf8)
        case "/phone/messages" where query["t"] != nil:
            return Data(#"{"messages":[{"id":"3","channel":"email","subject":"Design review","fromName":"Mira","direction":"in","text":"Here is the complete message.","summary":"Meet at **10 am** to [review the design](https://example.org/).","at":1788000000000}]}"#.utf8)
        case "/phone/messages":
            return Data(#"{"channels":[],"threads":[{"key":"1","title":"Mira","channel":"\#(channel)","preview":"Design review tomorrow at 10","unread":2,"last":1788000000000}]}"#.utf8)
        default: throw PGFailure("Unexpected API path.")
        }
    }

    @MainActor static func checkLive() async throws {
        let service = PGService(preview: false, live: true)
        guard service.signedIn else { throw PGFailure("No linked Pai session.") }
        for channel in ["telegram", "email", "whatsapp", "linkedin", "viber", "datovka"] {
            try await service.loadInbox(channel)
            let threads = service.inboxes[channel]?.threads ?? []
            if let first = threads.first {
                let history: PGHistory = try await service.read("/phone/messages", ["channel": channel, "t": first.key])
                print(channel, threads.count, "threads,", history.messages.filter { $0.channel == channel }.count, "messages in first thread")
            } else { print(channel, "empty") }
        }
        try await service.refreshNeeds()
        let agents: [PGAgent] = try await service.read("/agents")
        let sessions: PGSessions = try await service.read("/sessions", ["limit": "1"])
        let routines: [PGRoutine] = try await service.read("/routines")
        print(agents.count, "agents,", service.needs.count, "requests,", sessions.live.count, "live sessions,", routines.count, "routines")
    }
}
