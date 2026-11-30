import AccountContext
import Display
import Foundation
import SwiftSignalKit
import TelegramCore
import UIKit

/// pai's agents in Telegram's screens: an agent's peer is its profile; its chat is the group chat filtered to it.
public enum PaiAgentList {
    /// The agent whose peer this is.
    public static func slug(peerId: EnginePeer.Id) -> String? {
        guard peerId.isPaiAgent else {
            return nil
        }
        return PaiChat.agents.first(where: { paiAgentPeerId(slug: $0.slug) == peerId })?.slug
    }

    /// The peer an agent's profile is.
    public static func peerId(slug: String) -> EnginePeer.Id {
        return paiAgentPeerId(slug: slug)
    }

    /// Under an agent's name: its role, and what it is doing when it is not idle.
    public static func subtitle(peerId: EnginePeer.Id) -> String? {
        guard let slug = slug(peerId: peerId), let agent = PaiChat.agent(slug) else {
            return nil
        }
        let role = agent.role.flatMap { $0.isEmpty ? nil : $0 } ?? (agent.isPai ? "assistant" : "agent")
        return [role, state(agent)].compactMap { $0 }.joined(separator: " · ")
    }

    /// What an agent is doing, in a word; nil when idle.
    public static func state(_ agent: PaiAgent) -> String? {
        if agent.status == "waiting" || PaiChat.needs.contains(where: { $0.agent == agent.slug }) {
            return "waiting on you"
        } else if agent.isBusy {
            return "working"
        } else if agent.isClosed || agent.status == "done" {
            return "closed"
        }
        return nil
    }

    /// An agent's portrait in a circle as it is stored for its peer, its initials until then.
    public static func portrait(agent: PaiAgent, size: CGFloat) -> UIImage {
        let key = "\(agent.slug):\(agent.avatar ?? ""):\(Int(size))" as NSString
        if let cached = portraits.object(forKey: key) {
            return cached
        }
        guard let stored = PaiAvatars.address(agent.avatar).flatMap({ PaiAvatars.cached($0) ?? PaiAgentPeers.storedPortrait(url: $0) }) else {
            return PaiAvatars.placeholder(name: agent.name, slug: agent.slug, size: size)
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = UIScreen.main.scale
        let image = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format).image { _ in
            UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: size, height: size)).addClip()
            let scale = max(size / max(stored.size.width, 1), size / max(stored.size.height, 1))
            let drawn = CGSize(width: stored.size.width * scale, height: stored.size.height * scale)
            stored.draw(in: CGRect(x: (size - drawn.width) / 2, y: (size - drawn.height) / 2, width: drawn.width, height: drawn.height))
        }
        portraits.setObject(image, forKey: key)
        return image
    }

    private static let portraits = NSCache<NSString, UIImage>()
}

/// Agent portraits, fetched once per run; the URLs are public.
public enum PaiAvatars {
    private static let cache = NSCache<NSString, UIImage>()

    public static func cached(_ url: String) -> UIImage? {
        cache.object(forKey: url as NSString)
    }

    /// An agent's `avatar` (absolute, or a path on the box) as an address.
    public static func address(_ avatar: String?) -> String? {
        guard let avatar, !avatar.isEmpty else {
            return nil
        }
        if avatar.hasPrefix("http") {
            return avatar
        }
        let base = PaiSecrets.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return base + (avatar.hasPrefix("/") ? "" : "/") + avatar
    }

    public static func image(_ url: String) -> Signal<UIImage?, NoError> {
        if let image = cached(url) {
            return .single(image)
        }
        return Signal { subscriber in
            guard let resolved = URL(string: url) else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let task = URLSession.shared.dataTask(with: resolved) { data, _, _ in
                let image = data.flatMap { UIImage(data: $0) }
                if let image {
                    cache.setObject(image, forKey: url as NSString)
                }
                subscriber.putNext(image)
                subscriber.putCompletion()
            }
            task.resume()
            return ActionDisposable {
                task.cancel()
            }
        }
    }

    /// Two letters of the name on a colour picked from the slug, for an agent with no portrait.
    public static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "-" })
        let letters = words.count > 1 ? words.prefix(2).compactMap(\.first) : Array(name.prefix(2))
        return String(letters).uppercased()
    }

    /// The initials on their colour as a round image, for screens drawing a face before its portrait arrives.
    public static func placeholder(name: String, slug: String, size: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = UIScreen.main.scale
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format).image { _ in
            UIColor(hue: hue(slug), saturation: 0.45, brightness: 0.72, alpha: 1.0).setFill()
            UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: size, height: size)).fill()
            let text = NSAttributedString(string: initials(name), attributes: [.font: UIFont.systemFont(ofSize: size * 0.38, weight: .semibold), .foregroundColor: UIColor.white])
            let textSize = text.size()
            text.draw(at: CGPoint(x: (size - textSize.width) / 2.0, y: (size - textSize.height) / 2.0))
        }
    }

    /// An agent's own hue (0-1), from its slug: the web's `agentHue` (apps/web/src/lib/ui/agent-hue.ts) step for step,
    /// so an agent wears one colour in both group chats.
    public static func hue(_ slug: String) -> CGFloat {
        let degrees = slug.unicodeScalars.reduce(7) { hue, scalar in (hue * 31 + Int(scalar.utf16[scalar.utf16.startIndex])) % 360 }
        return CGFloat(degrees) / 360.0
    }
}
