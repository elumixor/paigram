import AppKit
import Combine
import SwiftUI
import UserNotifications
import WebKit

/// The menu bar and both sign-in paths share the same unread count. AppKit can
/// retain badgeLabel even when notification authorization hides it in the Dock.
final class PGDockBadge: NSObject {
    static let shared = PGDockBadge()
    private(set) var count = 0
    private var drawCount = false
    private var checking = false

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
            name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    func update(_ count: Int) {
        let changed = self.count != count
        self.count = count
        if changed || count == 0 { render() }
        if changed { refresh() }
    }

    @objc private func refresh() {
        guard count > 0, !checking else { return }
        checking = true
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let custom = Self.needsTile(settings.authorizationStatus, settings.badgeSetting)
            DispatchQueue.main.async {
                self.checking = false
                self.drawCount = custom
                self.render()
            }
        }
    }

    static func needsTile(_ authorization: UNAuthorizationStatus, _ badges: UNNotificationSetting) -> Bool {
        badges == .enabled && (authorization == .denied || authorization == .notDetermined)
    }

    private func render() {
        Self.apply(count: count, drawCount: drawCount, tile: NSApp.dockTile, icon: NSApp.applicationIconImage)
    }

    static func apply(count: Int, drawCount: Bool, tile: NSDockTile, icon: NSImage?) {
        if drawCount, count > 0, let icon {
            tile.badgeLabel = nil
            let view = (tile.contentView as? PGUnreadTile) ?? PGUnreadTile(frame: NSRect(origin: .zero, size: tile.size))
            view.autoresizingMask = [.width, .height]
            view.icon = icon
            view.count = count
            if tile.contentView !== view { tile.contentView = view }
            view.needsDisplay = true
        } else {
            if tile.contentView is PGUnreadTile { tile.contentView = nil }
            tile.badgeLabel = count > 0 ? String(count) : nil
        }
        tile.display()
    }
}

private final class PGUnreadTile: NSView {
    var icon: NSImage?
    var count = 0

    override func draw(_ dirtyRect: NSRect) {
        icon?.draw(in: bounds)
        let side = min(bounds.width, bounds.height)
        let height = side * 0.30
        let text = NSAttributedString(string: count > 999 ? "999+" : String(count), attributes: [
            .foregroundColor: NSColor.white,
            .font: NSFont.monospacedDigitSystemFont(ofSize: height * 0.65, weight: .medium)
        ])
        let size = text.size()
        let width = max(height, size.width + height * 0.46)
        let badge = NSRect(x: bounds.maxX - width - side * 0.02, y: bounds.maxY - height - side * 0.02,
                           width: width, height: height)
        NSColor.systemRed.setFill()
        NSBezierPath(roundedRect: badge, xRadius: height / 2, yRadius: height / 2).fill()
        text.draw(at: NSPoint(x: badge.midX - size.width / 2, y: badge.midY - size.height / 2))
    }
}

/// Window controls, account switcher and navigation stay fixed while folders scroll.
struct PGTopBarLayout {
    static let height: CGFloat = 34
    static let iconSize = NSSize(width: 14, height: 14)
    let profile, contacts, calls, search, folders: NSRect

    init(width: CGFloat, controlsInset: CGFloat, callsVisible: Bool) {
        let start = controlsInset + 4
        profile = NSMakeRect(start, 3, 28, 28)
        contacts = NSMakeRect(profile.maxX, 3, 28, 28)
        calls = NSMakeRect(contacts.maxX, 3, callsVisible ? 28 : 0, 28)
        search = NSMakeRect(calls.maxX, 3, 28, 28)
        let left = search.maxX + 4
        folders = NSMakeRect(left, 0, max(1, width - left), Self.height)
    }

    /// Keep a full-size hit area around the 14-point artwork.
    static func symbol(_ name: String, color: NSColor) -> NSImage {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 16, weight: .semibold))?
            .withSymbolConfiguration(.preferringMonochrome())
        return NSImage(size: iconSize, flipped: false) { rect in
            guard let image else { return false }
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            let scale = min(rect.width / image.size.width, rect.height / image.size.height)
            let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                                  width: size.width, height: size.height))
            color.setFill()
            rect.fill(using: .sourceIn)
            context.endTransparencyLayer()
            return true
        }
    }
}

/// Only draws material. Telegram owns all input, gestures, text and accessibility.
final class PGChatSurfaces: NSView {
    private let surfaces = (0..<3).map { _ in NSVisualEffectView() }

    override init(frame: NSRect) {
        super.init(frame: frame)
        for surface in surfaces {
            surface.blendingMode = .withinWindow
            surface.material = .popover
            surface.state = .active
            surface.wantsLayer = true
            surface.layer?.masksToBounds = true
            surface.layer?.cornerCurve = .continuous
            surface.isHidden = true
            addSubview(surface)
        }
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func apply(_ frames: [NSRect], tint: NSColor) {
        let color = tint.withAlphaComponent(0.74).cgColor
        for (surface, rect) in zip(surfaces, frames) {
            surface.isHidden = rect.isEmpty
            if rect.isEmpty { continue }
            surface.frame = rect
            surface.layer?.cornerRadius = min(20, rect.height / 2)
            surface.layer?.backgroundColor = color
        }
    }

    static let spacing: CGFloat = 8
    static let button: CGFloat = 40
    static let edge: CGFloat = 10

    func composer(attachment: CGFloat?, action: CGFloat, tint: NSColor) {
        let diameter = min(Self.button, max(0, bounds.height - 10))
        let left = attachment.map { NSRect(x: $0 - diameter / 2, y: 5, width: diameter, height: diameter) } ?? .zero
        let right = NSRect(x: action - diameter / 2, y: 5, width: diameter, height: diameter)
        let start = left.isEmpty ? Self.edge : left.maxX + Self.spacing
        let field = NSRect(x: start, y: 5, width: max(0, right.minX - start - Self.spacing), height: max(0, bounds.height - 10))
        apply([left, field, right], tint: tint)
    }

    var linkedComposer: (attachment: Bool, tint: NSColor)? {
        didSet { needsLayout = true }
    }

    override func layout() {
        super.layout()
        if let linkedComposer {
            let center = Self.edge + Self.button / 2
            composer(attachment: linkedComposer.attachment ? center : nil, action: bounds.width - center, tint: linkedComposer.tint)
        }
    }

    static let inlinePinWidth: CGFloat = 630
    static let titleWidth: CGFloat = 226

    func header(actionsStart: CGFloat, pinned: Bool, tint: NSColor) {
        let height = max(0, bounds.height - 10)
        let end = max(10, actionsStart - 8)
        let titleEnd = min(end, Self.titleWidth + 10)
        let title = NSRect(x: 10, y: 5, width: titleEnd - 10, height: height)
        let pin = NSRect(x: titleEnd + 8, y: 5, width: pinned ? max(0, end - titleEnd - 8) : 0, height: height)
        let actions = NSRect(x: actionsStart, y: 5, width: max(0, bounds.width - actionsStart - 10), height: height)
        apply([title, pin, actions], tint: tint)
    }
}

extension PGSpace {
    // Same SF Symbols and LinkedIn wordmark as ChatListUI's ChatScopeIcon on iOS.
    private var scopeSymbol: String? {
        switch self {
        case .all: return "square.grid.2x2.fill"
        case .telegram: return "paperplane.fill"
        case .agents: return "person.2.fill"
        case .requests: return "checklist"
        case .email: return "envelope.fill"
        case .whatsapp: return "phone.fill"
        case .viber: return "phone.bubble.fill"
        case .datovka: return "building.columns.fill"
        case .linkedin: return nil
        case .muted: return "bell.slash.fill"
        case .spam: return "exclamationmark.shield.fill"
        case .archive: return "archivebox.fill"
        }
    }

    private static let glyphs: NSCache<NSArray, NSImage> = {
        let cache = NSCache<NSArray, NSImage>()
        cache.countLimit = 96
        return cache
    }()

    var avatarBadge: NSImage {
        let key = [NSNumber(value: rawValue), "badge"] as NSArray
        if let image = Self.glyphs.object(forKey: key) { return image }
        let glyph = folderIcon(NSColor(white: 0.32, alpha: 1))
        let image = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { rect in
            NSColor.white.setFill()
            NSBezierPath(ovalIn: rect).fill()
            glyph.draw(in: rect.insetBy(dx: 3, dy: 3))
            return true
        }
        Self.glyphs.setObject(image, forKey: key)
        return image
    }

    func folderIcon(_ color: NSColor) -> NSImage {
        let key = [NSNumber(value: rawValue), color] as NSArray
        if let icon = Self.glyphs.object(forKey: key) { return icon }
        let icon: NSImage
        if let symbol = scopeSymbol {
            icon = PGTopBarLayout.symbol(symbol, color: color)
        } else {
            icon = NSImage(size: PGTopBarLayout.iconSize, flipped: false) { rect in
                let mark = NSAttributedString(string: "in", attributes: [
                    .font: NSFont.systemFont(ofSize: 14, weight: .heavy), .foregroundColor: color
                ])
                mark.draw(at: NSPoint(x: rect.midX - mark.size().width / 2, y: rect.midY - mark.size().height / 2 + 1))
                return true
            }
        }
        Self.glyphs.setObject(icon, forKey: key)
        return icon
    }
}

struct PGPalette {
    let background, text, secondary, line, input, accent, selected, selectedText: Color
    let incoming, outgoing, inText, outText, inLink, outLink: Color
    let dark: Bool
    var fontSize: CGFloat = 13
    var serviceFill = Color.black.opacity(0.28)
    var serviceText = Color.white
    var inTime = Color.secondary
    var outTime = Color.secondary
    var attachIcon = Image(systemName: "paperclip")
    var sendIcon = Image(systemName: "paperplane.fill")
    var replyIcon = Image(systemName: "arrowshape.turn.up.left.fill")
    var dismissIcon = Image(systemName: "xmark")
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
        case .connection: return "person.crop.circle.badge.checkmark"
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
        .task(id: item.destination) {
            let portrait = await service.portrait(for: item.destination)
            if !Task.isCancelled { image = portrait }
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
                    .overlay(alignment: .bottomTrailing) {
                        if [.all, .muted, .archive, .spam].contains(service.space) {
                            Image(nsImage: item.source.avatarBadge)
                                .accessibilityHidden(true)
                        }
                    }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(verbatim: item.destination.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 0)
                        if item.last > 0 {
                            Text(PGRich.time(item.last)).font(.system(size: 12)).foregroundColor(selected ? palette.selectedText : palette.secondary).fixedSize()
                        }
                    }
                    HStack(alignment: .center, spacing: 6) {
                        Text(verbatim: item.preview).accessibilityLabel(item.source.title + ", " + item.preview)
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

/// Render only the selected MIME body. Never share cookies or a script bridge with Desk sign-in.
private struct PGMailWebView: NSViewRepresentable {
    let html: String
    let remoteImages: Bool

    final class Navigation: NSObject, WKNavigationDelegate {
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = action.request.url
            if action.navigationType == .linkActivated, let url,
               ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(action.targetFrame?.isMainFrame == true && url?.absoluteString == "about:blank" ? .allow : .cancel)
        }
    }

    func makeCoordinator() -> Navigation { Navigation() }
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        let images = remoteImages ? "data: https:" : "data:"
        let policy = "default-src 'none'; style-src 'unsafe-inline'; img-src " + images + "; font-src data:; base-uri 'none'; form-action 'none'"
        web.loadHTMLString("""
            <!doctype html><meta charset="utf-8"><meta name="referrer" content="no-referrer">
            <meta http-equiv="Content-Security-Policy" content="\(policy)">
            \(html)
            """, baseURL: nil)
        return web
    }
    func updateNSView(_ web: WKWebView, context: Context) {}
}

private struct PGEmailReader: View {
    let message: PGHistory.Message
    let service: PGService
    @Environment(\.dismiss) private var dismiss
    @State private var original: PGOriginalEmail?
    @State private var canLoadImages = false
    @State private var failed = false
    @State private var attempt = 0
    @State private var remoteImages = false

    var body: some View {
        let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 900, height: 750)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: message.subject ?? "Email").font(.headline).lineLimit(2)
                    HStack {
                        if let sender = message.fromName { Text(verbatim: sender).lineLimit(1) }
                        Text(Date(timeIntervalSince1970: message.at / 1000).formatted())
                    }.font(.callout).foregroundColor(.secondary)
                }
                Spacer()
                if canLoadImages && !remoteImages {
                    Button("Load Remote Images") { remoteImages = true }
                        .help("Load images from the sender’s servers for this email")
                }
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundColor(.secondary)
                }.buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel("Close email")
            }.padding(14)
            Divider()
            Group {
                if let html = original?.html {
                    PGMailWebView(html: html, remoteImages: remoteImages).id(remoteImages)
                } else if let text = original?.text {
                    ScrollView {
                        Text(verbatim: text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding()
                    }
                } else if failed {
                    VStack(spacing: 12) {
                        Text("Couldn’t load the original email.")
                        Button("Try Again") { attempt += 1 }
                    }
                } else {
                    ProgressView("Opening email…")
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: min(840, screen.width - 80), height: min(720, screen.height - 120))
        .task(id: attempt) {
            failed = false
            do {
                let body: PGOriginalEmail = try await service.read("/phone/email", ["id": message.id])
                original = body
                canLoadImages = body.hasRemoteImages
                failed = body.html == nil && body.text == nil
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

private struct PGChatBubble: View {
    let message: PGHistory.Message
    let palette: PGPalette
    let width: CGFloat
    let agent: Bool
    let tail: Bool
    let showActions: Bool
    let reply: (() -> Void)?
    let openEmail: () -> Void

    private var summary: String? {
        guard message.channel == "email" else { return nil }
        return [message.summary, message.digest?.summary, message.excerpt].compactMap { $0 }.first { !$0.isEmpty }
    }
    private var outgoing: Bool { message.direction == "out" }
    private var accent: Color { outgoing ? palette.outLink : palette.inLink }

    @ViewBuilder private var content: some View {
        let reading = summary
        let text = reading ?? message.text
        let excerpt = message.excerpt != nil && message.summary == nil && message.digest?.summary == nil
        if let sender = message.fromName, !sender.isEmpty, !outgoing, agent {
            Text(verbatim: sender).font(.system(size: palette.fontSize, weight: .medium)).foregroundColor(accent)
        }
        if let subject = message.subject, !subject.isEmpty {
            Text(verbatim: subject).font(.system(size: palette.fontSize, weight: .semibold)).textSelection(.enabled)
        }
        if !text.isEmpty {
            Text(reading != nil && excerpt ? AttributedString(text) : PGRich.body(text))
                .font(.system(size: palette.fontSize)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
        if let reading {
            ForEach(Array((message.digest?.actions ?? []).enumerated()), id: \.offset) { _, action in
                if let url = PGRich.safe(action.url), url.scheme == "https", !reading.contains(action.url) {
                    Link(action.label, destination: url).font(.system(size: palette.fontSize, weight: .medium))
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
    }

    private func action(_ icon: String, _ label: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: icon).foregroundColor(palette.serviceText).frame(width: 28, height: 28)
                .background(palette.serviceFill, in: Circle())
        }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    private var actions: some View {
        HStack(spacing: 5) {
            if message.channel == "email" { action("envelope.open.fill", "Open original email", perform: openEmail) }
            if let reply { action("arrowshape.turn.up.left.fill", "Reply", perform: reply) }
        }.fixedSize().opacity(showActions ? 1 : 0).allowsHitTesting(showActions)
    }

    private var bubble: some View {
        VStack(alignment: .leading, spacing: 3) { content }
            .font(.system(size: palette.fontSize))
            .foregroundColor(outgoing ? palette.outText : palette.inText).tint(accent)
            .padding(.trailing, 54)
            .overlay(alignment: .bottomTrailing) {
                Text(Date(timeIntervalSince1970: message.at / 1000), style: .time)
                    .font(.system(size: 11)).foregroundColor(outgoing ? palette.outTime : palette.inTime)
                    .fixedSize()
            }
            .padding(.leading, outgoing ? 11 : 17).padding(.trailing, outgoing ? 17 : 11)
            .padding(.vertical, 7).frame(minHeight: 36)
            .background {
                #if PAIGRAM_DEV
                RoundedRectangle(cornerRadius: 18).fill(outgoing ? palette.outgoing : palette.incoming)
                #else
                PGNativeBubble(incoming: !outgoing, tail: tail).allowsHitTesting(false)
                #endif
            }
            .contentShape(Rectangle())
    }

    var body: some View {
        HStack(spacing: 0) {
            if outgoing { Spacer(minLength: 0) }
            HStack(spacing: 7) {
                if outgoing { actions }
                bubble.layoutPriority(-1)
                if !outgoing { actions }
            }.frame(maxWidth: min(610 + (message.channel == "email" ? 68 : 35), width - 18),
                    alignment: outgoing ? .trailing : .leading)
            if !outgoing { Spacer(minLength: 0) }
        }.padding(.horizontal, 9)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { reply?() }
    }
}

struct PGReplyGesture {
    static let threshold: CGFloat = 100
    var message: PGHistory.Message?
    var offset: CGFloat = 0

    mutating func move(_ distance: CGFloat, ended: Bool) -> PGHistory.Message? {
        let triggered = distance > Self.threshold
        if ended {
            defer { self = PGReplyGesture() }
            return triggered ? message : nil
        }
        if triggered && offset <= Self.threshold {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .drawCompleted)
        }
        offset = min(max(0, distance), 120)
        return nil
    }
}

private struct PGTimeline: View {
    let messages: [PGHistory.Message]
    let palette: PGPalette
    let agent: Bool
    let reply: ((PGHistory.Message) -> Void)?
    let service: PGService
    @State private var reading: PGHistory.Message?
    @State private var atEnd = true
    @State private var hovered: PGHistory.Message?
    @State private var swipe = PGReplyGesture()

    private func move(_ distance: CGFloat, ended: Bool) {
        if let selected = swipe.move(distance, ended: ended) {
            // Finish laying out the row before the reply preview resizes the timeline.
            DispatchQueue.main.async { reply?(selected) }
        }
    }

    private func dateLabel(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) {
            #if PAIGRAM_DEV
            return "Today"
            #else
            return strings().dateToday
            #endif
        }
        let current = Calendar.current.isDate(day, equalTo: Date(), toGranularity: .year)
        return day.formatted(Date.VerbatimFormatStyle(
            format: current ? "\(day: .twoDigits) \(month: .wide)" : "\(day: .twoDigits) \(month: .wide) \(year: .defaultDigits)",
            locale: .current, timeZone: .current, calendar: .current))
    }

    private func endsGroup(_ index: Int) -> Bool {
        guard index + 1 < messages.count else { return true }
        let current = messages[index], next = messages[index + 1]
        return current.direction != next.direction || current.fromName != next.fromName || next.at - current.at > 600_000 ||
            !Calendar.current.isDate(Date(timeIntervalSince1970: current.at / 1000), inSameDayAs: Date(timeIntervalSince1970: next.at / 1000))
    }

    private func row(_ message: PGHistory.Message, index: Int, width: CGFloat) -> some View {
        let offset = swipe.message?.id == message.id ? swipe.offset : 0
        return PGChatBubble(message: message, palette: palette, width: width, agent: agent, tail: endsGroup(index),
                            showActions: hovered?.id == message.id && swipe.message == nil,
                            reply: reply.map { callback in { callback(message) } }, openEmail: { reading = message })
        .offset(x: -offset)
        .overlay(alignment: .trailing) {
            if offset > 0 {
                Image(systemName: "arrowshape.turn.up.left.fill")
                    .foregroundColor(palette.serviceText).frame(width: 32, height: 32)
                    .background(palette.serviceFill, in: Circle()).padding(.trailing, 12)
                    .opacity(min(1, offset / PGReplyGesture.threshold)).allowsHitTesting(false)
            }
        }
        .onHover { inside in
            if inside { hovered = message } else if hovered?.id == message.id { hovered = nil }
        }
        // A mouse drag can also select text. Leave the text under the cursor until release.
        .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded { drag in
            let distance = -drag.translation.width
            if distance > PGReplyGesture.threshold, distance > abs(drag.translation.height) { reply?(message) }
        })
    }

    var body: some View {
        GeometryReader { geo in
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                            let day = Date(timeIntervalSince1970: message.at / 1000)
                            if index == 0 || !Calendar.current.isDate(day, inSameDayAs: Date(timeIntervalSince1970: messages[index-1].at / 1000)) {
                                Text(dateLabel(day)).font(.system(size: palette.fontSize, weight: .medium))
                                    .foregroundColor(palette.serviceText).padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(palette.serviceFill, in: Capsule()).padding(.vertical, 2)
                            }
                            row(message, index: index, width: geo.size.width).id(message.id)
                        }
                        Color.clear.frame(height: 1).id("end").onAppear { atEnd = true }.onDisappear { atEnd = false }
                    }.padding(.vertical, 10).frame(minHeight: geo.size.height, alignment: .bottom)
                    #if !PAIGRAM_DEV
                    .background(PGReplySwipe(hovered: hovered, reply: reply, begin: {
                        swipe.message = $0
                    }, move: move))
                    #endif
                }
                .onAppear { DispatchQueue.main.async { reader.scrollTo("end", anchor: .bottom) } }
                .onChange(of: geo.size.height) { _ in
                    if atEnd { reader.scrollTo("end", anchor: .bottom) }
                }
                .onChange(of: messages.last?.id) { _ in
                    if atEnd || messages.last?.direction == "out" {
                        withAnimation(.easeOut(duration: 0.18)) { reader.scrollTo("end", anchor: .bottom) }
                    }
                }
            }
        }
        .sheet(item: $reading) { message in
            PGEmailReader(message: message, service: service)
        }
    }
}

private struct PGComposerBackground: NSViewRepresentable {
    let attachment: Bool
    let tint: Color
    func makeNSView(context: Context) -> PGChatSurfaces { PGChatSurfaces(frame: .zero) }
    func updateNSView(_ view: PGChatSurfaces, context: Context) {
        view.linkedComposer = (attachment, NSColor(tint))
    }
}

private struct PGComposer: View {
    @Binding var text: String
    let placeholder: String
    let palette: PGPalette
    let busy: Bool
    var attach: (() -> Void)? = nil
    var focus: FocusState<Bool>.Binding? = nil
    let send: () -> Void
    @FocusState private var localFocus: Bool

    var body: some View {
        let disabled = busy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let side = PGChatSurfaces.button
        HStack(alignment: .bottom, spacing: PGChatSurfaces.spacing) {
            if let attach {
                Button(action: attach) { palette.attachIcon.frame(width: side, height: side).contentShape(Circle()) }
                    .foregroundColor(palette.secondary).help("Attach file").accessibilityLabel("Attach file")
            }
            TextField(placeholder, text: $text, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: palette.fontSize)).lineLimit(1...7)
                .focused(focus ?? $localFocus)
                .padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: side)
                .onSubmit { if !disabled { send() } }
            if busy {
                ProgressView().controlSize(.small).frame(width: side, height: side)
            } else {
                Button(action: send) { palette.sendIcon.frame(width: side, height: side).contentShape(Circle()) }
                    .foregroundColor(palette.accent).help("Send").accessibilityLabel("Send")
                    .disabled(disabled).opacity(disabled ? 0.5 : 1)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, PGChatSurfaces.edge).padding(.vertical, 5)
        .background(PGComposerBackground(attachment: attach != nil, tint: palette.background))
    }
}

private struct PGCommand: Identifiable {
    let title: String
    let detail: String
    let run: () -> Void
    var id: String { title }
}

private struct PGReplySignIn: NSViewRepresentable {
    let session: PGReplySession
    func makeNSView(context: Context) -> WKWebView { session.web }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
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
    @State private var authorizing = false
    @FocusState private var composerFocused: Bool
    @State private var attachment: URL?
    @State private var target: PGHistory.Message?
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
            case .connection: return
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

    private var replyAction: ((PGHistory.Message) -> Void)? {
        guard case .thread(let thread) = destination, thread.canReply, !service.replying.contains(thread.id) else { return nil }
        return { selectReply($0); composerFocused = true }
    }

    private func selectReply(_ message: PGHistory.Message?) {
        target = message
        service.replyTargets[destination.id] = message
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        attachment = url
        service.attachments[destination.id] = url
        composerFocused = true
    }

    private func sendMessage(_ thread: PGInbox.Thread) {
        let message = target
        let source = messages.last
        let file = attachment
        let input = draft
        let generation = service.generation
        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !service.replying.contains(thread.id) else { return }
        service.replyNotice[thread.id] = nil
        Task { @MainActor in
            do {
                let result = try await service.send(thread, reply: message, source: source, attachment: file, input: input)
                guard service.generation == generation else { return }
                if result == .signIn {
                    if service.replySession == nil { service.replySession = PGReplySession() }
                    authorizing = true
                    return
                }
                if result == .verified, draft == input { draft = ""; attachment = nil; selectReply(nil) }
                service.replyNotice[thread.id] = result == .verified ? nil : "Delivery unknown. Check the conversation before resending."
                refreshKey += 1
            } catch is CancellationError {
            } catch {
                guard service.generation == generation else { return }
                service.replyNotice[thread.id] = (error as? PGFailure)?.errorDescription ?? "Delivery unknown. Check the conversation before resending."
            }
        }
    }

    private func accessory(icon: Image, title: String, detail: String?, action: String, dismiss: @escaping () -> Void) -> some View {
        HStack(spacing: PGChatSurfaces.spacing) {
            icon.frame(width: 40).foregroundColor(palette.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).fontWeight(.medium).foregroundColor(palette.accent)
                if let detail { Text(verbatim: detail) }
            }.font(.system(size: palette.fontSize)).lineLimit(1)
            Spacer(minLength: 0)
            Button(action: dismiss) { palette.dismissIcon.frame(width: 40, height: 40).contentShape(Circle()) }
                .buttonStyle(.plain).help(action).accessibilityLabel(action)
        }.padding(.horizontal, 10).padding(.vertical, 2).background(palette.background)
    }

    @ViewBuilder private func threadComposer(_ thread: PGInbox.Thread) -> some View {
        if thread.canReply {
            let busy = service.replying.contains(thread.id)
            VStack(spacing: 0) {
                if let notice = service.replyNotice[thread.id] {
                    Button(notice) { service.replyNotice[thread.id] = nil }
                        .buttonStyle(.plain).font(.callout).padding(8).background(palette.background, in: Capsule())
                }
                if let target {
                    let sender = target.direction == "out" ? "You" : target.fromName ?? thread.displayTitle
                    let preview = [target.subject, PGRich.preview(target.text), target.parts?.first?.name]
                        .compactMap { $0 }.first { !$0.isEmpty } ?? "Message"
                    accessory(icon: palette.replyIcon, title: sender, detail: preview, action: "Cancel reply") {
                        selectReply(nil)
                        composerFocused = true
                    }
                }
                if let attachment {
                    accessory(icon: palette.attachIcon, title: attachment.lastPathComponent, detail: nil, action: "Remove attachment") {
                        self.attachment = nil
                        service.attachments[thread.id] = nil
                    }
                }
                PGComposer(text: $draft, placeholder: "Write a message…", palette: palette, busy: busy,
                           attach: thread.canAttach ? chooseFile : nil, focus: $composerFocused) {
                    sendMessage(thread)
                }
            }
            .disabled(busy || (target == nil && messages.isEmpty))
            .onChange(of: busy) { active in
                // A new detail view may have opened while the original view was awaiting its receipt.
                if !active {
                    draft = service.drafts[thread.id] ?? ""
                    attachment = service.attachments[thread.id]
                    target = service.replyTargets[thread.id]
                }
            }
            .sheet(isPresented: $authorizing) {
                if let session = service.replySession {
                    VStack {
                        HStack {
                            Button("Cancel") { authorizing = false }.keyboardShortcut(.cancelAction)
                            Spacer()
                            Text("Sign in to send messages").font(.headline)
                            Spacer()
                            Button("Reload") { session.load() }
                        }.padding()
                        PGReplySignIn(session: session)
                    }.frame(width: 370, height: 490)
                    .task {
                        while !Task.isCancelled {
                            if await session.token() != nil {
                                authorizing = false
                                return
                            }
                            try? await Task.sleep(nanoseconds: 500_000_000)
                        }
                    }
                }
            }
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
            PGTimeline(messages: messages, palette: palette, agent: isAgent, reply: replyAction, service: service)
        } else {
            Spacer()
            if !loaded && error == nil { ProgressView().controlSize(.small) }
            if loaded { Text("No messages").padding(8).background(palette.background, in: Capsule()) }
            Spacer()
        }
        if isAgent {
            PGComposer(text: $draft, placeholder: "Message " + destination.title, palette: palette, busy: sending) { sendAgent(agent) }
        } else if case let .thread(thread) = destination {
            threadComposer(thread)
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
                case .connection(let space): Link("Manage Accounts", destination: space.accountsURL)
                case .controls: controls
                case .thread: conversation(false)
                case .agent: conversation(true)
                case .request(let n, _): request(n)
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
            attachment = service.attachments[destination.id]
            target = service.replyTargets[destination.id]
            messages = service.history[destination.id] ?? renderLog(service.logs[destination.id] ?? [])
        }
        .onChange(of: draft) { value in
            service.drafts[destination.id] = value
        }
        .task(id: String(service.signedIn) + String(refreshKey)) {
            while service.signedIn && !Task.isCancelled {
                if !older { await load() }
                do { try await Task.sleep(nanoseconds: 12_000_000_000) } catch { break }
            }
        }
    }
}

private struct PGLinkedFolders: View {
    @ObservedObject var service: PGService
    let palette: PGPalette
    let settings: () -> Void
    let search: () -> Void
    let selected: () -> Void
    @Namespace private var tabs

    var body: some View {
        let data = service.folderData
        let space = service.space
        HStack(spacing: 6) {
            Button(action: settings) {
                Image(systemName: "person.crop.circle.fill").resizable().frame(width: 14, height: 14)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Pai controls").accessibilityLabel("Pai controls")
            Button(action: search) {
                Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .medium))
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Search").accessibilityLabel("Search")
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 20) {
                        ForEach(PGSpace.folders + [.archive]) { tab in
                            Button {
                                selected()
                                withAnimation(.easeOut(duration: 0.18)) { service.space = tab }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(nsImage: tab.folderIcon(NSColor(tab == space ? palette.accent : palette.secondary)))
                                        .accessibilityHidden(true)
                                    Text(tab.title).font(.system(size: 14))
                                }.frame(height: PGTopBarLayout.height)
                                    .overlay(alignment: .bottom) {
                                        if tab == space {
                                            Capsule().fill(palette.accent).frame(height: 2).matchedGeometryEffect(id: "tab", in: tabs)
                                        }
                                    }
                            }.buttonStyle(.plain).foregroundColor(tab == space ? palette.accent : palette.secondary)
                            .accessibilityAddTraits(tab == space ? .isSelected : [])
                            .contextMenu {
                                if PGSpace.channels.contains(tab) {
                                    Toggle("Unread Only", isOn: Binding(get: { service.preferences.filtersUnread(tab) },
                                        set: { _ in service.configure { $0.toggleUnread(tab) } }))
                                    Button("Mark All as Read") { service.markAllRead(tab) }
                                        .disabled(!data.visible(tab).contains { $0.unread > 0 })
                                    Link("Manage Accounts", destination: tab.accountsURL)
                                }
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
                }.onChange(of: space) { tab in
                    withAnimation(.easeOut(duration: 0.18)) { reader.scrollTo(tab) }
                }
            }.fixedSize(horizontal: false, vertical: true)
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 10)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 10)
                }
            }
        }
        .padding(.leading, 88).padding(.trailing, 24)
        .frame(height: PGTopBarLayout.height)
    }
}

/// Before Telegram authorization there is no AccountContext. Reuse the same folder data and actions.
struct PGHome: View {
    @ObservedObject var service: PGService
    let palette: PGPalette
    let searchFocus: FocusState<Bool>.Binding
    let open: (PGDestination) -> Void
    @State private var search = ""

    private func select(_ id: PGFolderChoice.ID) {
        guard case let .source(space) = id else { return }
        service.space = space
        search = ""
        searchFocus.wrappedValue = false
    }
    var body: some View {
        let data = service.folderData
        let space = service.space
        let matches = PGFolderChoice.matches(search, in: (PGSpace.folders + [.archive]).map {
            PGFolderChoice(id: .source($0), title: $0.title)
        })
        let list = data.visible(space, query: search).sorted {
            if $0.canOrganize != $1.canOrganize { return !$0.canOrganize }
            if $0.state.pinned != $1.state.pinned { return $0.state.pinned }
            return $0.last > $1.last
        }
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundColor(palette.secondary)
                TextField("Search", text: $search).textFieldStyle(.plain).focused(searchFocus)
                    .onSubmit { if let first = matches.first { select(first.id) } }
                Button { search = ""; searchFocus.wrappedValue = false } label: {
                    Image(systemName: "xmark.circle.fill")
                }.buttonStyle(.plain).accessibilityLabel("Close search")
            }.padding(.horizontal, 12).frame(height: 30).background(palette.input, in: Capsule()).padding(10)
                .frame(height: searchFocus.wrappedValue || !search.isEmpty ? 50 : 0).clipped()
                .onExitCommand { search = ""; searchFocus.wrappedValue = false }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(matches, id: \.id) { choice in
                        if case let .source(tab) = choice.id {
                            Button { select(choice.id) } label: {
                                HStack(spacing: 10) {
                                    Image(nsImage: tab.folderIcon(NSColor(palette.secondary)))
                                    Text(choice.title)
                                }.padding(.horizontal, 18).frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                    if search.isEmpty, let connection = data.connectionRow(space) {
                        PGRow(item: connection, service: service, palette: palette, selected: false) {
                            NSWorkspace.shared.open(space.accountsURL)
                        }
                    } else if matches.isEmpty && list.isEmpty {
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
            .onChange(of: space) { _ in search = "" }
            .task(id: space) { await service.loadBox(space) }
        }.foregroundColor(palette.text).background(palette.background).ignoresSafeArea(.container, edges: .top)
    }
}

/// Pai can read linked conversations before any native Telegram account exists.
struct PGWelcome: View {
    @ObservedObject var service: PGService
    let palette: PGPalette
    let nativeTelegram: () -> Void
    let focusFolderSearch = PassthroughSubject<Void, Never>()
    @FocusState private var searchFocused: Bool
    @State private var detail: PGDestination?

    var body: some View {
        GeometryReader { geo in
            let narrow = geo.size.width < 670
            if service.signedIn {
                VStack(spacing: 0) {
                    PGLinkedFolders(service: service, palette: palette, settings: {
                        service.selection = PGDestination.controls.id
                        detail = .controls
                    }, search: { focusFolderSearch.send() }, selected: {
                        searchFocused = false
                        if narrow || detail == .controls { service.selection = nil; detail = nil }
                    }).onReceive(focusFolderSearch) {
                        if narrow { service.selection = nil; detail = nil }
                        DispatchQueue.main.async { searchFocused = true }
                    }
                    Divider()
                    HStack(spacing: 0) {
                        if !narrow || detail == nil {
                            VStack(spacing: 0) {
                                PGHome(service: service, palette: palette, searchFocus: $searchFocused) { item in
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
                                        }.buttonStyle(.plain).padding(.leading, 14)
                                    }
                                    Text(detail.title).font(.headline).lineLimit(1).frame(maxWidth: .infinity)
                                }.frame(height: 50)
                                Divider()
                                PGDetailView(service: service, destination: detail, palette: palette).id(detail.id)
                                    #if !PAIGRAM_DEV
                                    .background(PGWallpaper().allowsHitTesting(false))
                                    #endif
                            }
                        } else if !narrow {
                            Text("Select a chat to start messaging").foregroundColor(palette.secondary)
                                .padding(.vertical, 4).padding(.horizontal, 10)
                                .background(palette.background.opacity(0.65), in: Capsule())
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(LinearGradient(colors: [palette.input, palette.background, palette.accent.opacity(0.08)], startPoint: .topTrailing, endPoint: .bottomLeading))
                        }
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
        .task(id: service.signedIn ? service.generation : nil) {
            guard service.signedIn else { return }
            var initial = service.inboxes.isEmpty
            while !Task.isCancelled {
                await service.refreshFolders(initial: initial)
                initial = false
                do { try await Task.sleep(nanoseconds: 45_000_000_000) } catch { break }
            }
        }
        .onChange(of: service.generation) { _ in detail = nil }
        #if !PAIGRAM_DEV
        .onAppear { updateDock(service.folderData.unreadTotal()) }
        .onChange(of: service.folderData.unreadTotal()) { updateDock($0) }
        #endif
    }

    private func updateDock(_ count: Int32) {
        guard service.standalone else { return }
        PGDockBadge.shared.update(Int(count))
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
