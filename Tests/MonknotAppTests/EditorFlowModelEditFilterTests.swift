import Foundation
import XCTest
@testable import MonknotApp

/// Which of the on-device model's edits Flow offers: fixes to single words, never its commas,
/// capitals, added words, British-to-American spellings or rewritten phrases. The sentences are the
/// kinds of answer the model gave for real writing (design.md §10.10).
final class EditorFlowModelEditFilterTests: XCTestCase {
    func testMisspelledWordsTheCheckerFlaggedAreFixedOneByOne() throws {
        let sentence = "I recieved teh package yesterday."
        let offered = try offered(
            sentence,
            "I received the package yesterday.",
            flags: [flag(sentence, "recieved", ["received", "relieved"]), flag(sentence, "teh", ["the", "tea"])]
        )
        XCTAssertEqual(offered.map(\.replacementText), ["received", "the"], "Two neighbouring words are two fixes")
        XCTAssertEqual(apply(offered, to: sentence), "I received the package yesterday.")
    }

    func testTheModelPicksAmongAppleSuggestionsByContext() throws {
        let sentence = "When asing a new guest, start a new table."
        let offered = try offered(
            sentence,
            "When asking a new guest, start a new table.",
            flags: [flag(sentence, "asing", ["using", "asking", "sing"])]
        )
        XCTAssertEqual(apply(offered, to: sentence), "When asking a new guest, start a new table.")
    }

    func testAFlaggedWordIsNotReplacedWithAnUnrelatedWord() throws {
        let sentence = "Larkspur timers run synchronously."
        let offered = try offered(
            sentence,
            "Larks timers run synchronously.",
            flags: [flag(sentence, "Larkspur", [])]
        )
        XCTAssertEqual(offered, [], "A name the checker does not know is not renamed")
    }

    func testNamesAreNotRenamed() throws {
        let sentence = "In Foldr, the export path is flattend."
        let offered = try offered(
            sentence,
            "In Folder, the export path is flattened.",
            flags: [flag(sentence, "Foldr", []), flag(sentence, "flattend", ["flattened"])]
        )
        XCTAssertEqual(apply(offered, to: sentence), "In Foldr, the export path is flattened.")
        XCTAssertEqual(
            try self.offered("Their menu mixes Tapas and Soups.", "Their menu mixes tapas and Soups.", flags: []),
            [],
            "A capitalized word past the start of the sentence keeps its spelling"
        )
        let month = "We met in Febuary."
        XCTAssertEqual(
            apply(try self.offered(month, "We met in February.", flags: [flag(month, "Febuary", ["February"])]), to: month),
            "We met in February.",
            "unless Apple suggests the fix"
        )
    }

    func testAFlaggedWordTakesAppleSuggestionRatherThanAnotherWord() throws {
        let sentence = "The north gate would close, as owudl the others."
        XCTAssertEqual(
            try offered(sentence, "The north gate would close, as owl the others.", flags: [flag(sentence, "owudl", ["would"])]),
            []
        )
        XCTAssertEqual(
            apply(try offered(sentence, "The north gate would close, as would the others.", flags: [flag(sentence, "owudl", ["would"])]), to: sentence),
            "The north gate would close, as would the others."
        )
    }

    func testGrammarFixesToWordsTheCheckerAcceptedAreKept() throws {
        for (sentence, corrected) in [
            ("We was late because of the traffic.", "We were late because of the traffic."),
            ("He go to school every day.", "He goes to school every day."),
            ("The gallery owners approves your drawings.", "The gallery owners approve your drawings."),
            ("Its a beautiful day.", "It's a beautiful day."),
            ("It is bigger then the last one.", "It is bigger than the last one."),
            ("She ate a apple.", "She ate an apple."),
        ] {
            let offered = try offered(sentence, corrected, flags: [])
            XCTAssertEqual(apply(offered, to: sentence), corrected, sentence)
        }
    }

    func testStyleChangesAreLeftOutAndTheRestIsOffered() throws {
        let sentence = "For some rooms its pleasant to have a warm, coloured wall, and we agree."
        let offered = try offered(
            sentence,
            "For some rooms, it's pleasant to have a warm, colored wall and we agree.",
            flags: []
        )
        XCTAssertEqual(
            apply(offered, to: sentence),
            "For some rooms it's pleasant to have a warm, coloured wall, and we agree.",
            "The commas and the American spelling are left out; the apostrophe is kept"
        )
    }

    func testCapitalsChangeOnlyAtTheStartOfASentence() throws {
        XCTAssertEqual(
            try offered("you can use the lantern reset command.", "You can use the Lantern reset command.", flags: [])
                .map(\.replacementText),
            ["You"]
        )
        XCTAssertEqual(try offered("Then i left.", "Then I left.", flags: []).map(\.replacementText), ["I"])
        XCTAssertEqual(
            try offered("Visitors are not taking to the Tram line.", "Visitors are not taking to the tram line.", flags: []),
            []
        )
    }

    func testAddedWordsAreLeftOutAndRepeatedWordsRemoved() throws {
        XCTAssertEqual(
            try offered("Choose lamp that answers by changing its colour.", "Choose the lamp that answers by changing its colour.", flags: []),
            [],
            "An article the writer left out is theirs to leave out"
        )
        let repeated = "A courier courier arrived before noon."
        XCTAssertEqual(apply(try offered(repeated, "A courier arrived before noon.", flags: []), to: repeated), "A courier arrived before noon.")
        XCTAssertEqual(
            try offered("We need try it ourselves.", "We need to try it ourselves.", flags: []),
            [],
            "Without the checker asking for it"
        )
        let flagged = "We need try it ourselves."
        XCTAssertEqual(
            apply(try offered(flagged, "We need to try it ourselves.", flags: [flag(flagged, "need try", [], kind: .grammar)]), to: flagged),
            "We need to try it ourselves.",
            "A word Apple's grammar check asks for is kept"
        )
    }

    func testSplitAndJoinedWordsKeepTheirLetters() throws {
        let sentence = "I have alot of work to do some times."
        let offered = try offered(sentence, "I have a lot of work to do sometimes.", flags: [flag(sentence, "alot", ["a lot"])])
        XCTAssertEqual(apply(offered, to: sentence), "I have a lot of work to do sometimes.")
        XCTAssertNil(
            EditorFlowAIRepairValidator.edits(originalSentence: "The site is self hosted.", candidateSentence: "The site is self-hosted."),
            "A hyphenated word the writer did not write is refused before the filter, as code-like words are"
        )
        let hyphen = EditorFlowCorrectionEdit(
            range: NSRange(location: 12, length: 11),
            originalText: "self-hosted",
            replacementText: "self hosted",
            kind: .grammar
        )
        XCTAssertEqual(
            EditorFlowModelEditFilter.verdict(for: hyphen, in: "The site is self-hosted.", flags: []),
            .drop,
            "A space for a hyphen is the writer's style"
        )
    }

    func testAContractionMixedUpWithAWordIsFixed() throws {
        let sentence = "Their going home."
        XCTAssertEqual(apply(try offered(sentence, "They're going home.", flags: []), to: sentence), "They're going home.")
        let yours = "Thanks for your help, your the best."
        XCTAssertEqual(
            apply(try offered(yours, "Thanks for your help, you're the best.", flags: []), to: yours),
            "Thanks for your help, you're the best."
        )
    }

    func testARewrittenPhraseIsNotOfferedAtAll() throws {
        let sentence = "Helpr box that holds sunroom lamp, shows the room's lamp."
        let edits = try XCTUnwrap(EditorFlowAIRepairValidator.edits(
            originalSentence: sentence,
            candidateSentence: "Helps a box that holds the Sunroom lamp, showing the room's lamp."
        ))
        XCTAssertNil(EditorFlowModelEditFilter.acceptedEdits(edits, in: sentence, flags: [flag(sentence, "Helpr", [])]))

        let restated = "GetHarborForecast use for define Harbor forecast."
        let restatedEdits = try XCTUnwrap(EditorFlowAIRepairValidator.edits(
            originalSentence: restated,
            candidateSentence: "GetHarborForecast is used to define a Harbor forecast."
        ))
        XCTAssertNil(EditorFlowModelEditFilter.acceptedEdits(restatedEdits, in: restated, flags: []))
    }

    func testAWordSwappedForAnotherWordIsLeftOut() throws {
        XCTAssertEqual(try offered("We currently skip lunch, ok?", "We currently skip lunch, okay?", flags: []), [])
        XCTAssertEqual(try offered("I agree with that concept.", "I agree with that idea.", flags: []), [])
        XCTAssertEqual(try offered("I agree with that concept.", "I agree with the concept.", flags: []), [])
    }

    func testBritishAndAmericanSpellingsAreBothRight() {
        for (british, american) in [
            ("colour", "color"), ("behaviour", "behavior"), ("customised", "customized"),
            ("privatisation", "privatization"), ("centre", "center"), ("travelled", "traveled"),
            ("licence", "license"), ("analyse", "analyze"), ("foetus", "fetus"),
        ] {
            XCTAssertTrue(EditorFlowModelEditFilter.isSpellingVariant(british, american), british)
        }
        for (left, right) in [("four", "for"), ("shoe", "she"), ("recieved", "received"), ("their", "there")] {
            XCTAssertFalse(EditorFlowModelEditFilter.isSpellingVariant(left, right), left)
        }
    }

    func testWordsKeepTheirInnerApostrophesAndHyphens() {
        XCTAssertEqual(
            EditorFlowModelEditFilter.words(in: "don't stop — it's a well-known 'quote'."),
            ["don't", "stop", "it's", "a", "well-known", "quote"]
        )
    }

    // MARK: - Helpers

    private func offered(
        _ sentence: String,
        _ answer: String,
        flags: [EditorFlowModelEditFilter.Flag]
    ) throws -> [EditorFlowCorrectionEdit] {
        let edits = try XCTUnwrap(
            EditorFlowAIRepairValidator.edits(originalSentence: sentence, candidateSentence: answer),
            "The validator refused \(answer)"
        )
        return try XCTUnwrap(
            EditorFlowModelEditFilter.acceptedEdits(edits, in: sentence, flags: flags, language: "en"),
            "The filter took \(answer) for a rewrite"
        )
    }

    private func flag(
        _ sentence: String,
        _ text: String,
        _ suggestions: [String],
        kind: EditorFlowCorrectionKind = .spelling
    ) -> EditorFlowModelEditFilter.Flag {
        EditorFlowModelEditFilter.Flag(range: (sentence as NSString).range(of: text), kind: kind, suggestions: suggestions)
    }

    private func apply(_ edits: [EditorFlowCorrectionEdit], to sentence: String) -> String {
        let result = NSMutableString(string: sentence)
        for edit in edits.reversed() {
            result.replaceCharacters(in: edit.range, with: edit.replacementText)
        }
        return result as String
    }
}
