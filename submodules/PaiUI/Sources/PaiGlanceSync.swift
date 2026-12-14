import Foundation
import UIKit
import UserNotifications
import WatchConnectivity
import WidgetKit
import PaiGlance

/// Keeps the glance fresh for the other surfaces while the app runs: the app group's snapshot (which the
/// home-screen widget shows), the usage alerts, and the watch, which gets the box's address and token plus the
/// latest glance through WatchConnectivity and answers questions through the phone when the box is out of reach.
public final class PaiGlanceSync: NSObject, WCSessionDelegate {
    public static let shared = PaiGlanceSync()

    private var started = false
    private var lastFetch: Date?
    private var fetching = false
    private var observers: [NSObjectProtocol] = []
    /// The app group's files are read and written here, never on the main thread.
    private let io = DispatchQueue(label: "pai.glance", qos: .utility)

    /// Touched only on `io`.
    private lazy var store: PaiGlanceStore? = PaiGlanceStore.appGroup()

    private var config: PaiGlanceConfig? {
        PaiAuth.token.map { PaiGlanceConfig(baseURL: PaiSecrets.baseURL, token: $0) }
    }

    /// Starts once (at launch); after that, a sign-in or out only refreshes.
    public func start() {
        DispatchQueue.main.async {
            if !self.started {
                self.started = true
                if WCSession.isSupported() {
                    WCSession.default.delegate = self
                    self.io.async { WCSession.default.activate() }
                }
                let center = NotificationCenter.default
                self.observers = [UIApplication.didBecomeActiveNotification, PaiChat.needsChanged, PaiChat.usageChanged].map { name in
                    center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
                }
            }
            self.refresh(force: true)
        }
    }

    /// Fetches a glance (at most once a minute unless forced) and hands it to the widget, the alerts and the watch.
    public func refresh(force: Bool = false) {
        guard let config else {
            sendToWatch(glance: nil)
            WidgetCenter.shared.reloadAllTimelines()
            return
        }
        if fetching || (!force && (lastFetch.map { Date().timeIntervalSince($0) < 60 } ?? false)) {
            return
        }
        fetching = true
        lastFetch = Date()
        PaiGlanceLiveSource(config: config).glance { [weak self] result in
            guard case let .success(fresh) = result else {
                DispatchQueue.main.async { self?.fetching = false }
                return
            }
            guard let self else { return }
            self.io.async {
                let store = self.store
                let previous = store?.glance
                let glance = store?.saveGlance(fresh) ?? fresh.keepingWindows(of: previous)
                let crossings = store?.crossings(in: glance) ?? []
                DispatchQueue.main.async {
                    self.fetching = false
                    PaiPerf.first("glance.saved")
                    PaiUsageAlerts.post(crossings)
                    if previous.map({ !Self.sameContent($0, glance) }) ?? true {
                        WidgetCenter.shared.reloadAllTimelines()
                    }
                    self.sendToWatch(glance: glance)
                }
            }
        }
    }

    /// Reads the stored glance off the main thread and sends it to the watch.
    private func sendStoredToWatch() {
        io.async {
            let glance = self.store?.glance
            DispatchQueue.main.async { self.sendToWatch(glance: glance) }
        }
    }

    /// Two glances that look the same on the widget: the fetch time aside.
    private static func sameContent(_ lhs: PaiGlance, _ rhs: PaiGlance) -> Bool {
        lhs.windows.map { Int($0.percent) } == rhs.windows.map { Int($0.percent) } && Int(lhs.todayUsd) == Int(rhs.todayUsd)
            && lhs.running == rhs.running && lhs.needs == rhs.needs && lhs.agents.map(\.slug) == rhs.agents.map(\.slug)
    }

    // MARK: - Watch

    private func sendToWatch(glance: PaiGlance?) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        var context: [String: Any] = [:]
        if let config, let data = try? JSONEncoder().encode(config) {
            context["config"] = data
        }
        if let glance, let data = PaiGlanceStore.encode(glance) {
            context["glance"] = data
        }
        try? session.updateApplicationContext(context)
    }

    public func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async { self.sendStoredToWatch() }
    }

    public func sessionDidBecomeInactive(_ session: WCSession) {}

    public func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    public func sessionWatchStateDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.sendStoredToWatch() }
    }

    // MARK: - Watch key

    private static let watchKeyDefault = "pai.watch.key"
    private static let watchNameDefault = "pai.watch.name"

    /// A watch with Paigram on it, paired with this phone: what Add Apple Watch needs.
    public var watchAvailable: Bool {
        guard WCSession.isSupported() else { return false }
        let session = WCSession.default
        return session.activationState == .activated && session.isPaired && session.isWatchAppInstalled
    }

    /// The watch hands over its approval key's public half once per key (`transferUserInfo`), kept for Add Apple Watch.
    public func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let key = userInfo["watchKey"] as? String else { return }
        UserDefaults.standard.set(key, forKey: Self.watchKeyDefault)
        UserDefaults.standard.set(userInfo["watchName"] as? String, forKey: Self.watchNameDefault)
    }

    /// The watch's approval key (SPKI DER, base64url) and its name: asked of the watch while it is reachable, else the
    /// one it last handed over.
    public func watchKey() async throws -> (publicKey: String, name: String) {
        guard watchAvailable else { throw PaiClientError(message: "Install Paigram on your paired Apple Watch first") }
        let session = WCSession.default
        if session.isReachable {
            do {
                return try await withCheckedThrowingContinuation { continuation in
                    session.sendMessage(["watchKey": true], replyHandler: { reply in
                        if let key = reply["publicKey"] as? String {
                            continuation.resume(returning: (key, reply["name"] as? String ?? "Apple Watch"))
                        } else {
                            continuation.resume(throwing: PaiClientError(message: reply["error"] as? String ?? "The watch sent no key"))
                        }
                    }, errorHandler: { continuation.resume(throwing: $0) })
                }
            } catch let error as PaiClientError {
                throw error
            } catch {}
        }
        if let key = UserDefaults.standard.string(forKey: Self.watchKeyDefault) {
            return (key, UserDefaults.standard.string(forKey: Self.watchNameDefault) ?? "Apple Watch")
        }
        throw PaiClientError(message: "Open Paigram on your Apple Watch, then try again")
    }

    /// The watch's "Approve on iPhone": a card only this phone's passkey signs (a browser step, a root script, a datovka
    /// send) opens on the Approvals screen; with Paigram in the background, a notification that opens it there.
    private static func handOff(_ hash: String) {
        guard let url = URL(string: PaiApprovals.link(focus: hash)) else { return }
        if UIApplication.shared.applicationState == .active {
            UIApplication.shared.open(url)
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "Approve on iPhone"
        content.body = "Your Watch handed this card here: it needs this iPhone's passkey."
        content.sound = .default
        content.threadIdentifier = "pai.approvals"
        content.userInfo = ["url": url.absoluteString]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "pai.approve.\(hash)", content: content, trigger: nil))
    }

    /// The watch asks for a fresh glance (`refresh`), or relays what it could not send itself: an answer (`answer` + `text`)
    /// or a draft with its edits (`sendDraft` + `fields`), or hands a passkey-only card to the phone (`approveOnPhone`).
    public func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard let config else {
            replyHandler(["error": "signed out"])
            return
        }
        if let hash = message["approveOnPhone"] as? String {
            DispatchQueue.main.async { Self.handOff(hash) }
            replyHandler(["ok": true])
            return
        }
        let source = PaiGlanceLiveSource(config: config)
        if let id = message["answer"] as? String, let text = message["text"] as? String {
            PaiSettled.add(id)
            source.answer(need: id, text: text) { result in
                if case .success = result {
                    DispatchQueue.main.async { self.refresh(force: true) }
                } else {
                    PaiSettled.remove(id)
                }
                replyHandler(["ok": (try? result.get()) != nil])
            }
            return
        }
        if let id = message["sendDraft"] as? Int {
            source.sendDraft(id: id, fields: message["fields"] as? [String: String] ?? [:]) { result in
                if case .success = result {
                    DispatchQueue.main.async { self.refresh(force: true) }
                }
                var reply: [String: Any] = ["ok": (try? result.get()) != nil]
                if case let .failure(PaiGlanceError.refused(reason)) = result {
                    reply["error"] = reason
                }
                replyHandler(reply)
            }
            return
        }
        source.glance { result in
            self.io.async {
                var reply: [String: Any] = [:]
                if case let .success(fresh) = result, let data = PaiGlanceStore.encode(fresh.keepingWindows(of: self.store?.glance)) {
                    reply["glance"] = data
                }
                if let data = try? JSONEncoder().encode(config) {
                    reply["config"] = data
                }
                replyHandler(reply)
            }
        }
    }
}
