import CoreTransferable
import UniformTypeIdentifiers
import Foundation

struct GalleryVideo: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            // Photos owns the provider URL only for this callback.
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("AdraSubs-\(UUID().uuidString)")
                .appendingPathExtension(received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: destination)
            return GalleryVideo(url: destination)
        }
    }
}
