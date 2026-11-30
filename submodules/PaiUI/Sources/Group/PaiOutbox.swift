import Combine
import Foundation
import UIKit

/// His group-chat messages on their way, kept for the app's lifetime (`PaiStore.outbox`), so a send outlives the screen
/// it was written on: drawn at once in every group chat, gone once his row arrives (the box's answer or the stream);
/// refused, it keeps its words and attachments for Retry, and the Pai row says it was not sent (`PaiGroupEntry.unsent`).
/// A send goes on in the background for as long as iOS gives it.
@available(iOS 16.0, *)
@MainActor
final class PaiOutbox {
    struct Message: Identifiable, Equatable {
        let id = UUID()
        let text: String
        let uploads: [PaiUpload]
        let replyTo: Int?
        /// The agents it goes to (`meta.showing`): the chips he had on and the ones he named.
        let showing: [String]
        var failed: String?
    }

    @Published private(set) var messages: [Message] = [] {
        didSet { PaiGroupEntry.unsent = messages.filter { $0.failed != nil }.count }
    }
    /// His row as the box answered a send, for the group chats on screen to show before the stream brings it.
    let delivered = PassthroughSubject<PaiLogMessage, Never>()
    private let client: PaiClient

    init(client: PaiClient) {
        self.client = client
    }

    /// His message to the group, posted to the agents in `showing`. Each agent it reaches to act reads as busy until its
    /// session answers (`PaiExpected`).
    func send(text: String, uploads: [PaiUpload], replyTo: Int?, showing: [String]) {
        let message = Message(text: text, uploads: uploads, replyTo: replyTo, showing: showing)
        messages.append(message)
        post(message)
    }

    func retry(_ id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].failed = nil
        post(messages[index])
    }

    func discard(_ id: UUID) {
        messages.removeAll { $0.id == id }
    }

    /// His row arrived: the message it was gives way, refused or not (a refusal can come after the box logged it).
    func arrived(_ row: PaiLogMessage) {
        guard row.from == "user", let index = messages.firstIndex(where: { $0.text == row.body }) else { return }
        messages.remove(at: index)
    }

    private func post(_ message: Message) {
        let background = PaiBackgroundTask(name: "pai.groupSend")
        Task {
            defer { background.end() }
            do {
                let row = try await client.sendGroup(text: message.text, uploads: message.uploads, replyTo: message.replyTo, showing: message.showing)
                messages.removeAll { $0.id == message.id }
                delivered.send(row)
                // A message routed to a dev session reaches no agent: nobody is expected to answer it.
                for slug in row.meta.reached?.act ?? [] where PaiChat.agent(slug) != nil {
                    PaiExpected.expect(slug)
                }
            } catch {
                guard let index = messages.firstIndex(where: { $0.id == message.id }) else { return }
                messages[index].failed = error.localizedDescription
            }
        }
    }
}

/// Background time for one piece of work, ended once: by the work, or by iOS when the time runs out.
@MainActor
private final class PaiBackgroundTask {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
