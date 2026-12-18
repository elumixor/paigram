import AccountContext
import Display
import PaiGlance
import SwiftUI
import UIKit
import WebKit

@available(iOS 16.0, *)
public final class PaiWorkspace: PaiHostedController {
    private let model = WorkspaceModel()

    public init(context: AccountContext, navigation: NavigationController) {
        super.init(context: context)
        self.navigationPresentation = .default
        self.tabBarItem = UITabBarItem(title: "Desk", image: UIImage(systemName: "square.grid.2x2"), selectedImage: UIImage(systemName: "square.grid.2x2.fill"))
        self.host(WorkspaceView(model: model, chat: { [weak navigation] agents, spot in
            guard let navigation else { return }
            PaiGroupChat.open(context: context, navigationController: navigation, agents: agents, spot: spot)
        }, approvals: { [weak navigation] in
            guard let navigation else { return }
            PaiApprovals.open(context: context, navigationController: navigation)
        }, settings: { [weak navigation] in
            navigation?.pushViewController(paiSettingsController(context: context))
        }), placesOverKeyboard: true)
    }

    required public init(coder: NSCoder) { fatalError() }

    public func open(_ url: URL) {
        if url.scheme == "paigram", url.host == "requests" {
            model.section = .requests
        } else if url.scheme == "paigram", url.host == "agents" {
            model.section = .agents
        } else {
            model.section = .messages
            model.full = false
            model.key = DeskThread.url(url).flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems?.first?.value }
            if !PaiAuth.isSignedIn, let target = DeskThread.url(url) { model.load(target) }
            if url.scheme == "paigram" { model.channel = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "channel" })?.value ?? "" }
        }
    }
}

@available(iOS 16.0, *)
private final class WorkspaceModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    enum Section { case messages, agents, requests }
    @Published var section = Section.messages
    @Published var key: String?
    @Published var channel = ""
    @Published var full = false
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
private struct WorkspaceView: View {
    @EnvironmentObject var insets: PaiInsets
    @ObservedObject var model: WorkspaceModel
    let chat: ([String], PaiLink.Spot?) -> Void
    let approvals: () -> Void
    let settings: () -> Void
    @State private var agents = [PaiAgent]()
    @State private var needs = [PaiNeed]()
    @State private var team = [PaiGlance.Member]()
    @State private var plans = false
    @State private var signedIn = PaiAuth.isSignedIn
    @State private var filter = ""

    var body: some View {
        VStack(spacing: 0) {
            Picker("Workspace", selection: $model.section) {
                Text("Messages").tag(WorkspaceModel.Section.messages)
                Text("Agents").tag(WorkspaceModel.Section.agents)
                Text(needs.isEmpty ? "Requests" : "Requests · \(needs.count)").tag(WorkspaceModel.Section.requests)
            }.pickerStyle(.segmented).padding(10)
            if model.section == .messages {
                if signedIn && !model.full {
                    DeskMessages(key: $model.key, channel: $model.channel) { target in
                        model.full = true
                        model.load(target)
                    }
                } else {
                    if signedIn { Button(model.key == nil ? "Back to inbox" : "Back to conversation") { model.full = false }.padding(8) }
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
        .onAppear { sync(); readPlans() }
        .onReceive(NotificationCenter.default.publisher(for: PaiChat.agentsChanged)) { _ in sync() }
        .onReceive(NotificationCenter.default.publisher(for: PaiChat.needsChanged)) { _ in sync() }
        .onReceive(NotificationCenter.default.publisher(for: PaiGlanceSync.updated)) { _ in readPlans() }
        .onReceive(NotificationCenter.default.publisher(for: PaiAuth.didChange)) { _ in sync() }
        .onChange(of: model.section) { _ in sync() }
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

    private func depth(_ agent: PaiAgent) -> CGFloat {
        var parent = agent.parent
        var seen = Set([agent.slug])
        while let slug = parent, seen.count < 5, seen.insert(slug).inserted {
            parent = agents.first { $0.slug == slug }?.parent
        }
        return CGFloat(seen.count - 1) * 14
    }

    private var agentList: some View {
        List {
            HStack {
                Button("Team chat") { chat([], nil) }
                Spacer()
                Picker("View", selection: $plans) {
                    Text("Tree").tag(false)
                    Text("Plans").tag(true)
                }.pickerStyle(.segmented).frame(maxWidth: 170)
            }.buttonStyle(.borderless)
            TextField("Find an agent", text: $filter)
            if agents.isEmpty { Text("No agents loaded. Pull to refresh.").foregroundStyle(.secondary) }
            ForEach(agents.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }) { agent in
                let member = team.first { $0.slug == agent.slug }
                let pending = needs.filter { $0.agent == agent.slug }.count
                VStack(alignment: .leading, spacing: 10) {
                    Button { chat([agent.slug], nil) } label: {
                        HStack {
                            AgentFace(who: .of(agent), size: 40)
                            VStack(alignment: .leading) {
                                Text(agent.name).font(.headline)
                                Text([agent.role, agent.status].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if pending > 0 { Text("\(pending)").font(.caption.bold()).foregroundStyle(.orange).accessibilityLabel("\(pending) requests") }
                            Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if plans {
                        if let goal = member?.doing ?? agent.goal { Text(goal).font(.subheadline) }
                        if let steps = member?.steps, !steps.isEmpty {
                            ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                                Label(step.text, systemImage: step.state == "done" ? "checkmark.circle.fill" : step.state == "now" ? "circle.inset.filled" : "circle")
                                    .font(.subheadline).foregroundColor(step.state == "now" ? .accentColor : .secondary)
                            }
                        } else { Text("No saved steps").font(.caption).foregroundStyle(.secondary) }
                    }
                }.padding(.leading, plans || !filter.isEmpty ? 0 : depth(agent))
            }
        }.listStyle(.plain).refreshable {
            PaiHost.store.refreshAgents()
            PaiGlanceSync.shared.refresh(force: true)
        }
    }

    private var requestList: some View {
        List {
            if needs.contains(where: { $0.isApproval }) {
                Button("Review approvals", action: approvals)
            }
            if needs.isEmpty { Text(PaiChat.needsKnown ? "No pending requests" : "Waiting for Pai…") }
            ForEach(needs) { need in
                if need.kind == "question" && !need.hasRow {
                    DeskAnswer(need: need)
                } else {
                    Button {
                        if need.isApproval { approvals(); return }
                        let spot = need.askId.map(PaiLink.Spot.ask) ?? need.draftId.map(PaiLink.Spot.draft) ?? need.messageId.map(PaiLink.Spot.message)
                        chat(need.agent.map { [$0] } ?? [], spot)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                if let slug = need.agent { AgentFace(who: .of(slug), size: 32) }
                                Text(need.from).font(.headline)
                                Spacer()
                                Text(need.kind.capitalized).font(.caption).foregroundStyle(.secondary)
                            }
                            Text(need.question).foregroundColor(.primary).lineLimit(4)
                            Label(need.isApproval ? "Review" : "Open request", systemImage: "arrow.right.circle").font(.caption)
                        }
                    }
                }
            }
        }.listStyle(.plain).refreshable { PaiHost.store.refreshNeeds() }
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
