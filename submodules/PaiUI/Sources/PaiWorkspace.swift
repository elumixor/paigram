import AccountContext
import Display
import PaiGlance
import SwiftUI
import UIKit
import WebKit

@available(iOS 16.0, *)
public final class PaiWorkspace: PaiHostedController {
    private let model = WorkspaceModel()
    private let style: WorkspaceStyle
    public var makeRow: (() -> (any PaiRowRendering)?)? {
        get { style.makeRow }
        set { style.makeRow = newValue }
    }
    public var makeLoadingList: (() -> UIView?)? {
        get { style.makeLoadingList }
        set { style.makeLoadingList = newValue }
    }
    public var showsSearchPlaceholder: Bool { PaiAuth.isSignedIn && !showingDetail }
    public var searching: Bool { model.searching }
    public var query: String {
        get { model.query }
        set { if model.query != newValue { model.query = newValue } }
    }

    public override var hostedBackground: UIColor { presentationData.theme.chatList.backgroundColor }
    public override func presentationDataDidChange() { style.data = presentationData }

    private weak var navigation: NavigationController?
    private let telegram: DeskTelegramNavigation
    public var changed: (() -> Void)?
    public var selected: String { model.selected }
    public var showingDetail: Bool { model.section == .messages && model.key != nil }
    public var canCompose: Bool { PaiAuth.isSignedIn && model.section == .messages && model.key == nil }
    public var openTelegram: (() -> Void)? {
        get { model.openTelegram }
        set { model.openTelegram = newValue }
    }
    public func returnToTop() { model.scrollRequest = UUID() }
    public var channels: [(String, String)] { model.channels }
    public var scopeTitle: String {
        if model.section == .agents { return "Agents" }
        if model.section == .requests { return "Requests" }
        if model.key != nil { return "Conversation" }
        let title = channels.first { $0.0 == model.channel }?.1 ?? "All chats"
        return model.unread ? title + " · Unread" : title
    }

    public func select(_ id: String, unread: Bool = false) {
        telegram.cancel()
        model.source = ""
        model.reply = false
        model.event = nil
        model.key = nil
        model.unread = unread
        model.searching = false
        model.requestFilter = nil
        model.section = id == "agents" ? .agents : id == "requests" ? .requests : .messages
        model.channel = model.section == .messages ? id : ""
        changed?()
    }

    public func goBack() {
        telegram.cancel()
        model.key = nil
        changed?()
    }

    public func search() {
        telegram.cancel()
        if showingDetail { model.key = nil }
        model.searching.toggle()
    }
    public func compose() {
        telegram.cancel()
        guard canCompose else { return }
        showWeb(DeskThread.home)
    }

    private func showWeb(_ target: URL) {
        guard let navigation else { return }
        let controller = PaiHostedController(context: context)
        controller.navigationPresentation = .default
        let browser = WorkspaceModel()
        browser.load(target)
        controller.host(FullMessages(model: browser, back: { [weak navigation] in
            _ = navigation?.popViewController(animated: true)
        }), placesOverKeyboard: true)
        navigation.pushViewController(controller)
    }

    private func showConversation(_ thread: DeskConversation) {
        guard let navigation else { return }
        let name = channels.first { $0.0 == thread.service }?.1 ?? "Messages"
        let controller = DeskConversationController(context: context, navigation: navigation, snapshots: model.snapshots, thread: thread, channelName: name) { [weak self] in
            self?.showWeb(DeskThread.destination(thread.key))
        }
        navigation.pushViewController(controller)
    }

    public init(context: AccountContext, navigation: NavigationController) {
        self.navigation = navigation
        style = WorkspaceStyle(context.sharedContext.currentPresentationData.with { $0 })
        telegram = DeskTelegramNavigation(context: context, navigation: navigation)
        super.init(context: context)
        self.navigationPresentation = .default
        model.notify = { [weak self] in self?.changed?() }
        NotificationCenter.default.addObserver(self, selector: #selector(resetSession), name: PaiAuth.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshBadge), name: PaiChat.needsChanged, object: nil)
        self.host(WorkspaceView(model: model, telegram: telegram,
            conversation: { [weak self] in self?.showConversation($0) },
            full: { [weak self] in self?.showWeb($0) }, chat: { [weak navigation] agents, spot in
            guard let navigation else { return }
            PaiGroupChat.open(context: context, navigationController: navigation, agents: agents, spot: spot)
        }, approvals: { [weak navigation] in
            guard let navigation else { return }
            PaiApprovals.open(context: context, navigationController: navigation)
        }, settings: { [weak navigation] in
            navigation?.pushViewController(paiSettingsController(context: context))
        }).environmentObject(style), placesOverKeyboard: true)
    }

    required public init(coder: NSCoder) { fatalError() }

    @objc private func resetSession() {
        model.snapshots = DeskSnapshots()
        model.key = nil
        model.event = nil
    }

    @objc private func refreshBadge() { changed?() }

    public func open(_ url: URL) {
        select("")
        defer { changed?() }
        if url.scheme == "paigram", url.host == "requests" {
            model.section = .requests
        } else if url.scheme == "paigram", url.host == "agents" {
            model.section = .agents
        } else {
            model.section = .messages
            model.key = DeskThread.url(url).flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems?.first?.value }
            if let key = model.key {
                model.source = DeskThread.source(url, key: key)
                if model.source == "telegram" {
                    model.event = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "event" })?.value
                }
                if !PaiAuth.isSignedIn {
                    if model.source == "telegram" || key.hasPrefix("telegram:") { model.openTelegram?(); return }
                    model.load(DeskThread.destination(key))
                }
            }
            if url.scheme == "paigram" { model.channel = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "channel" })?.value ?? "" }
        }
    }
}

@available(iOS 16.0, *)
private final class WorkspaceModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    enum Section { case messages, agents, requests }
    @Published var snapshots = DeskSnapshots()
    @Published var section = Section.messages
    @Published var key: String?
    @Published var source = ""
    @Published var reply = false
    @Published var event: String?
    @Published var channel = "telegram"
    @Published var unread = false
    @Published var query = ""
    @Published var searching = false {
        didSet { if !searching { query = "" } }
    }
    @Published var requestFilter: String?
    var notify: (() -> Void)?
    var openTelegram: (() -> Void)?
    @Published var scrollRequest = UUID()
    var channels = [("telegram","Telegram"), ("email","Email"), ("whatsapp","WhatsApp"), ("viber","Viber"), ("linkedin","LinkedIn"), ("datovka","Datovka")]
    var selected: String { section == .agents ? "agents" : section == .requests ? "requests" : channel }
    @Published var loading = false
    @Published var failed = false
    private var target = DeskThread.home
    private(set) lazy var web: WKWebView = {
        let view = WKWebView()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.allowsBackForwardNavigationGestures = true
        return view
    }()

    func load(_ url: URL) {
        target = url
        failed = false
        loading = true
        web.load(URLRequest(url: url))
    }

    func retry() { load(target) }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false
        failed = false
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { failed = true; loading = false }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        self.webView(webView, didFailProvisionalNavigation: navigation, withError: error)
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed = true; loading = false }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url, url.scheme == "https" {
            UIApplication.shared.open(url)
        }
        return nil
    }
}

@available(iOS 16.0, *)
private struct DeskInbox: UIViewRepresentable {
    let model: WorkspaceModel
    func makeUIView(context: Context) -> WKWebView { model.web }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

@available(iOS 16.0, *)
private struct FullMessages: View {
    @EnvironmentObject var insets: PaiInsets
    @ObservedObject var model: WorkspaceModel
    let back: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            PaiConversationHeader(back: back) {
                Text("Messages").font(.headline)
            } actions: { EmptyView() }
            if model.failed {
                Spacer()
                Text("Couldn’t load Messages")
                Button("Try again") { model.retry() }.buttonStyle(.bordered)
                Spacer()
            } else {
                DeskInbox(model: model).overlay { if model.loading { ProgressView() } }
            }
        }.padding(.bottom, insets.bottom)
    }
}

@available(iOS 16.0, *)
private struct WorkspaceView: View {
    @EnvironmentObject var insets: PaiInsets
    @EnvironmentObject var style: WorkspaceStyle
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @ObservedObject var model: WorkspaceModel
    let telegram: DeskTelegramNavigation
    let conversation: (DeskConversation) -> Void
    let full: (URL) -> Void
    let chat: ([String], PaiLink.Spot?) -> Void
    let approvals: () -> Void
    let settings: () -> Void
    @State private var failedSends = 0
    @State private var agents = [PaiAgent]()
    @State private var needs = [PaiNeed]()
    @State private var team = [PaiGlance.Member]()
    @State private var expanded = Set<String>()
    @State private var collapsed = Set<String>()
    @State private var expandedRequests = Set<String>()
    @State private var signedIn = PaiAuth.isSignedIn
    var body: some View {
        ScrollViewReader { reader in
            content.onChange(of: model.scrollRequest) { _ in
                withAnimation { reader.scrollTo("scope-start", anchor: .top) }
            }
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            if model.section == .messages {
                if signedIn {
                    DeskMessages(snapshots: model.snapshots, telegram: telegram, key: $model.key, source: $model.source, reply: $model.reply,
                        event: $model.event, channel: $model.channel, openTelegram: { model.openTelegram?() },
                        unread: $model.unread, search: $model.query, conversation: conversation, catalog: { channels in
                            model.channels = channels
                            model.notify?()
                        }, full: full)
                        .id(ObjectIdentifier(model.snapshots))
                } else {
                    if model.failed {
                        Spacer()
                        Text("Couldn’t load Messages")
                        Button("Try again") { model.retry() }.buttonStyle(.bordered)
                        Spacer()
                    } else {
                        DeskInbox(model: model)
                            .overlay { if model.loading { ProgressView() } }
                            .onAppear { if model.web.url == nil && !model.loading { model.retry() } }
                    }
                }
            } else if !signedIn {
                Spacer()
                Button("Sign in to Pai", action: settings).buttonStyle(.borderedProminent)
                Spacer()
            } else if model.section == .agents {
                agentList
            } else {
                requestList
            }
        }
        .padding(.bottom, insets.bottom)
        .tint(Color(uiColor: style.data.theme.list.itemAccentColor))
        .onAppear { sync(); readPlans() }
        .onReceive(PaiHost.store.outbox.$messages) { messages in
            failedSends = messages.filter { $0.failed != nil }.count
        }
        .onReceive(NotificationCenter.default.publisher(for: PaiChat.agentsChanged)) { _ in sync() }
        .onReceive(NotificationCenter.default.publisher(for: PaiChat.needsChanged)) { _ in sync() }
        .onReceive(NotificationCenter.default.publisher(for: PaiGlanceSync.updated)) { _ in readPlans() }
        .onReceive(NotificationCenter.default.publisher(for: PaiAuth.didChange)) { _ in
            sync()
            model.searching = false
            model.notify?()
        }
        .onChange(of: model.section) { _ in sync(); model.searching = false }
        .onChange(of: model.searching) { _ in model.notify?() }

        .onChange(of: model.selected) { _ in model.notify?() }
        .onChange(of: model.key) { _ in model.notify?() }
        .onChange(of: model.unread) { _ in model.notify?() }
    }

    private func sync() {
        signedIn = PaiAuth.isSignedIn
        agents = signedIn ? PaiChat.treeOrder().filter { !$0.isClosed } : []
        needs = signedIn ? PaiChat.needs : []
    }

    private func readPlans() {
        DispatchQueue.global(qos: .utility).async {
            let members = PaiGlanceStore.appGroup()?.glance?.team ?? []
            DispatchQueue.main.async { team = members }
        }
    }

    private func visible(_ agent: PaiAgent) -> Bool {
        if !model.query.isEmpty {
            return (agent.name + " " + (agent.role ?? "")).localizedCaseInsensitiveContains(model.query)
        }
        var parent = agent.parent
        var seen = Set([agent.slug])
        while let slug = parent, seen.insert(slug).inserted {
            if collapsed.contains(slug) { return false }
            parent = agents.first { $0.slug == slug }?.parent
        }
        return true
    }

    private func togglePlan(_ slug: String) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            if !expanded.insert(slug).inserted { expanded.remove(slug) }
        }
    }

    private func requests(_ slug: String?) {
        model.requestFilter = slug
        model.section = .requests
    }

    private var agentList: some View {
        List {
            ZStack(alignment: .trailing) {
                WorkspaceRow(summary: PaiRowSummary(key: "team", title: "Team chat",
                    preview: failedSends > 0 ? "\(failedSends) unsent" : "\(agents.count) agents", failed: failedSends > 0),
                    action: { chat([], nil) }) { size in
                    Image(systemName: "person.3.fill").accessibilityHidden(true).font(.system(size: size * 0.44))
                        .foregroundStyle(.white).frame(width: size, height: size)
                        .background(Color(uiColor: style.data.theme.list.itemAccentColor).gradient, in: Circle())
                }
                Menu {
                    Button { expanded = Set(agents.map(\.slug)); collapsed = [] } label: { Label("Expand all plans", systemImage: "list.bullet.indent") }
                    Button { expanded = [] } label: { Label("Fold plans", systemImage: "list.bullet") }
                    Button { collapsed = [] } label: { Label("Show full tree", systemImage: "point.3.connected.trianglepath.dotted") }
                } label: { Image(systemName: "ellipsis.circle").frame(width: 44, height: 44) }
                    .padding(.trailing, 6).accessibilityLabel("Team options")
            }.workspaceCell().id("scope-start")
            if agents.isEmpty { Text("No agents loaded. Pull to refresh.").foregroundStyle(.secondary) }
            if !model.query.isEmpty && !agents.contains(where: visible) {
                Text("No matching agents").foregroundStyle(.secondary)
            }
            ForEach(agents.filter(visible)) { agent in
                agentRow(agent).workspaceCell()
            }
        }.workspaceList(style).refreshable {
            PaiHost.store.refreshAgents()
            PaiGlanceSync.shared.refresh(force: true)
        }
    }

    private func agentRow(_ agent: PaiAgent) -> some View {
        let slug = agent.slug
        let member = team.first { $0.slug == slug }
        let pending = needs.filter { requestOwner($0) == slug }.count
        let open = expanded.contains(slug)
        let branch = agents.contains { $0.parent == slug && $0.slug != slug }
        let steps = member?.steps ?? []
        let done = steps.filter { $0.state == "done" }.count
        let activity = member?.doing ?? agent.taskTitle ?? agent.goal ?? agent.briefLine
        let role = agent.role ?? ""
        let preview = [agent.isReportedBusy ? "Working" : "", role, activity == role ? "" : activity]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        let summary = PaiRowSummary(key: slug, title: agent.name, preview: preview, milliseconds: agent.lastActive, count: pending)
        return VStack(alignment: .leading, spacing: 0) {
            WorkspaceRow(summary: summary, countLabel: "requests", action: { chat([slug], nil) }) { size in
                AgentFace(who: .of(agent), size: size)
                    .overlay(alignment: .bottomTrailing) {
                        if agent.isReportedBusy {
                            Circle().fill(Color.green).frame(width: 14, height: 14)
                                .overlay(Circle().stroke(Color(uiColor: style.data.theme.chatList.itemBackgroundColor), lineWidth: 2))
                        }
                    }
            }
            .overlay(alignment: .bottomTrailing) {
                if pending > 0 {
                    Button { requests(slug) } label: {
                        Color.clear.frame(width: 54, height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("\(pending) requests from \(agent.name)")
                }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button { togglePlan(slug) } label: { Label(open ? "Hide plan" : "Plan", systemImage: "list.bullet") }
                    .tint(Color(uiColor: style.data.theme.list.itemAccentColor))
                if branch { branchButton(slug) }
            }
            .contextMenu {
                Button { chat([slug], nil) } label: { Label("Message \(agent.name)", systemImage: "bubble.left") }
                Button { togglePlan(slug) } label: { Label(open ? "Hide plan" : "Show plan", systemImage: "list.bullet") }
                if pending > 0 { Button { requests(slug) } label: { Label("Requests (\(pending))", systemImage: "checklist") } }
                if branch { branchButton(slug) }
            }
            if open {
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(done) of \(steps.count) complete").font(.caption).foregroundStyle(.secondary)
                    if let goal = member?.doing ?? agent.goal { Text(goal).font(.subheadline.bold()) }
                    if steps.isEmpty { Text("No saved steps").font(.caption).foregroundStyle(.secondary) }
                    ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                        Label(step.text, systemImage: step.state == "done" ? "checkmark.circle.fill" : step.state == "now" ? "circle.inset.filled" : "circle")
                            .font(.subheadline).foregroundColor(step.state == "now" ? .accentColor : .secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    private func branchButton(_ slug: String) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                if !collapsed.insert(slug).inserted { collapsed.remove(slug) }
            }
        } label: {
            Label(collapsed.contains(slug) ? "Show team" : "Hide team", systemImage: "person.2")
        }
    }

    // Older requests can carry a display name only. Match an unambiguous name for
    // presentation, but never infer a routing or action target from it.
    private func requestOwner(_ need: PaiNeed) -> String? {
        if let slug = need.agent { return slug }
        let matches = agents.filter { $0.name == need.from }
        return matches.count == 1 ? matches.first?.slug : nil
    }

    private func requestFace(_ need: PaiNeed) -> AgentFace.Who {
        if let slug = requestOwner(need) { return .of(slug) }
        return .init(slug: need.from, name: need.from, avatar: nil)
    }

    private func requestPreview(_ text: String) -> String {
        guard text.hasPrefix("$") else { return text }
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let intent = lines.first { line in
            line.count >= 6 && !line.contains("set -") && line.range(of: #"^[a-zA-Z_]+=|^[0-9a-f]{24}"#, options: .regularExpression) == nil && !line.hasPrefix("$") && !line.hasPrefix("set -") &&
                !line.hasPrefix("test ") && !line.hasPrefix("export ") && !line.hasPrefix("cd ") &&
                !line.hasPrefix("umask ") && !line.hasPrefix("trap ") && !line.hasPrefix("tmp=") &&
                !line.hasPrefix("echo ") && !line.hasPrefix("import ") && !line.hasPrefix("from ") && !line.contains("<<")
        }
        return "Run command · " + (intent ?? text)
    }

    private func openRequest(_ need: PaiNeed) {
        if need.isApproval { approvals(); return }
        let spot = need.askId.map(PaiLink.Spot.ask) ?? need.draftId.map(PaiLink.Spot.draft) ?? need.messageId.map(PaiLink.Spot.message)
        chat(need.agent.map { [$0] } ?? [], spot)
    }

    private func expandRequest(_ need: PaiNeed, _ expanded: Bool) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                if !expandedRequests.insert(need.id).inserted { expandedRequests.remove(need.id) }
            }
        } label: { Label(expanded ? "Collapse" : "Read full request", systemImage: expanded ? "chevron.up" : "chevron.down") }
    }

    private var requestList: some View {
        let visible = needs.filter {
            (model.requestFilter == nil || requestOwner($0) == model.requestFilter) &&
            (model.query.isEmpty || ($0.from + " " + $0.question).localizedCaseInsensitiveContains(model.query))
        }
        return List {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    Button { requests(nil) } label: {
                        Image(systemName: "square.grid.2x2.fill").frame(width: 42, height: 42)
                            .background(Color.accentColor.opacity(0.15), in: Circle())
                    }.accessibilityLabel("All requests")
                    ForEach(agents.filter { agent in needs.contains { requestOwner($0) == agent.slug } }) { agent in
                        Button { requests(model.requestFilter == agent.slug ? nil : agent.slug) } label: {
                            AgentFace(who: .of(agent), size: 42).padding(3).overlay(Circle().stroke(model.requestFilter == agent.slug ? Color.accentColor : .clear, lineWidth: 2))
                        }.accessibilityLabel(agent.name).accessibilityAddTraits(model.requestFilter == agent.slug ? .isSelected : [])
                    }
                }.padding(.vertical, 2)
            }.buttonStyle(.borderless).id("scope-start")
            if visible.contains(where: { $0.isApproval }) {
                Button(action: approvals) { Label("Review approvals", systemImage: "key.fill") }
            }
            if visible.isEmpty { Text(!model.query.isEmpty ? "No matching requests" : PaiChat.needsKnown ? "No pending requests" : "Waiting for Pai…") }
            ForEach(visible) { need in
                if need.kind == "question" && !need.hasRow {
                    DeskAnswer(need: need)
                } else {
                    let expanded = expandedRequests.contains(need.id)
                    VStack(alignment: .leading, spacing: 0) {
                        WorkspaceRow(summary: PaiRowSummary(key: need.id, title: need.from,
                            preview: requestPreview(need.question), milliseconds: need.createdAt), action: { openRequest(need) }) { size in
                            AgentFace(who: requestFace(need), size: size)
                                .overlay(alignment: .bottomTrailing) {
                                    Image(systemName: need.isApproval ? "key.fill" : need.draftId != nil ? "doc.text" : need.question.hasPrefix("$") ? "terminal" : "questionmark.bubble")
                                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                                        .frame(width: 22, height: 22).background(Color.accentColor, in: Circle())
                                }
                        }
                        if expanded {
                            Text(verbatim: need.question).textSelection(.enabled).padding()
                        }
                    }
                    .workspaceCell()
                    .swipeActions(edge: .trailing) { expandRequest(need, expanded) }
                    .contextMenu {
                        expandRequest(need, expanded)
                        Button { openRequest(need) } label: { Label("Open request", systemImage: "arrow.up.right") }
                        if let slug = requestOwner(need) {
                            Button { requests(slug) } label: { Label("Only \(need.from)", systemImage: "line.3.horizontal.decrease.circle") }
                        }
                        if let slug = need.agent {
                            Button { chat([slug], nil) } label: { Label("Message \(need.from)", systemImage: "bubble.left") }
                        }
                    }
                }
            }
        }.workspaceList(style).refreshable { PaiHost.store.refreshNeeds() }
    }

}

@available(iOS 16.0, *)
private struct DeskAnswer: View {
    let need: PaiNeed
    @State private var reply = ""
    @State private var busy = false
    @State private var failed = false
    @State private var sent = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(need.from).font(.headline)
            Text(need.question)
            ForEach(need.options, id: \.self) { option in Button(option) { submit(option) } }
            if need.freeText != false {
                TextField("Your answer", text: $reply)
                Button("Send") { submit(reply) }.disabled(reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if sent { Label("Answer sent", systemImage: "checkmark") }
            if failed { Text("Couldn’t send. Check the request and retry.").foregroundColor(.red) }
        }.buttonStyle(.bordered).disabled(busy)
    }
    private func submit(_ text: String) {
        guard !busy else { return }
        busy = true
        failed = false
        Task {
            do {
                try await PaiHost.store.client.answer(need: need.id, text: text)
                sent = true
                PaiHost.store.refreshNeeds()
            } catch { failed = true; busy = false }
        }
    }
}
