import XCTest
@testable import MonknotCore

final class WorkspaceTextFileGuardTests: XCTestCase {
    /// A file is read as text only when it is UTF-8 without NUL bytes and within the size asked for;
    /// anything else says why it is not.
    func testOnlyUTF8TextWithinTheLimitIsRead() throws {
        for (name, bytes, expected) in [
            ("text", Data("héllo".utf8), Result<String, WorkspaceTextFileGuard.Error>.success("héllo")),
            ("an empty file", Data(), .success("")),
            ("past the limit", Data(repeating: 0x61, count: 2048), .failure(.fileTooLarge(path: "note.txt", size: 2048, maxBytes: 1024))),
            ("not UTF-8", Data([0xFF, 0xFE, 0x00, 0x00]), .failure(.unreadableEncoding(path: "note.txt"))),
            ("UTF-8 with NUL bytes", Data([0x41, 0x00, 0x00, 0x01, 0x42, 0x00, 0x7F]), .failure(.binaryContent(path: "note.txt"))),
        ] {
            let file = try makeTemporaryDirectory().appendingPathComponent("note.txt")
            try bytes.write(to: file)
            let read = Result { try WorkspaceTextFileGuard.readUTF8Text(from: file, maxBytes: 1024, cache: nil) }
                .mapError { $0 as! WorkspaceTextFileGuard.Error }
            XCTAssertEqual(read, expected, name)
        }
    }

    func testReadUTF8TextEnforcesMaxBytesBeforeReturningCachedText() throws {
        let root = try makeTemporaryDirectory()

        let file = root.appendingPathComponent("cached-large.txt")
        try String(repeating: "a", count: 2048).write(to: file, atomically: true, encoding: .utf8)

        let cache = WorkspaceTextContentCache()
        XCTAssertEqual(try WorkspaceTextFileGuard.readUTF8Text(from: file, maxBytes: 4096, cache: cache).count, 2048)

        XCTAssertThrowsError(
            try WorkspaceTextFileGuard.readUTF8Text(from: file, maxBytes: 1024, cache: cache)
        ) { error in
            guard case WorkspaceTextFileGuard.Error.fileTooLarge = error else {
                return XCTFail("Expected fileTooLarge, got \(error)")
            }
        }
    }

    /// A large binary under a source-like name is refused from its first bytes, and the cache
    /// remembers why, with that reason, until the file changes; text past the first bytes still reads.
    func testALargeBinaryIsRefusedFromItsFirstBytesAndRemembered() throws {
        let root = try makeTemporaryDirectory()
        let cache = WorkspaceTextContentCache()
        let binary = root.appendingPathComponent("libcore.out2")
        let image = root.appendingPathComponent("scan.out2")
        let text = root.appendingPathComponent("long.out2")
        try (Data("ELF".utf8) + Data(repeating: 0, count: 64 * 1024)).write(to: binary)
        try (Data([0x89, 0x50, 0x4E, 0x47]) + Data(repeating: 0x41, count: 64 * 1024)).write(to: image)
        // Text whose 8 KB prefix ends inside a two-byte character.
        try (String(repeating: "a", count: 8 * 1024 - 1) + String(repeating: "é", count: 8 * 1024)).write(to: text, atomically: true, encoding: .utf8)

        for (url, expected) in [
            (binary, WorkspaceTextFileGuard.Error.binaryContent(path: "libcore.out2")),
            (image, .unreadableEncoding(path: "scan.out2")),
        ] {
            for _ in 0..<2 {
                XCTAssertThrowsError(try WorkspaceTextFileGuard.readUTF8Text(from: url, cache: cache)) { error in
                    XCTAssertEqual(error as? WorkspaceTextFileGuard.Error, expected)
                }
            }
            XCTAssertEqual(cache.unreadableError(for: url), expected)
        }
        XCTAssertTrue(try WorkspaceTextFileGuard.readUTF8Text(from: text, cache: cache).hasSuffix("é"))
        XCTAssertNil(cache.unreadableError(for: text))

        try "now text".write(to: binary, atomically: true, encoding: .utf8)
        XCTAssertNil(cache.unreadableError(for: binary), "A changed file is read again")
        XCTAssertEqual(try WorkspaceTextFileGuard.readUTF8Text(from: binary, cache: cache), "now text")
    }

    /// One file that is not text must not fail the whole search or replace; it simply has no matches.
    func testSearchAndReplaceSkipFilesThatAreNotUTF8Text() throws {
        let root = try makeTemporaryDirectory()

        let note = root.appendingPathComponent("note.md")
        try "needle in a note\n".write(to: note, atomically: true, encoding: .utf8)
        let binary = root.appendingPathComponent("photo.txt")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x6E, 0x65, 0x65, 0x64, 0x6C, 0x65]).write(to: binary)
        let nulText = root.appendingPathComponent("zeros.txt")
        try Data("needle".utf8 + [0x00, 0x00]).write(to: nulText)
        let latin1 = root.appendingPathComponent("latin1.txt")
        try XCTUnwrap("needle café".data(using: .isoLatin1)).write(to: latin1)
        let documents = [binary, nulText, latin1, note].map { WorkspaceDocument(url: $0, rootURL: root) }

        for maxAutoIndexedTextBytes: Int64 in [0, 1024 * 1024] {
            let cache = WorkspaceTextContentCache()
            let batch = try WorkspaceSearchService(
                maxAutoIndexedTextBytes: maxAutoIndexedTextBytes,
                textCache: cache
            ).search(query: "needle", documents: documents)
            XCTAssertEqual(batch.results.map(\.documentID), [note.standardizedFileURL.path])
            XCTAssertEqual(batch.skippedLargeFileCount, 0)
        }

        let index = WorkspaceSearchIndex(textCache: WorkspaceTextContentCache())
        XCTAssertNoThrow(try index.rebuild(documents: documents))
        XCTAssertEqual(
            try index.search(query: "needle", documents: documents).results.map(\.documentID),
            [note.standardizedFileURL.path]
        )

        let replaced = try WorkspaceReplaceService(textCache: WorkspaceTextContentCache())
            .replaceAndWrite(find: "needle", replacement: "pin", documents: documents)
        XCTAssertEqual(replaced.fileResults.map(\.documentID), [note.standardizedFileURL.path])
        XCTAssertEqual(try Data(contentsOf: latin1), try XCTUnwrap("needle café".data(using: .isoLatin1)))
    }

    func testSavingKeepsAByteOrderMarkTheFileStartsWith() throws {
        let root = try makeTemporaryDirectory()
        let byteOrderMark = Data([0xEF, 0xBB, 0xBF])
        let marked = root.appendingPathComponent("marked.md")
        let plain = root.appendingPathComponent("plain.md")
        try (byteOrderMark + Data("# Old".utf8)).write(to: marked)
        try Data("# Old".utf8).write(to: plain)

        let loaded = try WorkspaceTextFileGuard.readUTF8Text(from: marked, cache: nil)
        XCTAssertEqual(loaded, "# Old")
        try WorkspaceTextFileGuard.writeUTF8Text("# New", to: marked)
        try WorkspaceTextFileGuard.writeUTF8Text("# New", to: plain)
        try WorkspaceConditionalTextWriter.write(
            "# Newer",
            to: marked,
            expecting: .present(try WorkspaceConditionalTextWriter.read(from: marked))
        )

        XCTAssertEqual(try Data(contentsOf: marked), byteOrderMark + Data("# Newer".utf8))
        XCTAssertEqual(try Data(contentsOf: plain), Data("# New".utf8))
    }
}
