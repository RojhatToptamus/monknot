import Foundation
import XCTest
@testable import MonknotApp

final class FlowProseCompletionServiceTests: XCTestCase {
    func testRequestEnforcesBoundAndRejectsNonWhitespaceControls() {
        let locale = Locale(identifier: "en_US")
        let exactBound = String(
            repeating: "a",
            count: FlowProseCompletionRequest.maximumContextUTF16Length
        )

        let request = FlowProseCompletionRequest(context: exactBound, locale: locale)
        XCTAssertEqual(request?.context, exactBound)
        XCTAssertEqual(request?.locale.identifier, locale.identifier)
        XCTAssertNotNil(FlowProseCompletionRequest(context: "First line\nSecond line"))

        XCTAssertNil(FlowProseCompletionRequest(context: " \n\t "))
        XCTAssertNil(FlowProseCompletionRequest(context: exactBound + "a"))
        XCTAssertNil(FlowProseCompletionRequest(context: "unsafe\u{0000}context"))
    }

    func testInjectedCompletionReceivesTokenLimitAndSanitizesModelOutput() async throws {
        let recorder = FlowProseCompletionRecorder()
        let service = FlowProseCompletionService { request, maximumResponseTokens in
            await recorder.record(
                request: request,
                maximumResponseTokens: maximumResponseTokens
            )
            return "“We can write faster by keeping the next idea in view.”"
        }
        let request = try XCTUnwrap(FlowProseCompletionRequest(
            context: "We can write faster",
            locale: Locale(identifier: "en_US")
        ))

        let result = await service.completion(for: request)
        let snapshot = await recorder.snapshot()

        XCTAssertEqual(result, .success(" by keeping the next idea in view."))
        XCTAssertEqual(snapshot.request, request)
        XCTAssertEqual(
            snapshot.maximumResponseTokens,
            FlowProseCompletionService.maximumResponseTokens
        )
    }

    /// A completion is inserted as it stands: quotes, line breaks and a repeated start are taken off,
    /// it is cut after eight words, and it brings the space the text before it lacks.
    func testACompletionIsShownReadyToInsert() {
        let parks = "We can outline why public parks matter in dense cities."
        for (context, output, shown) in [
            ("A concise opening", "\n \"will help the reader.\" \n", " will help the reader."),
            ("A clear draft keeps the whole team moving", "A clear draft keeps the whole team moving toward a decision", " toward a decision"),
            ("A clear draft keeps the whole team moving", "the whole team moving toward a decision", " toward a decision"),
            // Cut after eight words.
            ("Continue", (1...9).map { "word\($0)" }.joined(separator: " ") + ".", " " + (1...8).map { "word\($0)" }.joined(separator: " ")),
            ("Hello", "world", " world"), ("Hello ", "world", "world"), ("Pause", ", then continue", ", then continue"), ("你好", "世界更好", "世界更好"),
            // The topic may come again.
            (parks, "Public parks are important for every neighborhood.", " Public parks are important for every neighborhood."),
            (parks, "Public parks remain vital to urban health.", " Public parks remain vital to urban health."),
            (parks, "That makes equal access the first planning question.", " That makes equal access the first planning question."),
            // Only small words come again.
            ("We agreed that this direction gives the team a stable plan", "that this time we should ask for customer feedback", " that this time we should ask for customer"),
            ("The plan from yesterday needs one more review", "the plan should leave room for revision", " the plan should leave room for revision"),
            ("We can make this useful for readers", "We can make every section easier to scan", " We can make every section easier to scan"),
            // A label the model writes for its answer is not part of the text; the writer's own colons are.
            ("We went over the open", "questions. Next words: and", " questions."),
            ("The short", "answer: not before spring", " answer: not before spring"),
            ("Please bring the", "following: a pen and paper", " following: a pen and paper"),
            // Numbers that look a little like addresses.
            ("This", "version 2.1 improves the draft", " version 2.1 improves the draft"),
            ("This", "the ratio stays 3.2 to 1", " the ratio stays 3.2 to 1"),
        ] {
            XCTAssertEqual(FlowProseCompletionSanitizer.sanitize(output, context: context), shown, "\(context) | \(output)")
        }
    }

    func testServiceRejectsTypoCorrectedRestatementOfContext() async throws {
        let service = FlowProseCompletionService { _, _ in
            "Hello, I’m writing this to express that I’m…"
        }
        let request = try XCTUnwrap(FlowProseCompletionRequest(
            context: "Hello im wiritng this to exprs that"
        ))

        let completion = await service.completion(for: request)

        XCTAssertEqual(completion, .validationRejected)
    }

    /// What does not go on from the text is not shown: the text said again or corrected, more than one
    /// clause, Markdown, addresses, and characters nobody sees.
    func testACompletionThatDoesNotContinueTheTextIsNotShown() {
        let hello = "Hello im wiritng this to exprs that"
        for (context, output) in [
            (hello, "and Hello, I’m writing this to express that I’m ready."),
            ("A focused draft helps readers decide. After that we compare the options with the budget timeline owners risks evidence and launch criteria",
             "A focused draft helps readers decide before lunch."),
            ("WHEN IM CLEAR ABOUT THE GOAL we move faster", "When I’m clear about the goal, the team can move."),
            ("I am writng", "writing clearly."), ("We already chose the", "the next step."), ("We typed teh", "the next step."), ("We agreed adn", "and then continue."),
            ("The report concludes",
             "with a broad and generic discussion that repeats the topic, summarizes every earlier point, introduces a new recommendation, and continues far beyond one short useful clause."),
            ("Continue", String(repeating: "a", count: 65)),
            ("For more details", "visit example.com tomorrow"),
            ("We went over the open questions.", "Next words:"),
            ("We went over the open questions.", "Next words: and"),
            ("We went over the open questions.", "We went over the open questions. Next words: and"),
        ] + [
            "will\ninterrupt typing", "**will interrupt typing**", "[the next idea](https://example.com)", "`inline code`", "<em>formatted text</em>",
            "- a list item", "1. a numbered item", "1) another numbered item", "visit https://example.com", "email editor@example.com tomorrow",
            "open example.com/path", "open example.com?x=1", "open example.com#fragment", "?x=1", "#fragment", "connect to 192.0.2.1/path",
            "hidden\u{0000}control", "zero\u{200B}width", "direction\u{202E}override", "private\u{E000}use",
        ].map({ ("This", $0) }) {
            XCTAssertNil(FlowProseCompletionSanitizer.sanitize(output, context: context), "\(context) | \(output.debugDescription)")
        }
    }

    func testTabTakesAWordWithItsPunctuationAndTheSpaceAfterIt() {
        for (text, taken, rest) in [
            (" improving, writing quality", " improving, ", "writing quality"),
            (" improving—writing quality", " improving—", "writing quality"),
            (" improving,\nwriting quality", " improving,", "\nwriting quality"),
            (" ✨ ", " ✨ ", ""),
        ] {
            XCTAssertEqual(
                FlowProseCompletionSanitizer.splitNextWord(from: text),
                FlowProseCompletionWordSplit(acceptedPrefix: taken, remainingSuffix: rest),
                text
            )
        }
        XCTAssertNil(FlowProseCompletionSanitizer.splitNextWord(from: " \t "))
    }
}

private actor FlowProseCompletionRecorder {
    private(set) var request: FlowProseCompletionRequest?
    private(set) var maximumResponseTokens: Int?

    func record(
        request: FlowProseCompletionRequest,
        maximumResponseTokens: Int
    ) {
        self.request = request
        self.maximumResponseTokens = maximumResponseTokens
    }

    func snapshot() -> (request: FlowProseCompletionRequest?, maximumResponseTokens: Int?) {
        (request, maximumResponseTokens)
    }
}
