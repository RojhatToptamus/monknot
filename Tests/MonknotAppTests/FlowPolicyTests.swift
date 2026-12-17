import AppKit
import Foundation
import XCTest
@testable import MonknotApp

final class FlowPolicyTests: XCTestCase {
    func testFlowCheckerTypesFollowSpellingAndGrammarPreferences() {
        let spelling = EditorFlowCheckingTypes.value(for: EditorTextCheckingOptions(
            checksSpelling: true,
            checksGrammar: false
        ))
        XCTAssertNotEqual(spelling & NSTextCheckingResult.CheckingType.orthography.rawValue, 0)
        XCTAssertNotEqual(spelling & NSTextCheckingResult.CheckingType.spelling.rawValue, 0)
        XCTAssertNotEqual(spelling & NSTextCheckingResult.CheckingType.correction.rawValue, 0)
        XCTAssertEqual(spelling & NSTextCheckingResult.CheckingType.grammar.rawValue, 0)

        let grammar = EditorFlowCheckingTypes.value(for: EditorTextCheckingOptions(
            checksSpelling: false,
            checksGrammar: true
        ))
        XCTAssertNotEqual(grammar & NSTextCheckingResult.CheckingType.orthography.rawValue, 0)
        XCTAssertNotEqual(grammar & NSTextCheckingResult.CheckingType.spelling.rawValue, 0)
        XCTAssertNotEqual(grammar & NSTextCheckingResult.CheckingType.correction.rawValue, 0)
        XCTAssertNotEqual(grammar & NSTextCheckingResult.CheckingType.grammar.rawValue, 0)
    }

    /// The sentence that ends at the caret is checked: closing quotes and brackets belong to it, line
    /// wraps do not end it, and it stops at the Markdown block it is in. One with an abbreviation in
    /// it is checked whole but not fixed at once, since it may be two.
    func testTheSentenceAtTheCaretIsChecked() throws {
        let rows: [(text: String, sentence: String, isComplete: Bool)] = [
            ("teh.”", "teh.”", true), ("teh.”)", "teh.”)", true), ("teh.]", "teh.]", true), ("teh.}", "teh.}", true),
            ("Jan. tenth is teh.", "Jan. tenth is teh.", false),
            ("Corp. headquarters has teh issue.", "Corp. headquarters has teh issue.", false),
            ("The first draft lists every open question,\nbut the second draft answers only three.",
             "The first draft lists every open question,\nbut the second draft answers only three.", true),
            ("In the final note, Sofia asked,\n“Is the packages ready for the Berlin office.”",
             "In the final note, Sofia asked,\n“Is the packages ready for the Berlin office.”", true),
            ("The list [check the lights and lock the door] is ready,\nand nothing else is open.",
             "The list [check the lights and lock the door] is ready,\nand nothing else is open.", true),
        ] + [
            "Earlier typo.\n\n", "Earlier typo. ", "- Earlier list typo.\n", "```swift\nlet value = 1\n```\n", "> Earlier quoted typo.\n", "# Earlier heading\n",
        ].map { ($0 + "Current teh.", "Current teh.", true) }
        for row in rows {
            let text = row.text as NSString
            let plan = try XCTUnwrap(EditorFlowCheckPlanner.plan(in: row.text, selectedRange: NSRange(location: text.length, length: 0)), row.text)
            XCTAssertEqual(text.substring(with: plan.range), row.sentence, row.text)
            XCTAssertEqual(plan.offersSentenceBatch, row.isComplete, row.text)
            XCTAssertEqual(plan.isBatchSafe, row.isComplete, row.text)
        }
    }

    func testConcreteCorrectionResolverReturnsSpellingAndExactGrammarRanges() {
        let source = "teh sentence are here"
        let spellingRange = (source as NSString).range(of: "teh")
        let sentenceRange = (source as NSString).range(of: "sentence are")
        let grammarRange = (source as NSString).range(of: "are")
        let relativeGrammarRange = NSRange(
            location: grammarRange.location - sentenceRange.location,
            length: grammarRange.length
        )
        let spelling = NSTextCheckingResult.correctionCheckingResult(
            range: spellingRange,
            replacementString: "the"
        )
        let grammar = NSTextCheckingResult.grammarCheckingResult(
            range: sentenceRange,
            details: [[
                NSGrammarRange: NSValue(range: relativeGrammarRange),
                NSGrammarCorrections: ["is"],
            ]]
        )

        let corrections = EditorFlowCorrectionResolver.concreteCorrections(
            in: source,
            caretUTF16Offset: (source as NSString).length,
            results: [spelling, grammar]
        )

        XCTAssertEqual(corrections, [
            EditorFlowCorrectionCandidate(
                range: spellingRange,
                replacementText: "the",
                kind: .spelling
            ),
            EditorFlowCorrectionCandidate(
                range: grammarRange,
                replacementText: "is",
                kind: .grammar
            ),
        ])
    }

    func testCorrectionResolverPreservesPrimaryAndBoundsDeduplicatedReviewCandidates() throws {
        let source = "Please verfy and notifiy owners."
        let sourceValue = source as NSString
        let verfyRange = sourceValue.range(of: "verfy")
        let notifiyRange = sourceValue.range(of: "notifiy")
        let results = [
            NSTextCheckingResult.correctionCheckingResult(
                range: verfyRange,
                replacementString: "very"
            ),
            NSTextCheckingResult.spellCheckingResult(range: verfyRange),
            NSTextCheckingResult.correctionCheckingResult(
                range: notifiyRange,
                replacementString: "notify"
            ),
            NSTextCheckingResult.spellCheckingResult(range: notifiyRange),
        ]
        let lookups = try XCTUnwrap(EditorFlowCorrectionResolver.spellingCandidateLookups(
            in: source,
            caretUTF16Offset: sourceValue.length,
            results: results
        ))
        XCTAssertEqual(lookups, [
            EditorFlowSpellingCandidateLookup(
                range: verfyRange,
                primaryReplacement: "very"
            ),
            EditorFlowSpellingCandidateLookup(
                range: notifiyRange,
                primaryReplacement: "notify"
            ),
        ])
        XCTAssertEqual(
            EditorFlowCorrectionResolver.spellingReviewReplacements(
                in: source,
                lookup: lookups[0],
                candidateResults: [
                    NSTextCheckingResult.replacementCheckingResult(
                        range: verfyRange,
                        replacementString: "verfy "
                    ),
                    NSTextCheckingResult.replacementCheckingResult(
                        range: verfyRange,
                        replacementString: "verify "
                    ),
                    NSTextCheckingResult.replacementCheckingResult(
                        range: verfyRange,
                        replacementString: "very "
                    ),
                    NSTextCheckingResult.replacementCheckingResult(
                        range: verfyRange,
                        replacementString: "Verny "
                    ),
                    NSTextCheckingResult.replacementCheckingResult(
                        range: verfyRange,
                        replacementString: "verify"
                    ),
                ]
            ),
            ["very", "verify", "Verny"]
        )
        XCTAssertEqual(
            EditorFlowCorrectionResolver.spellingReviewReplacements(
                in: source,
                lookup: lookups[1],
                candidateResults: [
                    NSTextCheckingResult.replacementCheckingResult(
                        range: notifiyRange,
                        replacementString: "notifiy "
                    ),
                    NSTextCheckingResult.replacementCheckingResult(
                        range: notifiyRange,
                        replacementString: "notify "
                    ),
                ]
            ),
            ["notify"]
        )
        let echoedResults = (0..<EditorFlowCorrectionResolver.maximumRawSpellingCandidateResultCount)
            .map { _ in
                NSTextCheckingResult.replacementCheckingResult(
                    range: verfyRange,
                    replacementString: "verfy "
                )
            }
        XCTAssertEqual(
            EditorFlowCorrectionResolver.spellingReviewReplacements(
                in: source,
                lookup: lookups[0],
                candidateResults: echoedResults + [
                    NSTextCheckingResult.replacementCheckingResult(
                        range: verfyRange,
                        replacementString: "verify "
                    ),
                ]
            ),
            ["very"]
        )
    }

    func testCorrectionResolverRejectsAmbiguousGrammarChoices() {
        let source = "They is ready"
        let range = (source as NSString).range(of: "is")
        let result = NSTextCheckingResult.grammarCheckingResult(
            range: range,
            details: [[NSGrammarCorrections: ["are", "were"]]]
        )

        XCTAssertTrue(EditorFlowCorrectionResolver.concreteCorrections(
            in: source,
            caretUTF16Offset: NSMaxRange(range),
            results: [result]
        ).isEmpty)
    }

    /// The model's answer becomes edits that rebuild it from the sentence, words added, dropped or
    /// split included, unless it is another text or changes what is not prose.
    func testAModelsAnswerBecomesEditsOfTheSentence() throws {
        for (original, candidate) in [
            ("Could u snd the route?", "Could you send the route?"),
            ("hey did the parcel arive yesturday was the box damagd can we call the shop tomorow qzpt",
             "Hey, did the parcel arrive yesterday? Was the box damaged? Can we call the shop tomorrow?"),
            ("yarin gelecem.", "Yarın geleceğim."),
            ("A courier courier arrived before noon.", "A courier arrived before noon."),
            ("After review we can send it.", "After review, we can send it."),
        ] {
            let edits = try XCTUnwrap(EditorFlowAIRepairValidator.edits(originalSentence: original, candidateSentence: candidate), original)
            let rebuilt = NSMutableString(string: original)
            for edit in edits.reversed() {
                rebuilt.replaceCharacters(in: edit.range, with: edit.replacementText)
            }
            XCTAssertEqual(rebuilt as String, candidate)
        }
        for (original, candidate) in [
            ("The report is ready.", "The report is ready."),
            ("The report is ready.", String(repeating: "A", count: 901)),
            ("Ship the report.", "I cannot help with that request."),
            ("Run build_target now.", "Run build_targets now."),
            ("Keep MK-204 with 17 fixes.", "Keep MK-205 with 18 fixes."),
            ("Keep **Launch Ready** exact.", "Keep *Launch Ready* exact."),
            ("Maya said, “Ship today.”", "Maya said, Ship today."),
            ("The total is €17.", "The total is $17."),
        ] {
            XCTAssertNil(
                EditorFlowAIRepairValidator.edits(originalSentence: original, candidateSentence: candidate),
                "\(original) | \(candidate.prefix(80))"
            )
        }
    }
}
