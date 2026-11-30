import AccountContext
import Postbox
import SwiftSignalKit
import SwiftUI
import TelegramCore
import UIKit

/// Him in the group chat: his Telegram name and photo, the face beside his bubbles (his initials until the photo loads).
@available(iOS 16.0, *)
final class PaiMe: ObservableObject {
    @Published var name = "You"
    @Published var image: UIImage?

    /// His account's name, then its photo once the media box has it (fetched when it does not yet).
    static func face(context: AccountContext) -> Signal<(String, UIImage?), NoError> {
        let peerId = context.account.peerId
        let mediaBox = context.account.postbox.mediaBox
        return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> mapToSignal { peer -> Signal<(String, UIImage?), NoError> in
            guard let peer else { return .complete() }
            let name = peer.debugDisplayTitle
            guard let photo = peer.smallProfileImage, let reference = PeerReference(peer._asPeer()) else { return .single((name, nil)) }
            let fetch = fetchedMediaResource(mediaBox: mediaBox, userLocation: .peer(peerId), userContentType: .avatar, reference: .avatar(peer: reference, resource: photo.resource))
            let image = mediaBox.resourceData(photo.resource)
            |> filter(\.complete)
            |> take(1)
            |> map { data -> (String, UIImage?) in (name, UIImage(contentsOfFile: data.path)) }
            return .single((name, nil)) |> then(Signal { subscriber in
                let fetching = fetch.startStandalone(error: { _ in subscriber.putCompletion() })
                let reading = image.startStandalone(next: subscriber.putNext, completed: subscriber.putCompletion)
                return ActionDisposable {
                    fetching.dispose()
                    reading.dispose()
                }
            })
        }
    }
}

/// His face: the photo, else his initials on his colour.
@available(iOS 16.0, *)
struct PaiMyFace: View {
    @EnvironmentObject private var me: PaiMe
    let size: CGFloat

    var body: some View {
        Image(uiImage: me.image ?? PaiAvatars.placeholder(name: me.name, slug: "user", size: size))
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(Circle())
    }
}
