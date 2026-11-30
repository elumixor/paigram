import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore

/// The app's half of the agents' identities (TelegramCore holds the rest): the agents pai lists become peers with
/// their portraits, for their profiles, and the group chat becomes the Pai row of the chat list (`PaiGroupEntry`).
/// Attaching also starts pai's event stream (`PaiHost.store`), which keeps the agent list fresh, at launch and on every
/// sign-in.
public enum PaiAgentPeers {
    private static var engine: TelegramEngine?
    private static let updateDisposable = MetaDisposable()
    private static let rowDisposable = MetaDisposable()
    private static var observers: [NSObjectProtocol] = []
    private static var loadingAvatars = Set<String>()

    /// The account whose agents these are.
    public static func attach(engine: TelegramEngine?) {
        self.engine = engine
        if self.observers.isEmpty {
            self.observers = [
                NotificationCenter.default.addObserver(forName: PaiChat.agentsChanged, object: nil, queue: .main, using: { _ in
                    self.push()
                }),
                NotificationCenter.default.addObserver(forName: PaiAuth.didChange, object: nil, queue: .main, using: { _ in
                    self.follow()
                    self.pushRow()
                }),
                NotificationCenter.default.addObserver(forName: PaiGroupEntry.changed, object: nil, queue: .main, using: { _ in
                    self.pushRow()
                }),
            ]
        }
        self.push()
        self.follow()
    }

    /// pai's event stream, which also refreshes the agents themselves.
    private static func follow() {
        guard PaiAuth.isSignedIn, self.engine != nil else {
            return
        }
        // Every caller runs on the main queue.
        if #available(iOS 16.0, *) {
            MainActor.assumeIsolated {
                PaiHost.store.start()
            }
        }
    }

    private static func push() {
        guard let engine = self.engine else {
            return
        }
        let agents = PaiChat.agents.map { agent -> PaiAgentInfo in
            PaiAgentInfo(slug: agent.slug, name: agent.name, role: agent.role, avatar: self.stored(agent.avatar, engine: engine), parent: agent.parent, closed: agent.isClosed || agent.status == "done")
        }
        self.pushRow()
        guard !agents.isEmpty else {
            return
        }
        self.updateDisposable.set(engine.paiAgents.update(agents: agents).start())
    }

    /// The Pai row of the chat list, with pai's own portrait.
    private static func pushRow() {
        guard let engine = self.engine else {
            return
        }
        let row = PaiGroupEntry.row(avatar: self.stored(PaiChat.agent(PaiChat.rootSlug)?.avatar, engine: engine))
        self.rowDisposable.set(engine.paiAgents.updateGroupRow(row).start())
    }

    /// A portrait's address once it is stored for a peer; until then the peer shows its initials while it downloads.
    private static func stored(_ avatar: String?, engine: TelegramEngine) -> String? {
        PaiAvatars.address(avatar).flatMap { url -> String? in
            if engine.resources.completedResourcePath(id: EngineMediaResource(paiAgentAvatarResource(url: url)).id) != nil {
                return url
            }
            self.loadAvatar(engine: engine, url: url)
            return nil
        }
    }

    /// An agent's portrait as stored for its peer (256 pixels square), for lists that draw it: nil until downloaded.
    public static func storedPortrait(url: String) -> UIImage? {
        guard let engine = self.engine, let path = engine.resources.completedResourcePath(id: EngineMediaResource(paiAgentAvatarResource(url: url)).id) else {
            return nil
        }
        return UIImage(contentsOfFile: path)
    }

    /// Downloads a portrait, scales it to the 256-pixel square the peer photo declares and stores it where the agent
    /// peer looks (`paiAgentAvatarResource`), then hands the agents over again.
    private static func loadAvatar(engine: TelegramEngine, url: String) {
        guard !self.loadingAvatars.contains(url), let address = URL(string: url) else {
            return
        }
        self.loadingAvatars.insert(url)
        URLSession.shared.dataTask(with: address, completionHandler: { data, _, _ in
            let scaled = data.flatMap { UIImage(data: $0) }.flatMap { image -> Data? in
                let side: CGFloat = 256
                let scale = max(side / max(image.size.width, 1), side / max(image.size.height, 1))
                let drawn = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
                    image.draw(in: CGRect(x: (side - drawn.width) / 2, y: (side - drawn.height) / 2, width: drawn.width, height: drawn.height))
                }.jpegData(compressionQuality: 0.85)
            }
            if let scaled {
                engine.resources.storeResourceData(id: EngineMediaResource(paiAgentAvatarResource(url: url)).id, data: scaled, synchronous: true)
            }
            DispatchQueue.main.async {
                self.loadingAvatars.remove(url)
                if scaled != nil {
                    self.push()
                }
            }
        }).resume()
    }
}
