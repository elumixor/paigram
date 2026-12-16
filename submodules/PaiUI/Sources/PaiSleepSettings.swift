import Foundation
import PaiSleep

/// Starts the sleep upload at launch with the box's auth (`PaiSleepMonitor`).
public enum PaiSleepSharing {
    public static func start() {
        guard #available(iOS 16.0, *) else { return }
        let client = PaiClient()
        PaiSleepMonitor.shared.start(
            transport: { path, body in try await client.send(path, method: "POST", body: body) },
            isSignedIn: { PaiAuth.token != nil }
        )
    }
}
