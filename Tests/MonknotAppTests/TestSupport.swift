import AppKit
import XCTest
@testable import MonknotApp

/// Waits until `condition` holds, looking every few milliseconds; false when it never did in time.
@MainActor
func waitUntil(timeout: TimeInterval = 5, _ condition: @MainActor () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
    return await condition()
}

/// As `waitUntil`, but fails the test at the caller's line and ends it when the time runs out.
@MainActor
func waitOrFail(
    timeout: TimeInterval = 5,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ condition: @MainActor () async -> Bool
) async throws {
    guard await waitUntil(timeout: timeout, condition) else {
        XCTFail("The condition did not hold in time", file: file, line: line)
        throw CancellationError()
    }
}

extension XCTestCase {
    /// An empty folder of the test's own, removed when the test ends.
    func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MonknotTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }
}
