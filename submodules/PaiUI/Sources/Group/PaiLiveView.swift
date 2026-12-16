import UIKit
import WebKit

/// Watch live (docs/browser.md "The box"): the page a browser task works on, in the box's viewer
/// (`step.live`, `/m/browser/ui/?tab=<id>`), full screen in the app's own web view, never Safari, where he clicks and
/// types himself. The viewer runs without a sign-in of its own, so the box's view pass (`POST /view-pass`, an hour) goes
/// only into this web view's own cookie store (never the app's cookie jar) before the page loads; it keeps nothing after
/// it closes. Only the viewer's paths on pai load in it.
@available(iOS 16.0, *)
@MainActor
enum PaiLiveView {
    /// Where every live view lives on pai.
    static let prefix = "/m/browser/"

    /// Opens step `path`'s live view; throws when the box gives no pass or the path is not the viewer's.
    static func open(_ path: String) async throws {
        guard path.hasPrefix(prefix), !path.contains(".."), let url = URL(string: PaiSecrets.baseURL + path) else {
            throw PaiClientError(message: "This step's live view is not the box's viewer")
        }
        let cookies = try await PaiHost.store.client.viewPass()
        let navigation = UINavigationController(rootViewController: PaiLiveController(url: url, cookies: cookies))
        navigation.modalPresentationStyle = .fullScreen
        guard PaiModal.present(navigation) else { throw PaiClientError(message: "Could not open the live view") }
    }
}

@available(iOS 16.0, *)
private final class PaiLiveController: UIViewController, WKNavigationDelegate {
    private let url: URL
    private let cookies: [HTTPCookie]
    private let webView: WKWebView

    init(url: URL, cookies: [HTTPCookie]) {
        self.url = url
        self.cookies = cookies
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(nibName: nil, bundle: nil)
        webView.navigationDelegate = self
        title = "Live"
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = webView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let store = webView.configuration.websiteDataStore.httpCookieStore
        Task { [webView, url, cookies] in
            for cookie in cookies { await store.setCookie(cookie) }
            webView.load(URLRequest(url: url))
        }
    }

    /// Only the box's viewer pages load here: a link elsewhere is refused.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let target = navigationAction.request.url
        let ours = target?.scheme == url.scheme && target?.host == url.host && target?.port == url.port && target?.path.hasPrefix(PaiLiveView.prefix) == true
        decisionHandler(ours || target?.absoluteString == "about:blank" ? .allow : .cancel)
    }
}
