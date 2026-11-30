import SwiftUI

/// A picture the box keeps (an attachment, a drawn block), fetched with the device token and kept for the run; one
/// the box does not serve takes no room.
@available(iOS 16.0, *)
struct PaiAuthedImage: View {
    let path: String
    @State private var image: UIImage?
    @State private var failed = false

    private static let cache = NSCache<NSString, UIImage>()

    var body: some View {
        Group {
            if let image = image ?? Self.cache.object(forKey: path as NSString) {
                Image(uiImage: image).resizable().scaledToFit()
            } else if !failed {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.tertiarySystemFill))
                    .overlay(ProgressView())
                    .frame(height: 140)
            }
        }
        .task(id: path) { @MainActor in
            guard Self.cache.object(forKey: path as NSString) == nil else { return }
            guard let data = try? await PaiHost.store.client.data(path), let loaded = UIImage(data: data) else {
                failed = true
                return
            }
            Self.cache.setObject(loaded, forKey: path as NSString)
            image = loaded
        }
    }
}

/// Pictures in a message, side by side, rounded.
@available(iOS 16.0, *)
struct PaiImageStrip: View {
    private let content: [Either]

    private enum Either {
        case path(String)
        case image(UIImage)
    }

    init(paths: [String]) { content = paths.map { .path($0) } }
    init(images: [UIImage]) { content = images.map { .image($0) } }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(content.enumerated()), id: \.offset) { _, item in
                Group {
                    switch item {
                    case let .path(path): PaiAuthedImage(path: path)
                    case let .image(image): Image(uiImage: image).resizable().scaledToFit()
                    }
                }
                .frame(maxWidth: content.count == 1 ? 240 : 120, maxHeight: 240)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }
}
