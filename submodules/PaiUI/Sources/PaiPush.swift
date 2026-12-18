import Foundation
import TelegramCore

/// pai's own pushes to this phone (`POST /push/devices`): mail, WhatsApp and the group chat's messages. The app hands
/// over its APNs token on every launch (`AppDelegate`), and it goes again on a sign-in to pai (`EmailChats.configure`).
public enum PaiPush {
    private static var pushToken: Data?
    private static var registration = UUID()

    /// Signed in to pai: the token the app already has goes to the box now.
    static func signedIn() {
        if let pushToken { register(pushToken: pushToken) }
    }

    /// The APNs gateway this build's token belongs to: sandbox in the simulator and for a build signed with a development
    /// profile (`aps-environment` = development in its embedded profile), production otherwise (TestFlight and the App
    /// Store carry no embedded profile; Ad Hoc and Distribution profiles say production).
    private static var apnsEnvironment: String {
        #if targetEnvironment(simulator)
        return "sandbox"
        #else
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"), let data = try? Data(contentsOf: url) else {
            return "production"
        }
        // The profile is a signed envelope around a plain XML property list.
        guard let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound ..< data.endIndex) else {
            return "production"
        }
        let plist = (try? PropertyListSerialization.propertyList(from: data.subdata(in: start.lowerBound ..< end.upperBound), options: [], format: nil)) as? [String: Any]
        let entitlements = plist?["Entitlements"] as? [String: Any]
        return (entitlements?["aps-environment"] as? String) == "development" ? "sandbox" : "production"
        #endif
    }
    
    /// The device token, so the box can push here (new mail, WhatsApp, agents' messages: `messages`, the group chat's
    /// pushes), through the gateway it belongs to (`apnsEnvironment`). Sent on every launch, so a phone registered
    /// before a feature takes it up.
    public static func register(pushToken: Data) {
        self.pushToken = pushToken
        registration = UUID()
        send(pushToken, nativeTelegram: true, attempt: 0, id: registration)
    }

    private static func send(_ pushToken: Data, nativeTelegram: Bool, attempt: Int, id: UUID) {
        guard let token = PaiAuth.token, let url = URL(string: PaiSecrets.baseURL + "/push/devices") else {
            return
        }
        let environment = self.apnsEnvironment
        let body: [String: Any] = [
            "token": pushToken.map { String(format: "%02x", $0) }.joined(),
            "bundleId": Bundle.main.bundleIdentifier ?? "",
            "env": environment,
            "features": nativeTelegram ? ["messages", "nativeTelegram"] : ["messages"]
        ]
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        URLSession.shared.dataTask(with: request, completionHandler: { _, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard error != nil || !(200..<300).contains(status) else { return }
            let fallback = status == 400 && nativeTelegram
            let transient = error != nil || status == 408 || status == 429 || status >= 500
            Logger.shared.log("PaiPush", "registration failed (HTTP \(status), network \((error as NSError?)?.code ?? 0))")
            guard fallback || (transient && attempt < 3) else { return }
            let delay: TimeInterval = fallback ? 0 : [3.0, 15.0, 60.0][attempt]
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard registration == id, self.pushToken == pushToken, PaiAuth.token == token else { return }
                // A phone can update before the daemon knows the new capability.
                send(pushToken, nativeTelegram: nativeTelegram && !fallback, attempt: fallback ? attempt : attempt + 1, id: id)
            }
        }).resume()
    }
}
