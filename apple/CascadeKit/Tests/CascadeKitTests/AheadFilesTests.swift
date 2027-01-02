import Foundation
import Testing
@testable import CascadeKit

@Suite struct AheadFilesTests {
    @Test func onlyAWholeSongCounts() {
        #expect(AheadFiles.isWhole(status: 200, expected: 1000, received: 1000))
        #expect(!AheadFiles.isWhole(status: 200, expected: 1000, received: 400))   // dropped halfway
        #expect(!AheadFiles.isWhole(status: 206, expected: 1000, received: 1000))  // a part of it
        #expect(!AheadFiles.isWhole(status: 401, expected: 20, received: 20))      // an error page
        #expect(!AheadFiles.isWhole(status: 200, expected: -1, received: 1000))    // no length given
        #expect(!AheadFiles.isWhole(status: 200, expected: 0, received: 0))
    }

    @Test func keepsOnlyTheSongsAroundNow() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ahead-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = AheadFiles(folder: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for id in ["old", "playing", "next"] { try Data("x".utf8).write(to: folder.appending(path: "\(id).flac")) }

        // Here already, so nothing is asked of the server.
        let found = await files.file(for: "next", from: URL(string: "http://127.0.0.1:9/next.flac")!, keeping: ["playing"])
        #expect(found?.lastPathComponent == "next.flac")
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(left == ["next.flac", "playing.flac"])
    }

    @Test func startsEmpty() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ahead-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder.appending(path: "old.flac"))
        _ = AheadFiles(folder: folder)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }
}
