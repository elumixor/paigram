import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// What the composer attaches, within the box's limits for one message (`POST /group/message`: at most 8 files, 25 MB
/// each, 100 MB together), checked before anything is sent. Files and photos are read, re-encoded and given their
/// thumbnail off the main thread.
enum PaiGroupUploads {
    static let maxCount = 8
    static let maxBytes = 25 * 1024 * 1024
    static let maxTotalBytes = 100 * 1024 * 1024
    /// The longest side of a picture's thumbnail in pixels: the widest place it shows is 240 pt on a 3x screen.
    private static let thumbnailPixels = 720
    private static let jpegQuality: CGFloat = 0.85

    enum Refusal: LocalizedError {
        case tooMany
        case tooLarge(name: String)
        case tooMuch
        case notAPicture(name: String)
        case unreadable(name: String, underlying: Error)

        var errorDescription: String? {
            switch self {
            case .tooMany: return "At most \(PaiGroupUploads.maxCount) attachments in one message."
            case let .tooLarge(name): return "\(name) is over \(PaiGroupUploads.maxBytes / 1024 / 1024) MB."
            case .tooMuch: return "At most \(PaiGroupUploads.maxTotalBytes / 1024 / 1024) MB of attachments in one message."
            case let .notAPicture(name): return "\(name) could not be read as a picture."
            case let .unreadable(name, underlying): return "Could not read \(name): \(underlying.localizedDescription)"
            }
        }
    }

    /// Whether one more attachment fits the message: checked before a pick is read and again once it has loaded, since
    /// several picks load at once.
    static func admit(_ upload: PaiUpload?, to uploads: [PaiUpload]) throws {
        guard uploads.count < maxCount else { throw Refusal.tooMany }
        let total = uploads.reduce(upload?.data.count ?? 0) { $0 + $1.data.count }
        guard total <= maxTotalBytes else { throw Refusal.tooMuch }
    }

    /// A picked photo as JPEG with its thumbnail.
    static func photo(_ data: Data) async throws -> PaiUpload {
        try await Task.detached(priority: .userInitiated) {
            let name = "photo-\(UUID().uuidString.prefix(8)).jpg"
            guard let jpeg = UIImage(data: data)?.jpegData(compressionQuality: jpegQuality) else { throw Refusal.notAPicture(name: "A photo") }
            guard jpeg.count <= maxBytes else { throw Refusal.tooLarge(name: "A photo") }
            return PaiUpload(name: name, mediaType: "image/jpeg", data: jpeg, thumbnail: thumbnail(jpeg))
        }.value
    }

    /// A picked file's bytes, refused past the size limit before it is read; a picture gets its thumbnail.
    static func read(file url: URL) async throws -> PaiUpload {
        try await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let name = url.lastPathComponent
            do {
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= maxBytes else { throw Refusal.tooLarge(name: name) }
                let data = try Data(contentsOf: url)
                let type = UTType(filenameExtension: url.pathExtension)
                let picture = type?.conforms(to: .image) == true ? thumbnail(data) : nil
                return PaiUpload(name: name, mediaType: type?.preferredMIMEType ?? "application/octet-stream", data: data, thumbnail: picture)
            } catch let refusal as Refusal {
                throw refusal
            } catch {
                throw Refusal.unreadable(name: name, underlying: error)
            }
        }.value
    }

    /// A small decoded copy of a picture, upright, so the screens never decode the full photo while they draw.
    private static func thumbnail(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailPixels,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }
}
