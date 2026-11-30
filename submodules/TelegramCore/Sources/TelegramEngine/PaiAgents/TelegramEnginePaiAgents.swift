import Foundation
import Postbox
import SwiftSignalKit

public extension TelegramEngine {
    /// pai's agents on this device: each a local user peer for its profile (portrait, name, role); its chat is the
    /// app's group chat.
    final class PaiAgents {
        private let account: Account

        init(account: Account) {
            self.account = account
        }

        /// The agents the app read from pai (`/agents`).
        public func update(agents: [PaiAgentInfo]) -> Signal<Never, NoError> {
            return updatePaiAgents(postbox: self.account.postbox, agents: agents) |> ignoreValues
        }

        public func peerId(slug: String) -> EnginePeer.Id {
            return paiAgentPeerId(slug: slug)
        }
    }
}
