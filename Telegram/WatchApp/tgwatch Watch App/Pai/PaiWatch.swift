import Foundation
import Observation
import os
import Security
import UserNotifications
import WatchConnectivity
import WatchKit
import WidgetKit

/// Pai on the wrist: the usage glance, the questions waiting on the user and the agents with their plans. The phone hands over the box's
/// address and token (and its latest glance) through WatchConnectivity; after that the watch asks the box
/// itself, and goes through the phone only when the box cannot be reached.
@Observable
final class PaiWatch: NSObject, WCSessionDelegate {
    static let shared = PaiWatch()

    private(set) var glance: PaiGlance? = PaiVault.glance
    private(set) var signedIn = PaiVault.config != nil
    private(set) var loading = false
    private(set) var failure: String?
    /// Needs whose answer is on its way.
    private(set) var answering: Set<String> = []
    /// The dashboard's navigation: an agent or an ask a complication opened.
    var path: [PaiRoute] = []
    /// Telegram's chats (and its sign-in), over the dashboard.
    var telegramPresented = false

    private var started = false

    func start() {
        guard !started else { return }
        started = true
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
        registerChangeCategory()
        // The approval key of builds before device keys (`pai.watchkey`), which nothing verifies any more.
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "pai.watchkey", kSecAttrAccount as String: "signing"] as CFDictionary)
    }

    /// The `paigram://` links complications open.
    func open(_ url: URL) {
        guard let target = PaiGlanceLink.parse(url) else { return }
        telegramPresented = false
        switch target {
        case let .agent(slug): path = [.agent(slug)]
        case .usage: path = []
        }
        refresh()
    }

    func refresh() {
        guard !loading else { return }
        loading = true
        guard let config = PaiVault.config else {
            askPhone()
            return
        }
        PaiGlanceLiveSource(config: config).glance { result in
            DispatchQueue.main.async {
                switch result {
                case let .success(glance):
                    self.loading = false
                    self.failure = nil
                    self.apply(glance: glance)
                case .failure:
                    self.askPhone()
                }
            }
        }
    }

    func answer(_ need: PaiGlance.Need, text: String, done: @escaping (Bool) -> Void) {
        answering.insert(need.id)
        let finish = { (ok: Bool) in
            DispatchQueue.main.async {
                self.answering.remove(need.id)
                if ok, let glance = self.glance {
                    self.apply(glance: glance.removing(need: need.id))
                    self.refresh()
                }
                done(ok)
            }
        }
        guard let config = PaiVault.config else {
            relayAnswer(need, text: text, finish: finish)
            return
        }
        PaiGlanceLiveSource(config: config).answer(need: need.id, text: text) { result in
            if case .success = result {
                finish(true)
            } else {
                self.relayAnswer(need, text: text, finish: finish)
            }
        }
    }

    /// Sends a draft need as the user, with his edits (`body`) applied first. `done` gets nil once sent, else why not.
    func sendDraft(_ need: PaiGlance.Need, fields: [String: String], done: @escaping (String?) -> Void) {
        guard let draft = need.draft else { return }
        answering.insert(need.id)
        let finish = { (error: String?) in
            DispatchQueue.main.async {
                self.answering.remove(need.id)
                if error == nil, let glance = self.glance {
                    self.apply(glance: glance.removing(need: need.id))
                    self.refresh()
                }
                done(error)
            }
        }
        guard let config = PaiVault.config else {
            relayDraft(draft.id, fields: fields, finish: finish)
            return
        }
        PaiGlanceLiveSource(config: config).sendDraft(id: draft.id, fields: fields) { result in
            switch result {
            case .success: finish(nil)
            // The box was reached and said no: the phone would hear the same.
            case let .failure(PaiGlanceError.refused(reason, _)): finish(reason)
            case .failure: self.relayDraft(draft.id, fields: fields, finish: finish)
            }
        }
    }

    /// The whole draft from the box, for one whose glance body was cut; nil when the box cannot be reached directly.
    func loadDraft(_ id: Int, completion: @escaping (PaiGlance.Need.Draft?) -> Void) {
        guard let config = PaiVault.config else {
            completion(nil)
            return
        }
        PaiGlanceLiveSource(config: config).draft(id: id) { result in
            DispatchQueue.main.async { completion(try? result.get()) }
        }
    }

    // MARK: - Change cards

    /// The change card behind a `change:<hash>` need, read from the box.
    func change(_ hash: String, completion: @escaping (Result<PaiGlance.Change, Error>) -> Void) {
        guard let config = PaiVault.config else {
            completion(.failure(PaiGlanceError.notSignedIn))
            return
        }
        PaiGlanceLiveSource(config: config).change(hash: hash) { result in
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// Approves `change` with this watch's device key (pai's docs/device-keys.md): the card shown is checked again
    /// (its record hashes to it, it waits, the watch may sign it), tapped with this watch's key, and its challenge
    /// rebuilt from the record and the tap is signed after the watch's passcode or wrist check. `done` gets nil once the
    /// box took it, else what to tell him.
    func approve(_ change: PaiGlance.Change, requested: String, done: @escaping (String?) -> Void) {
        decide(hash: requested, done: done) { source, finish in
            let store = PaiDeviceKeyStore.watch
            let kind: PaiSignKind
            let spki: Data?
            do {
                kind = try PaiChangeCheck.check(requested: requested, hash: change.hash, status: change.status, record: change.record)
                spki = try store.publicKey()
            } catch {
                return finish(error.localizedDescription)
            }
            guard let record = change.record, change.watchSigns else { return finish(Self.phoneOnly) }
            guard let spki else { return finish(Self.addHint) }
            source.tap(hash: change.hash, keyId: PaiDeviceKey.keyId(spki: spki)) { result in
                Task {
                    do {
                        let challenge = try PaiChangeCheck.challenge(kind: kind, hash: change.hash, record: record, tap: try result.get())
                        let reason = change.binding.map(PaiChangeFormat.reason) ?? "Approve a change"
                        let assertion = try await store.assert(challenge: challenge, reason: reason)
                        source.approve(hash: change.hash, assertion: assertion) { finish(Self.say($0.error)) }
                    } catch {
                        finish(Self.say(error))
                    }
                }
            }
        }
    }

    /// Denies change `hash`: the device token alone may say no.
    func deny(hash: String, done: @escaping (String?) -> Void) {
        decide(hash: hash, done: done) { source, finish in
            source.denyChange(hash: hash) { finish(Self.say($0.error)) }
        }
    }

    /// One answer on the card `hash`: the need `change:<hash>` answering meanwhile (also when no glance carries it: a
    /// notification opened it), gone from the glance once the box took it.
    private func decide(hash: String, done: @escaping (String?) -> Void, _ send: (PaiGlanceLiveSource, @escaping (String?) -> Void) -> Void) {
        let needId = "change:\(hash)"
        guard let config = PaiVault.config else {
            done("Open Paigram on your iPhone and sign in to pai.")
            return
        }
        answering.insert(needId)
        send(PaiGlanceLiveSource(config: config)) { error in
            DispatchQueue.main.async {
                self.answering.remove(needId)
                if error == nil, let glance = self.glance {
                    self.apply(glance: glance.removing(need: needId))
                    self.refresh()
                }
                done(error)
            }
        }
    }

    static let addHint = "Add this watch first: on iPhone, Paigram › Settings › pai › Add Apple Watch."
    static let phoneOnly = "Only your iPhone approves this card: Approve on your iPhone."

    // MARK: - Change notifications

    /// The box's `change.requested` push (category `pai.change`, `paiChange.hash`): Approve and Deny on the wrist. Approve is a
    /// foreground action that only opens the card in this app, where its own Approve signs; Deny goes to the box.
    static let changeCategory = "pai.change"
    static let approveAction = "pai.change.approve"
    static let denyAction = "pai.change.deny"

    private func registerChangeCategory() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let approve = UNNotificationAction(identifier: Self.approveAction, title: "Approve", options: [.authenticationRequired, .foreground])
        let deny = UNNotificationAction(identifier: Self.denyAction, title: "Deny", options: [.destructive, .authenticationRequired])
        center.getNotificationCategories { existing in
            let others = existing.filter { $0.identifier != Self.changeCategory }
            center.setNotificationCategories(others.union([UNNotificationCategory(identifier: Self.changeCategory, actions: [approve, deny], intentIdentifiers: [], options: [])]))
        }
    }

    /// The change a notification is about.
    static func changeHash(_ userInfo: [AnyHashable: Any]) -> String? {
        guard let hash = (userInfo["paiChange"] as? [String: Any])?["hash"] as? String, !hash.isEmpty else { return nil }
        return hash
    }

    /// Opens change `hash` over the dashboard.
    func openChange(_ hash: String) {
        telegramPresented = false
        path = [.change(hash)]
    }

    private func respond(to response: UNNotificationResponse, done: @escaping () -> Void) {
        guard let hash = Self.changeHash(response.notification.request.content.userInfo) else {
            done()
            return
        }
        switch response.actionIdentifier {
        case Self.denyAction:
            deny(hash: hash) { _ in done() }
        case Self.approveAction, UNNotificationDefaultActionIdentifier:
            openChange(hash)
            done()
        default:
            done()
        }
    }

    /// What to tell him of a failed call: the box's code in words for this watch, else its reason.
    private static func say(_ error: Error?) -> String? {
        guard let error else { return nil }
        guard case let PaiGlanceError.refused(reason, code) = error else { return error is PaiDeviceKeyStore.KeyError ? error.localizedDescription : "Can't reach pai" }
        switch code.flatMap(PaiSignCode.init) {
        case .noKey?: return addHint
        // The box says which: not confirmed on the iPhone yet, or a card only the iPhone signs.
        case .notPinned?: return reason
        case let known?: return known.words(box: reason)
        case nil: return reason
        }
    }

    /// This watch's device key, made on first use, and its pairing proof (one passcode or wrist check), which the
    /// phone relays to pai as they are. A pairing he `asked` for (the phone's Add Apple Watch) replaces a stored key
    /// that no longer loads, as the iPhone's own pairing does; the background offer never replaces one.
    private func keyAndProof(asked: Bool = false) async throws -> (publicKey: String, proof: Data) {
        let store = PaiDeviceKeyStore.watch
        let spki: Data
        do {
            spki = try store.make()
        } catch PaiDeviceKeyStore.KeyError.unreadable where asked {
            spki = try store.replace()
        }
        let publicKey = Base64URL.encode(spki)
        let proof = try await store.assert(challenge: PaiChangeCheck.proofChallenge(publicKey: publicKey), reason: "Pair this Apple Watch with pai")
        UserDefaults.standard.set(PaiDeviceKey.keyId(spki: spki), forKey: Self.offeredDefault)
        return (publicKey, try JSONEncoder().encode(proof))
    }

    private static let log = Logger(subsystem: "pai", category: "watch-key")
    private static let offeredDefault = "pai.watchkey.offered"

    /// Hands the key made for a pairing and its proof to the phone once per key, so Add Apple Watch there works again
    /// while this app is closed. A watch never asked for its key makes none here.
    private func offerKey(_ session: WCSession) {
        guard session.activationState == .activated else { return }
        let spki: Data?
        do {
            spki = try PaiDeviceKeyStore.watch.publicKey()
        } catch {
            return Self.log.error("watch key unreadable: \(error.localizedDescription, privacy: .public)")
        }
        guard let spki, UserDefaults.standard.string(forKey: Self.offeredDefault) != PaiDeviceKey.keyId(spki: spki) else { return }
        Task { @MainActor in
            do {
                let offer = try await keyAndProof()
                session.transferUserInfo(["watchKey": offer.publicKey, "watchProof": offer.proof])
            } catch {
                // Offered again at the next activation.
                Self.log.error("watch key not offered: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: - Through the phone

    private func askPhone() {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated, session.isReachable else {
            DispatchQueue.main.async {
                self.loading = false
                self.failure = self.signedIn ? "Can't reach pai" : "Open Paigram on your iPhone"
            }
            return
        }
        session.sendMessage(["refresh": true], replyHandler: { reply in
            DispatchQueue.main.async {
                self.loading = false
                self.receive(reply)
                self.failure = reply["glance"] == nil ? (reply["error"] as? String ?? "Can't reach pai") : nil
            }
        }, errorHandler: { _ in
            DispatchQueue.main.async {
                self.loading = false
                self.failure = "Can't reach pai"
            }
        })
    }

    private func relayAnswer(_ need: PaiGlance.Need, text: String, finish: @escaping (Bool) -> Void) {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated, session.isReachable else {
            finish(false)
            return
        }
        session.sendMessage(["answer": need.id, "text": text], replyHandler: { reply in
            finish(reply["ok"] as? Bool ?? false)
        }, errorHandler: { _ in finish(false) })
    }

    /// "Approve on your iPhone": a card this watch does not sign goes to the phone, which opens its screen there (or
    /// posts a notification that does). `done` gets nil once the phone has it, else why not.
    func handOff(hash: String, done: @escaping (String?) -> Void) {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated, session.isReachable else {
            done("iPhone out of reach. Open Paigram there.")
            return
        }
        session.sendMessage(["approveOnPhone": hash], replyHandler: { reply in
            DispatchQueue.main.async { done(reply["ok"] as? Bool == true ? nil : "Open Paigram on your iPhone.") }
        }, errorHandler: { _ in DispatchQueue.main.async { done("iPhone out of reach. Open Paigram there.") } })
    }

    private func relayDraft(_ id: Int, fields: [String: String], finish: @escaping (String?) -> Void) {
        let session = WCSession.default
        guard WCSession.isSupported(), session.activationState == .activated, session.isReachable else {
            finish("Can't reach pai")
            return
        }
        session.sendMessage(["sendDraft": id, "fields": fields], replyHandler: { reply in
            finish(reply["ok"] as? Bool == true ? nil : reply["error"] as? String ?? "Not sent")
        }, errorHandler: { _ in finish("Can't reach pai") })
    }

    /// The phone's application context or its reply: the box config (or its absence: signed out) and a glance.
    private func receive(_ payload: [String: Any]) {
        if let data = payload["config"] as? Data, let config = try? JSONDecoder().decode(PaiGlanceConfig.self, from: data) {
            if PaiVault.config != config { PaiVault.config = config }
            signedIn = true
        } else if payload["error"] as? String == "signed out" || (payload["config"] == nil && payload["glance"] == nil) {
            PaiVault.config = nil
            PaiVault.glance = nil
            signedIn = false
            glance = nil
            WidgetCenter.shared.reloadAllTimelines()
        }
        if let data = payload["glance"] as? Data, let glance = PaiGlanceStore.decode(data) {
            apply(glance: glance)
        }
    }

    private func apply(glance: PaiGlance) {
        if let current = self.glance, current.at > glance.at { return }
        let glance = glance.keepingWindows(of: self.glance ?? PaiVault.glance)
        self.glance = glance
        PaiVault.glance = glance
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext
        DispatchQueue.main.async {
            if !context.isEmpty { self.receive(context) }
            self.offerKey(session)
        }
    }

    /// The phone's Add Apple Watch asks for this watch's key and its proof (`["watchKey": true]`).
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        guard message["watchKey"] as? Bool == true else {
            replyHandler([:])
            return
        }
        Task { @MainActor in
            do {
                let offer = try await keyAndProof(asked: true)
                replyHandler(["publicKey": offer.publicKey, "proof": offer.proof])
            } catch {
                replyHandler(["error": error.localizedDescription])
            }
        }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        DispatchQueue.main.async { self.receive(applicationContext) }
    }
}

extension PaiGlance {
    /// The glance with one need answered.
    func removing(need id: String) -> PaiGlance {
        let left = needs.filter { $0.id != id }
        return with(needs: left, needsCount: max(0, needsCount - (needs.count - left.count)))
    }
}

private extension Result {
    /// The error of a failed result, nil for a success.
    var error: Failure? {
        if case let .failure(error) = self { return error }
        return nil
    }
}

extension PaiWatch: UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { self.respond(to: response, done: completionHandler) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
