import Foundation
import SwiftUI
import UIKit

/// One app's newest build ready to install, as the box serves it (`GET /apps/latest`, keyed by project).
public struct PaiLatestBuild: Decodable, Equatable {
    public let sha: String
    public let installUrl: String
    /// When it became ready, epoch ms.
    public let at: Double

    public init(sha: String, installUrl: String, at: Double) {
        self.sha = sha
        self.installUrl = installUrl
        self.at = at
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sha = (try? c.decodeIfPresent(String.self, forKey: .sha)) ?? ""
        installUrl = try c.decode(String.self, forKey: .installUrl)
        at = (try? c.decodeIfPresent(Double.self, forKey: .at)) ?? 0
    }

    private enum CodingKeys: String, CodingKey { case sha, installUrl, at }
}

/// The commit this build was made from and that commit's time (epoch seconds), written into Info.plist by every build
/// script (`PaiBuildSha`, `PaiBuildAt`). Empty in a build made without them.
public struct PaiBuildStamp: Equatable {
    public let sha: String
    public let at: Double?

    public init(sha: String, at: Double?) {
        self.sha = sha
        self.at = at
    }

    public static let current: PaiBuildStamp = {
        let info = Bundle.main.infoDictionary ?? [:]
        let sha = (info["PaiBuildSha"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        let at = (info["PaiBuildAt"] as? String).flatMap(Double.init)
        return PaiBuildStamp(sha: sha, at: at)
    }()

    /// The latest build is another commit made after this one; a build that does not know its commit takes any.
    public func isOutdated(by latest: PaiLatestBuild) -> Bool {
        guard !sha.isEmpty else { return true }
        guard latest.sha != sha else { return false }
        guard let at else { return true }
        return latest.at > at * 1000
    }
}

/// The "New version ready · Update" bar: shown above every screen while the box has a newer build of this app than the
/// one running, until it is installed. Checked at launch, on coming back to the foreground, on sign-in and on the box's
/// `update.ready` (its event and its push).
@available(iOS 16.0, *)
@MainActor
public final class PaiAppUpdate: ObservableObject {
    public static let shared = PaiAppUpdate()
    /// pai's project slug for this app in `/apps/latest`.
    static let project = "@desk/native/paigram-ios"
    /// On the simulator only: a JSON `/apps/latest` answer to use instead of the box's, to try the bar.
    static let overrideKey = "pai.appsLatestOverride"

    @Published public private(set) var available: PaiLatestBuild?
    private var started = false
    private var keyboardShown = false
    private var checkTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private let client = PaiClient()

    /// At launch; callable from any thread, like `check`.
    public nonisolated static func start() {
        Task { @MainActor in shared.start() }
    }

    /// Asks the box again (its `update.ready` push landed).
    public nonisolated static func check() {
        Task { @MainActor in shared.check() }
    }

    private func start() {
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        let on: (Notification.Name, @escaping @MainActor (PaiAppUpdate) -> Void) -> NSObjectProtocol = { name, action in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if let self { action(self) }
                }
            }
        }
        observers = [
            on(UIApplication.willEnterForegroundNotification) { $0.check() },
            on(PaiAuth.didChange) { $0.check() },
            on(UIResponder.keyboardWillShowNotification) { $0.keyboardShown = true; $0.layout() },
            on(UIResponder.keyboardWillHideNotification) { $0.keyboardShown = false; $0.layout() },
        ]
        check()
    }

    private func check() {
        checkTask?.cancel()
        checkTask = Task { [weak self] in
            guard let self else { return }
            let latest: PaiLatestBuild?
            do { latest = try await self.fetch() } catch { return }
            guard !Task.isCancelled else { return }
            self.available = latest.flatMap { PaiBuildStamp.current.isOutdated(by: $0) ? $0 : nil }
            self.layout()
        }
    }

    /// The newest build of this app, nil when the box has none or he is not signed in; a failed fetch throws.
    private func fetch() async throws -> PaiLatestBuild? {
        #if targetEnvironment(simulator)
        if let stub = UserDefaults.standard.string(forKey: Self.overrideKey), let data = stub.data(using: .utf8) {
            return try JSONDecoder().decode([String: PaiLatestBuild].self, from: data)[Self.project]
        }
        #endif
        guard PaiAuth.isSignedIn else { return nil }
        return try await client.call([String: PaiLatestBuild].self, "/apps/latest")[Self.project]
    }

    /// iOS's Install prompt for the new build.
    func install() {
        guard let latest = available, let url = URL(string: latest.installUrl), let scheme = url.scheme?.lowercased(), scheme == "itms-services" || scheme == "https" else { return }
        UIApplication.shared.open(url)
    }

    // MARK: Window

    private var window: UIWindow?
    private var host: UIHostingController<AnyView>?
    /// The 40 pt capsule with room for its shadow.
    private static let barHeight: CGFloat = 56
    /// Clear of the tab bar and the chat's input panel.
    private static let bottomGap: CGFloat = 64

    private func layout() {
        guard available != nil else {
            window?.isHidden = true
            window = nil
            host = nil
            return
        }
        if window == nil {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
            let created = UIWindow(windowScene: scene)
            created.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
            created.backgroundColor = .clear
            let createdHost = UIHostingController(rootView: AnyView(PaiUpdateBar().environmentObject(self)))
            createdHost.view.backgroundColor = .clear
            created.rootViewController = createdHost
            window = created
            host = createdHost
        }
        guard let window, let host else { return }
        // The window is the bar's own size, so every touch beside it reaches the app.
        let bounds = window.windowScene?.screen.bounds ?? UIScreen.main.bounds
        let bottom = window.windowScene?.windows.first(where: { $0 !== window })?.safeAreaInsets.bottom ?? 34
        let width = min(bounds.width - 32, ceil(host.sizeThatFits(in: CGSize(width: bounds.width, height: Self.barHeight)).width))
        window.frame = CGRect(x: (bounds.width - width) / 2, y: bounds.height - bottom - Self.bottomGap - Self.barHeight, width: width, height: Self.barHeight)
        // Out of the way while typing; back once the keyboard goes.
        window.isHidden = keyboardShown
    }
}

@available(iOS 16.0, *)
private struct PaiUpdateBar: View {
    @EnvironmentObject var update: PaiAppUpdate

    var body: some View {
        Button(action: { update.install() }) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 17, weight: .semibold))
                Text("New version ready")
                    .font(.system(size: 15, weight: .medium))
                Text("·")
                    .font(.system(size: 15, weight: .medium))
                    .opacity(0.7)
                Text("Update")
                    .font(.system(size: 15, weight: .bold))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 16)
            .frame(height: 40)
            .background(Capsule().fill(Color(red: 0.0, green: 0.48, blue: 1.0)))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("New version ready. Update")
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
    }
}
