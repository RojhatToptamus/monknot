import Foundation
import MonknotCore
import XCTest
@testable import MonknotApp

/// What the on-device model reads about a note when it completes the writer's text: the note's
/// title, the section the caret is in, and the text before the paragraph. Without it, "Hi, I am
/// writing" can go on in any direction (design.md §10.10).
final class FlowCompletionDocumentTests: XCTestCase {
    func testTheTitleReachesTheModel() throws {
        let note = "# Rental Enquiry\n\nHi, I am writing"
        let context = try XCTUnwrap(context(note))
        XCTAssertEqual(context.text, "Hi, I am writing", "The model continues the paragraph")
        XCTAssertEqual(context.document, FlowCompletionDocument(title: "Rental Enquiry", section: nil, earlier: ""))

        let request = try XCTUnwrap(FlowProseCompletionRequest(context: context.text, document: context.document))
        XCTAssertEqual(
            FlowProseCompletionPrompt.prompt(for: request),
            "Title: Rental Enquiry\nText to continue:\nHi, I am writing"
        )
    }

    func testTheSectionAndEarlierTextComeWithTheTitle() throws {
        let note = """
        # Offsite plan

        We booked the lake house for two nights in May.

        ## Travel

        The bus leaves the office at
        """
        let context = try XCTUnwrap(context(note))
        XCTAssertEqual(context.document.title, "Offsite plan")
        XCTAssertEqual(context.document.section, "Travel")
        XCTAssertEqual(
            context.document.earlier,
            "We booked the lake house for two nights in May.\n\n## Travel"
        )
        let request = try XCTUnwrap(FlowProseCompletionRequest(context: context.text, document: context.document))
        XCTAssertEqual(
            FlowProseCompletionPrompt.prompt(for: request),
            """
            Title: Offsite plan
            Section: Travel
            Earlier text:
            We booked the lake house for two nights in May.

            ## Travel
            Text to continue:
            The bus leaves the office at
            """
        )
    }

    func testANoteWithoutAHeadingIsTitledByItsName() {
        let note = "Thanks for the call today. I will send"
        XCTAssertEqual(
            EditorFlowProseContextPlanner.document(in: note, before: 0, documentName: "Quarterly report").title,
            "Quarterly report"
        )
        XCTAssertNil(
            EditorFlowProseContextPlanner.document(in: note, before: 0, documentName: "Untitled 3").title,
            "A name the app made up says nothing about the note"
        )
        XCTAssertEqual(
            EditorFlowProseContextPlanner.document(
                in: "## Ideas\n\nThe first one is",
                before: 11,
                documentName: "Brainstorm"
            ).title,
            "Brainstorm",
            "A second-level heading at the top is a section, not the title"
        )
    }

    func testFrontMatterAndCodeAreLeftOut() throws {
        let note = """
        ---
        tags: [draft]
        ---
        # Release notes

        ```swift
        let secret = "do not read"
        ```

        This release makes search
        """
        let context = try XCTUnwrap(context(note))
        XCTAssertEqual(context.document.title, "Release notes")
        XCTAssertEqual(context.document.earlier, "", "Only code lies between the title and the paragraph")
    }

    func testACommentInCodeIsNotASection() throws {
        let note = """
        # Setup notes

        ## Install

        ```bash
        # install the dependencies
        npm install
        ```

        After that, the app
        """
        let context = try XCTUnwrap(context(note))
        XCTAssertEqual(context.document.section, "Install", "A shell comment in a code block is not a heading")
        XCTAssertEqual(context.document.earlier, "## Install")
    }

    func testCodeTheBudgetCutsLeavesNoCodeAndKeepsTheTextAfterIt() throws {
        let code = (1...120).map { "let value\($0) = \($0)" }.joined(separator: "\n")
        let note = "# Notes\n\n```swift\n\(code)\n```\n\nThe loop above prints each value.\n\nSo the next step is"
        let context = try XCTUnwrap(context(note))
        XCTAssertEqual(context.document.title, "Notes")
        XCTAssertEqual(
            context.document.earlier,
            "The loop above prints each value.",
            "The window starts inside the code block, which still is not prose"
        )
    }

    func testALongNoteCostsWhatAShortOneDoes() throws {
        let paragraphs = (1...20_000).map { "Paragraph \($0) says something about the plan." }
        let note = "# Long note\n\n" + paragraphs.joined(separator: "\n\n") + "\n\nThe end says"
        let caret = NSRange(location: (note as NSString).length, length: 0)
        let protectedRanges = FlowProtectedRangeService().protectedRanges(in: note, mode: .markdown)
        XCTAssertEqual(
            EditorFlowProseContextPlanner.context(
                in: note,
                selectedRange: caret,
                protectedRanges: protectedRanges,
                documentName: nil
            )?.document.title,
            "Long note"
        )
        // The pipeline plans a completion on the main thread at every pause and again to check it
        // is still current, so planning reads near the caret, never the whole note.
        let started = ContinuousClock.now
        for _ in 0..<100 {
            _ = EditorFlowProseContextPlanner.context(
                in: note,
                selectedRange: caret,
                protectedRanges: protectedRanges,
                documentName: nil
            )
        }
        let budget: Duration = ProcessInfo.processInfo.environment["CI"] == nil ? .milliseconds(100) : .milliseconds(400)
        XCTAssertLessThan(started.duration(to: .now), budget)
    }

    func testEarlierTextIsTheNearestWithinItsBudget() throws {
        let filler = (1...80).map { "Sentence \($0) of the long introduction." }.joined(separator: " ")
        let note = "# Long note\n\n\(filler)\n\nThe last paragraph says"
        let context = try XCTUnwrap(context(note))
        let earlier = context.document.earlier
        XCTAssertLessThanOrEqual((earlier as NSString).length, EditorFlowProseContextPlanner.earlierTextBudget)
        XCTAssertTrue(earlier.hasSuffix("Sentence 80 of the long introduction."), "The text nearest the caret")
        XCTAssertFalse(earlier.contains("Sentence 1 of"), "The start beyond the budget is left out")
    }

    func testACompletionBelongsToItsNote() throws {
        let cache = FlowProseCompletionCache()
        let enquiry = FlowCompletionDocument(title: "Rental Enquiry", section: nil, earlier: "")
        let story = FlowCompletionDocument(title: "Short story", section: nil, earlier: "")
        let request = try XCTUnwrap(FlowProseCompletionRequest(context: "Hi, I am writing", document: enquiry))
        cache.store(" to ask about the garden flat.", for: request)

        XCTAssertEqual(
            cache.lookup(try XCTUnwrap(FlowProseCompletionRequest(context: "Hi, I am writing to", document: enquiry))),
            .completion(continuation: " ask about the garden flat.", continuesTypedText: true)
        )
        XCTAssertNil(
            cache.lookup(try XCTUnwrap(FlowProseCompletionRequest(context: "Hi, I am writing", document: story))),
            "The same words in another note are not completed the same way"
        )
    }

    private func context(_ note: String) -> EditorFlowProseContext? {
        EditorFlowProseContextPlanner.context(
            in: note,
            selectedRange: NSRange(location: (note as NSString).length, length: 0),
            protectedRanges: FlowProtectedRangeService().protectedRanges(in: note, mode: .markdown),
            documentName: nil
        )
    }
}
