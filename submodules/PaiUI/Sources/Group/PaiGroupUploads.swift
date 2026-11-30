import Foundation
import UniformTypeIdentifiers

/// What the composer attaches, within the box's limits for one message (`POST /group/message`: at most 8 files, 25 MB
/// each), checked before anything is read or sent; a file is read off the main thread.
enum PaiGroupUploads {
    static let maxCount = 8
    static let maxBytes = 25 * 1024 * 1024

    enum Refusal: LocalizedError {
        case tooMany
        case tooLarge(name: String)
        case unreadable(name: String, underlying: Error)

        var errorDescription: String? {
            switch self {
            case .tooMany: return "At most \(PaiGroupUploads.maxCount) attachments in one message."
            case let .tooLarge(name): return "\(name) is over 25 MB."
            case let .unreadable(name, underlying): return "Could not read \(name): \(underlying.localizedDescription)"
            }
        }
    }

    /// A picked file's bytes, refused past the size limit before it is read.
    static func read(file url: URL) async throws -> PaiUpload {
        try await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let name = url.lastPathComponent
            do {
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= maxBytes else { throw Refusal.tooLarge(name: name) }
                let data = try Data(contentsOf: url)
                let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                return PaiUpload(name: name, mediaType: type, data: data)
            } catch let refusal as Refusal {
                throw refusal
            } catch {
                throw Refusal.unreadable(name: name, underlying: error)
            }
        }.value
    }
}
