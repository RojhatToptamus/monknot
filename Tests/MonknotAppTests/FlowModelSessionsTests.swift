import Foundation
import XCTest
@testable import MonknotApp

/// What makes the on-device model answer sooner without changing what it answers: completions it
/// already gave come back at once, and a streamed completion stops where Flow would cut it anyway.
final class FlowModelSessionsTests: XCTestCase {
    private let english = Locale(identifier: "en_US")

    // MARK: - Completion cache

    func testTheSameContextGetsItsCompletionBack() throws {
        let cache = FlowProseCompletionCache()
        let request = try makeRequest("We kept the plan short")
        XCTAssertNil(cache.lookup(request), "Nothing is remembered before the model answered")

        cache.store(" because the team was small.", for: request)

        XCTAssertEqual(
            cache.lookup(request),
            .completion(continuation: " because the team was small.", continuesTypedText: false)
        )
        XCTAssertNil(
            cache.lookup(try makeRequest("We kept the plan short", locale: Locale(identifier: "en_GB"))),
            "A completion belongs to the language it was asked in"
        )
    }

    func testTypingTheStartOfACompletionLeavesItsRest() throws {
        let cache = FlowProseCompletionCache()
        cache.store(" because the team was small.", for: try makeRequest("We kept the plan short"))

        XCTAssertEqual(
            cache.lookup(try makeRequest("We kept the plan short bec")),
            .completion(continuation: "ause the team was small.", continuesTypedText: true)
        )
        XCTAssertEqual(
            cache.lookup(try makeRequest("We kept the plan short because the ")),
            .completion(continuation: "team was small.", continuesTypedText: true)
        )
        XCTAssertNil(
            cache.lookup(try makeRequest("We kept the plan short since")),
            "Text that leaves the completion is not its start"
        )
        XCTAssertNil(
            cache.lookup(try makeRequest("We kept the plan short Because")),
            "Typing through a completion matches it exactly, case included"
        )
        XCTAssertNil(
            cache.lookup(try makeRequest("We kept the plan short because the team was small")),
            "A rest of only punctuation is not worth showing"
        )
    }

    func testAContextTheModelAnsweredWithNothingIsNotAskedAgain() throws {
        let cache = FlowProseCompletionCache()
        let request = try makeRequest("Our notes say")
        cache.store(nil, for: request)

        XCTAssertEqual(cache.lookup(request), .nothing)
        XCTAssertNil(
            cache.lookup(try makeRequest("Our notes say that")),
            "Nothing remembered for a context says nothing about longer ones"
        )

        cache.store(" the launch moved.", for: request)
        XCTAssertEqual(
            cache.lookup(request),
            .completion(continuation: " the launch moved.", continuesTypedText: false),
            "A newer answer replaces the old one"
        )
    }

    func testTheCacheKeepsOnlyTheMostRecentlyUsedCompletions() throws {
        let cache = FlowProseCompletionCache(capacity: 2)
        let first = try makeRequest("The first draft")
        let second = try makeRequest("The second draft")
        let third = try makeRequest("The third draft")
        cache.store(" is done.", for: first)
        cache.store(" is close.", for: second)
        XCTAssertNotNil(cache.lookup(first), "Using the first keeps it")

        cache.store(" is new.", for: third)

        XCTAssertNotNil(cache.lookup(first))
        XCTAssertNil(cache.lookup(second), "The least recently used completion goes first")
        XCTAssertNotNil(cache.lookup(third))

        cache.removeAll()
        XCTAssertNil(cache.lookup(first))
        XCTAssertNil(cache.lookup(third))
    }

    func testTypingThroughNeverSplitsACharacter() throws {
        let cache = FlowProseCompletionCache()
        // "café" spelled with a combining accent, and a flag of two regional indicators.
        cache.store(" at the cafe\u{0301} by the 🇫🇷 flag", for: try makeRequest("We met"))

        XCTAssertNil(
            cache.lookup(try makeRequest("We met at the cafe")),
            "The rest would start with the accent of the e already typed"
        )
        XCTAssertNil(cache.lookup(try makeRequest("We met at the cafe\u{0301} by the \u{1F1EB}")))
        XCTAssertEqual(
            cache.lookup(try makeRequest("We met at the cafe\u{0301}")),
            .completion(continuation: " by the 🇫🇷 flag", continuesTypedText: true)
        )
    }

    // MARK: - Streaming

    func testAStreamedCompletionStopsAtItsFirstLineBreak() {
        XCTAssertEqual(
            FlowProseCompletionStream.cut(" and kept going.").isFinal,
            false,
            "Nothing ends a short line"
        )
        let cut = FlowProseCompletionStream.cut(" and kept going.\n\nThe next part")
        XCTAssertEqual(cut.text, " and kept going.")
        XCTAssertTrue(cut.isFinal)

        let leading = FlowProseCompletionStream.cut("\n and kept")
        XCTAssertEqual(leading.text, "\n and kept", "A line break before the first word is leading space")
        XCTAssertFalse(leading.isFinal)
        XCTAssertFalse(FlowProseCompletionStream.cut("  ").isFinal)
    }

    func testAStreamedCompletionStopsOnceItsShownWordsAreComplete() {
        let eight = " one two three four five six seven eight"
        XCTAssertFalse(
            FlowProseCompletionStream.cut(eight).isFinal,
            "The eighth word may still be growing"
        )
        let ninth = FlowProseCompletionStream.cut(eight + " ni")
        XCTAssertTrue(ninth.isFinal)
        XCTAssertEqual(
            FlowProseCompletionSanitizer.sanitize(ninth.text, context: "Count with me"),
            " one two three four five six seven eight",
            "The sanitizer still decides what is shown"
        )
    }

    func testAStreamedCompletionStopsBeforeTheSanitizerWouldRefuseIt() {
        let long = " " + String(repeating: "abcdefghij", count: 12)
        let cut = FlowProseCompletionStream.cut(long)
        XCTAssertTrue(cut.isFinal)
        XCTAssertEqual(cut.text.count, FlowProseCompletionStream.maximumStreamedGraphemeCount)
    }

    // MARK: - Helpers

    private func makeRequest(_ context: String, locale: Locale? = nil) throws -> FlowProseCompletionRequest {
        try XCTUnwrap(FlowProseCompletionRequest(context: context, locale: locale ?? english))
    }
}
