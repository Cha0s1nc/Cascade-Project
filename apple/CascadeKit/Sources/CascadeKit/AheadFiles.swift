import Foundation

/// The next song, whole, on disk before it is needed. AVQueuePlayer starts reading
/// the item behind the playing one late, so on a slow or far away server a song
/// that was "preloaded" could still begin with a wait; a file never does.
///
/// Not a download (OfflineLibrary): it lives in Caches, only the songs being played
/// around now are kept, and a new session starts empty.
actor AheadFiles {
    private let folder: URL

    init(folder: URL = URL.cachesDirectory.appending(path: "ahead", directoryHint: .isDirectory)) {
        self.folder = folder
        try? FileManager.default.removeItem(at: folder)
    }

    /// The song's file, fetched from `url` unless it is here already. Nil when it did not
    /// arrive whole; the stream is played then. Every file but this one and `keeping`'s goes.
    func file(for id: String, from url: URL, keeping: Set<String>) async -> URL? {
        let kept = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in kept where file.itemId != id && !keeping.contains(file.itemId) { try? FileManager.default.removeItem(at: file) }
        if let here = kept.first(where: { $0.itemId == id }) { return here }

        guard let (loaded, response) = try? await ProxyConnection.shared.session(for: url).download(from: url) else { return nil }
        defer { try? FileManager.default.removeItem(at: loaded) }
        let size = (try? loaded.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard !Task.isCancelled, let http = response as? HTTPURLResponse,
              Self.isWhole(status: http.statusCode, expected: http.expectedContentLength, received: size) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The extension is how AVFoundation knows what a file is, and the stream's address carries it.
        let file = folder.appending(path: url.pathExtension.isEmpty ? id : "\(id).\(url.pathExtension)")
        try? FileManager.default.removeItem(at: file)
        return (try? FileManager.default.moveItem(at: loaded, to: file)) == nil ? nil : file
    }

    /// A whole song: a partial answer, an error page or a connection dropped halfway is not
    /// one. Without a length to check against it cannot be known, so that counts as no.
    static func isWhole(status: Int, expected: Int64, received: Int) -> Bool {
        status == 200 && expected > 0 && Int64(received) == expected
    }
}

private extension URL {
    var itemId: String { deletingPathExtension().lastPathComponent }
}
