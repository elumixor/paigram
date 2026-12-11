import PhotosUI
import UIKit
import UniformTypeIdentifiers

/// The composer's Photos and Files pickers, UIKit's own on the topmost controller (`PaiModal`). Each pick comes back as
/// one loader per item, read later by the composer against its limits. The picker keeps itself alive until it closes.
@available(iOS 16.0, *)
@MainActor
final class PaiGroupPicker: NSObject, PHPickerViewControllerDelegate, UIDocumentPickerDelegate {
    typealias Loader = @MainActor () async throws -> PaiUpload?

    private let picked: @MainActor ([Loader]) -> Void
    private static var shown: PaiGroupPicker?

    private init(picked: @escaping @MainActor ([Loader]) -> Void) {
        self.picked = picked
    }

    /// The photo library, pictures only, at most `limit` of them; no library permission is needed.
    static func photos(limit: Int, picked: @escaping @MainActor ([Loader]) -> Void) {
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = max(1, limit)
        let controller = PHPickerViewController(configuration: configuration)
        let picker = PaiGroupPicker(picked: picked)
        controller.delegate = picker
        show(controller, picker)
    }

    /// Any files, several at once, as copies the app owns.
    static func files(picked: @escaping @MainActor ([Loader]) -> Void) {
        let controller = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        controller.allowsMultipleSelection = true
        let picker = PaiGroupPicker(picked: picked)
        controller.delegate = picker
        show(controller, picker)
    }

    private static func show(_ controller: UIViewController, _ picker: PaiGroupPicker) {
        shown = picker
        PaiModal.present(controller)
    }

    private func close() {
        if Self.shown === self { Self.shown = nil }
    }

    nonisolated func picker(_ controller: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        let providers = results.map(\.itemProvider)
        MainActor.assumeIsolated {
            controller.dismiss(animated: true)
            picked(providers.map { provider -> Loader in { try await PaiGroupUploads.photo(Self.data(of: provider)) } })
            close()
        }
    }

    nonisolated func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        MainActor.assumeIsolated {
            picked(urls.map { url -> Loader in { try await PaiGroupUploads.read(file: url) } })
            close()
        }
    }

    nonisolated func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        MainActor.assumeIsolated { close() }
    }

    /// A picked picture's bytes in whatever image format the library keeps it (HEIC, PNG, JPEG).
    private static func data(of provider: NSItemProvider) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, error in
                if let data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: error ?? PaiGroupUploads.Refusal.notAPicture(name: "A photo"))
                }
            }
        }
    }
}
