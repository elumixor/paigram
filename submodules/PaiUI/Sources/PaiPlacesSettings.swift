import Foundation
import PaiPlaces

/// Starts the place fences at launch with the box's auth (`PaiPlacesMonitor`).
public enum PaiPlaceReminders {
    public static func start() {
        guard #available(iOS 16.0, *) else { return }
        let client = PaiClient()
        PaiPlacesMonitor.shared.start(transport: { request in
            try await client.send(request.path, method: request.method, body: request.body)
        })
    }
}
