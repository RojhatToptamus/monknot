import AppKit
import MonknotCore
import XCTest
@testable import MonknotApp

/// `EditorFlowPipeline` with a stand-in editor in place of Source's text view or Preview's page:
/// protected ranges count only for the text they were scanned from, what holds Flow back keeps it
/// from asking the checker, and every check ends through the host with its reason and token.
@MainActor
final class EditorFlowPipelineTests: XCTestCase {
    private static let sentence = "We read the plan."

    func testProtectedRangesCountOnlyForTheTextTheyWereScannedFrom() async throws {
        let editor = StandInEditor()
        editor.type("Use `code` here")
        let codeSpan = NSRange(location: 4, length: 6)
        let pipeline = makePipeline(for: editor, protectedRanges: { _ in [codeSpan] })

        pipeline.scheduleProtectedRangesRefresh(delayNanoseconds: 0)
        XCTAssertNil(pipeline.currentProtectedRanges, "No ranges until the scan is in")
        try await waitOrFail { pipeline.currentProtectedRanges != nil }
        XCTAssertEqual(pipeline.currentProtectedRanges, [codeSpan])
        XCTAssertEqual(editor.scannedRanges, [[codeSpan]])

        editor.type("Use `code` here!")
        XCTAssertNil(pipeline.currentProtectedRanges, "The ranges belong to the text before the edit")
        pipeline.adoptProtectedRanges([codeSpan])
        XCTAssertEqual(pipeline.currentProtectedRanges, [codeSpan], "Rebased ranges count for the text now")
    }

    func testAPausedEditorBlocksCompletionsAndAsksTheCheckerNothing() async throws {
        let editor = StandInEditor()
        editor.type(Self.sentence)
        let checker = CheckerStandIn()
        let pipeline = makePipeline(for: editor, checker: checker)
        pipeline.gate = .clear
        editor.flowHold = [.paused]

        pipeline.scheduleCheck()

        XCTAssertEqual(pipeline.gate, .blocked)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(checker.checkedTexts, [])
        XCTAssertFalse(
            editor.ended.contains { $0.owner == .sentenceRepair },
            "No check was scheduled to end"
        )
    }

    func testASuspendedEditorKeepsItsStateAndNeitherChecksNorScans() async throws {
        let editor = StandInEditor()
        editor.type(Self.sentence)
        let checker = CheckerStandIn()
        let scans = Counter()
        let pipeline = makePipeline(for: editor, checker: checker, protectedRanges: { _ in
            scans.increment()
            return []
        })
        pipeline.gate = .clear
        editor.flowHold = [.suspended]

        pipeline.scheduleCheck()
        pipeline.scheduleProtectedRangesRefresh(delayNanoseconds: 0)

        XCTAssertEqual(pipeline.gate, .clear, "Writing Tools or a missing page leave the gate as it was")
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(checker.checkedTexts, [])
        XCTAssertEqual(scans.value, 0)
        XCTAssertNil(pipeline.currentProtectedRanges)
    }

    func testACleanSentenceIsCheckedOnceAndClearsTheGate() async throws {
        let editor = StandInEditor()
        editor.type(Self.sentence)
        let checker = CheckerStandIn()
        let pipeline = makePipeline(for: editor, checker: checker)
        pipeline.scheduleProtectedRangesRefresh(delayNanoseconds: 0)
        try await waitOrFail { pipeline.currentProtectedRanges != nil }

        pipeline.scheduleCheck()
        try await waitOrFail { pipeline.gate == .clear }

        XCTAssertEqual(checker.checkedTexts, [Self.sentence])
        XCTAssertEqual(editor.started, [StartedAttempt(owner: .sentenceRepair, token: 0)])
        XCTAssertEqual(editor.ended.last, EndedAttempt(owner: .sentenceRepair, reason: .clean, token: nil))
    }

    func testACheckWhoseSentenceChangedEndsStaleForItsOwnToken() async throws {
        let editor = StandInEditor()
        editor.type(Self.sentence)
        let checker = CheckerStandIn()
        let pipeline = makePipeline(for: editor, checker: checker, checkDelayNanoseconds: 30_000_000)

        pipeline.scheduleCheck()
        editor.type("We read the plans.")
        try await waitOrFail { editor.ended.contains { $0.reason == .stale && $0.token != nil } }

        XCTAssertEqual(
            editor.ended.last,
            EndedAttempt(owner: .sentenceRepair, reason: .stale, token: 0)
        )
        XCTAssertEqual(checker.checkedTexts, [], "The old sentence never reaches the checker")
        XCTAssertEqual(pipeline.gate, .blocked)
    }

    // MARK: - Pauses

    func testTheCadenceTellsAPauseFromTheGapBetweenKeys() throws {
        var cadence = EditorFlowTypingCadence()
        XCTAssertNil(cadence.typicalGap)
        XCTAssertEqual(cadence.checkPause, EditorFlowTiming.defaultCheckPause)
        XCTAssertEqual(cadence.modelPause, EditorFlowTiming.defaultModelPause)
        XCTAssertEqual(cadence.fixPause, EditorFlowTiming.defaultFixPause)
        XCTAssertEqual(cadence.remainingModelPause(at: 10), 0, "Before the first key nothing waits")

        // A typist leaving 120 ms between keys, then a long pause, which is not a gap between keys.
        for index in 0..<10 {
            cadence.noteKey(at: 100 + Double(index) * 0.12)
        }
        let lastKey = 100 + 9 * 0.12 + 5
        cadence.noteKey(at: lastKey)

        let gap = try XCTUnwrap(cadence.typicalGap)
        XCTAssertEqual(gap, 0.12, accuracy: 0.001)
        XCTAssertEqual(cadence.checkPause, 0.15, accuracy: 0.001)
        XCTAssertEqual(cadence.modelPause, 0.18, accuracy: 0.001)
        XCTAssertEqual(cadence.fixPause, 0.3, accuracy: 0.001)
        XCTAssertEqual(cadence.remainingModelPause(at: lastKey + 0.1), 0.08, accuracy: 0.001)
        XCTAssertEqual(cadence.remainingFixPause(at: lastKey + 0.1), 0.2, accuracy: 0.001)
        XCTAssertEqual(cadence.remainingModelPause(at: lastKey + 1), 0)
    }

    func testPausesStayWithinTheirBoundsForVeryFastAndVerySlowTypists() {
        var fast = EditorFlowTypingCadence()
        var slow = EditorFlowTypingCadence()
        for index in 0..<12 {
            fast.noteKey(at: Double(index) * 0.02)
            slow.noteKey(at: Double(index) * 0.9)
        }
        XCTAssertEqual(fast.checkPause, EditorFlowTiming.checkPauseRange.lowerBound)
        XCTAssertEqual(fast.modelPause, EditorFlowTiming.modelPauseRange.lowerBound)
        XCTAssertEqual(fast.fixPause, EditorFlowTiming.fixPauseRange.lowerBound)
        XCTAssertEqual(slow.checkPause, EditorFlowTiming.checkPauseRange.upperBound)
        XCTAssertEqual(slow.modelPause, EditorFlowTiming.modelPauseRange.upperBound)
        XCTAssertEqual(slow.fixPause, EditorFlowTiming.fixPauseRange.upperBound)
    }

    func testTypingKeepsTheCheckerSilentUntilThePauseOutlastsTheUsualGap() async throws {
        // A busy machine can hold a key back for longer than a pause: then the typing counts for
        // nothing and starts again.
        for _ in 0..<20 {
            let editor = StandInEditor()
            let checker = CheckerStandIn()
            let pipeline = makePipeline(for: editor, checker: checker, checkDelayNanoseconds: nil)
            pipeline.scheduleProtectedRangesRefresh(delayNanoseconds: 0)
            try await waitOrFail { pipeline.currentProtectedRanges != nil }

            // Eleven keys 40 ms apart: no check runs between them.
            var typed = ""
            var longestGap: TimeInterval = 0
            for character in "We read the" {
                typed.append(character)
                editor.type(typed)
                pipeline.scheduleCheck(requestsAutocompleteAfterClear: true)
                let pressed = ProcessInfo.processInfo.systemUptime
                try await Task.sleep(nanoseconds: 40_000_000)
                longestGap = max(longestGap, ProcessInfo.processInfo.systemUptime - pressed)
            }
            guard longestGap < EditorFlowTiming.checkPauseRange.lowerBound else { continue }
            XCTAssertEqual(checker.checkedTexts, [], "A gap between keys is not a pause")

            try await waitOrFail { checker.checkedTexts == ["We read the"] }
            return
        }
        throw XCTSkip("This machine never typed steadily")
    }

    // MARK: - Completions

    func testACompletionAskedAlongsideTheRepairShowsOnceTheRepairKeepsTheSentence() async throws {
        let editor = StandInEditor()
        editor.flowOptions = Self.onDeviceOptions
        editor.type(Self.sentence)
        let model = ModelStandIn { _ in "Then we shipped it." }
        let repair = ModelStandIn(holdsAnswers: true) { $0 }
        let pipeline = makePipeline(for: editor, completion: model, repair: repair)
        try await scanRanges(pipeline)

        pipeline.scheduleCheck(requestsAutocompleteAfterClear: true)
        try await waitOrFail { repair.requests == [Self.sentence] && model.answered == 1 }
        XCTAssertEqual(model.requests, [Self.sentence], "The completion did not wait for the repair")
        XCTAssertTrue(pipeline.isRequestingProseCompletion)
        XCTAssertEqual(editor.shownCompletions, [], "Nothing shows while the repair may still change the sentence")

        repair.release()
        try await waitOrFail { editor.shownCompletions == [" Then we shipped it."] }
        XCTAssertEqual(pipeline.gate, .clear)
    }

    func testARepairThatChangesTheSentenceDropsTheCompletionAskedAlongside() async throws {
        let editor = StandInEditor()
        editor.flowOptions = Self.onDeviceOptions
        editor.type("We reads the plan.")
        let model = ModelStandIn { _ in "Then we shipped it." }
        let repair = ModelStandIn(holdsAnswers: true) { _ in "We read the plan." }
        let pipeline = makePipeline(for: editor, completion: model, repair: repair)
        try await scanRanges(pipeline)

        pipeline.scheduleCheck(requestsAutocompleteAfterClear: true)
        try await waitOrFail { model.answered == 1 && repair.requests.count == 1 }
        repair.release()

        try await waitOrFail { editor.shownRepairs.count == 1 }
        XCTAssertEqual(editor.shownRepairs.first?.correctedSentence, "We read the plan.")
        XCTAssertEqual(editor.shownCompletions, [], "A fix wins over the completion after it")
        XCTAssertFalse(pipeline.isRequestingProseCompletion)
    }

    func testTheSameTextGetsItsCompletionBackWithoutAskingTheModelAgain() async throws {
        let editor = StandInEditor()
        editor.flowOptions = Self.completionsOnlyOptions
        let context = "We read the plan and"
        let model = ModelStandIn { prompt in
            prompt == context ? "agreed on a date." : nil
        }
        let pipeline = makePipeline(for: editor, completion: model)
        try await scanRanges(pipeline)

        edit(editor, context, in: pipeline)
        pipeline.scheduleCheck(requestsAutocompleteAfterClear: true)
        try await waitOrFail { editor.shownCompletions == [" agreed on a date."] }

        // Backspace and the same letter again: the text is what it was.
        edit(editor, "We read the plan an", in: pipeline)
        pipeline.scheduleCheck()
        edit(editor, context, in: pipeline)
        pipeline.scheduleCheck(requestsAutocompleteAfterClear: true)
        try await waitOrFail { editor.shownCompletions.count == 2 }
        XCTAssertEqual(editor.shownCompletions.last, " agreed on a date.")
        XCTAssertEqual(model.requests.filter { $0 == context }.count, 1, "The model was asked once")

        // Typing the start of the completion shows the rest of it, from the same answer.
        edit(editor, context + " agreed o", in: pipeline)
        pipeline.scheduleCheck(requestsAutocompleteAfterClear: true)
        try await waitOrFail { editor.shownCompletions.count == 3 }
        XCTAssertEqual(editor.shownCompletions.last, "n a date.")
        XCTAssertEqual(editor.shownCompletionsContinueTypedText.last, true)
        XCTAssertFalse(model.requests.contains(context + " agreed o"))
    }

    func testAnAnswerFlowCannotShowDoesNotSilenceTheNextSentence() async throws {
        let editor = StandInEditor()
        editor.flowOptions = Self.completionsOnlyOptions
        let model = ModelStandIn { prompt in
            prompt.hasSuffix("first") ? "## A heading" : "and the second one."
        }
        let pipeline = makePipeline(for: editor, completion: model)
        try await scanRanges(pipeline)

        edit(editor, "This is the first", in: pipeline)
        pipeline.scheduleCheck(requestsAutocompleteAfterClear: true)
        try await waitOrFail { model.answered == 1 }
        try await waitOrFail { editor.ended.contains { $0.owner == .autocomplete && $0.reason == .validationRejected } }
        XCTAssertEqual(editor.shownCompletions, [])

        edit(editor, "This is the first, then the next", in: pipeline)
        pipeline.scheduleCheck(requestsAutocompleteAfterClear: true)
        try await waitOrFail { editor.shownCompletions == [" and the second one."] }

        // The context the model could not answer is not asked again.
        edit(editor, "This is the first", in: pipeline)
        pipeline.scheduleCheck(requestsAutocompleteAfterClear: true)
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(model.requests.filter { $0 == "This is the first" }.count, 1)
    }

    func testTheRestOfACompletionStaysOnScreenOnceAWordIsTaken() async throws {
        let editor = StandInEditor()
        editor.type("We can write clearly, ")
        let checker = CheckerStandIn()
        let pipeline = makePipeline(for: editor, checker: checker)
        try await scanRanges(pipeline)

        pipeline.scheduleCheck()
        pipeline.showProseRemainder(EditorFlowPendingProseRemainder(
            documentID: "note.md",
            revision: editor.flowRevision,
            sourceUTF16Length: ("We can write clearly, " as NSString).length,
            selectedRange: NSRange(location: ("We can write clearly, " as NSString).length, length: 0),
            continuation: "with confidence.",
            wasShown: true
        ))

        XCTAssertEqual(editor.shownCompletions, ["with confidence."], "No check stands between two words")
        XCTAssertEqual(editor.shownCompletionsAlreadyShown, [true], "Tab takes it at once")
        XCTAssertEqual(pipeline.gate, .clear)
        try await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(checker.checkedTexts, [], "The sentence is not checked while the rest shows")
    }

    func testTakingAWholeCompletionAsksForTheNextAtOnce() async throws {
        let editor = StandInEditor()
        editor.flowOptions = Self.onDeviceOptions
        let model = ModelStandIn { prompt in
            prompt.hasSuffix("and") ? "agreed on a date" : "before the launch."
        }
        let pipeline = makePipeline(
            for: editor,
            completion: model,
            proseCompletionDelayNanoseconds: 10_000_000_000
        )
        try await scanRanges(pipeline)

        edit(editor, "We read the plan and agreed on a date", in: pipeline)
        pipeline.noteCompletionTaken()
        pipeline.scheduleCheck()

        try await waitOrFail { editor.shownCompletions == [" before the launch."] }
    }

    func testTheCompletionAfterTheOneShownIsAskedForWhileItShows() async throws {
        let editor = StandInEditor()
        editor.flowOptions = Self.completionsOnlyOptions
        let model = ModelStandIn { prompt in
            prompt.hasSuffix("and") ? "agreed on a date" : "before the launch."
        }
        let pipeline = makePipeline(for: editor, completion: model)
        try await scanRanges(pipeline)

        edit(editor, "We read the plan and", in: pipeline)
        pipeline.scheduleCheck(requestsAutocompleteAfterClear: true)
        try await waitOrFail { editor.shownCompletions == [" agreed on a date"] }
        try await waitOrFail { model.requests.contains("We read the plan and agreed on a date") }

        // The user takes it all: the next completion comes from the answer already in.
        edit(editor, "We read the plan and agreed on a date", in: pipeline)
        pipeline.noteCompletionTaken()
        pipeline.scheduleCheck()
        try await waitOrFail { editor.shownCompletions.count == 2 }
        XCTAssertEqual(editor.shownCompletions.last, " before the launch.")
        XCTAssertEqual(
            model.requests.filter { $0 == "We read the plan and agreed on a date" }.count,
            1,
            "The next completion was asked for once, while the first one showed"
        )
    }

    // MARK: - Fixes

    func testAFixWaitsForThePauseAndAKeyBeforeItKeepsItOff() async throws {
        let editor = StandInEditor()
        editor.flowOptions = Self.onDeviceOptions
        editor.type("We reads the plan.")
        let repair = ModelStandIn { _ in "We read the plan." }
        let pipeline = makePipeline(
            for: editor,
            repair: repair,
            fixDelayNanoseconds: 250_000_000
        )
        try await scanRanges(pipeline)

        pipeline.scheduleCheck()
        try await waitOrFail { repair.answered == 1 }
        try await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(editor.shownRepairs.count, 0, "The fix waits until the writer has paused")
        try await waitOrFail { editor.shownRepairs.count == 1 }

        // Again, but a key arrives during the pause.
        edit(editor, "We reads the plan!", in: pipeline)
        pipeline.scheduleCheck()
        try await waitOrFail { repair.answered == 2 }
        edit(editor, "We reads the plan! ", in: pipeline)
        pipeline.cancel()
        try await Task.sleep(nanoseconds: 350_000_000)
        XCTAssertEqual(editor.shownRepairs.count, 1, "A fix found before a key never lands after it")
    }

    // MARK: - Choosing a fix

    /// Apple's answers for "I recieved teh package from the bos.": "recieved" has one guess, which
    /// autocorrection chooses; "teh" and "bos" have several, and autocorrection chooses "boy".
    private func misspellingChecker() -> EditorFlowCheckingClient {
        EditorFlowCheckingClient({ text, _, _, _, completion in
            let source = text as NSString
            let results = ["recieved", "teh", "bos"].compactMap { word -> NSTextCheckingResult? in
                let range = source.range(of: word)
                return range.location == NSNotFound ? nil : NSTextCheckingResult.spellCheckingResult(range: range)
            }
            completion(results, NSOrthography(dominantScript: "Latn", languageMap: ["Latn": ["en"]]))
        }, requestCorrection: { text, range, _, _, completion in
            switch (text as NSString).substring(with: range) {
            case "recieved":
                completion(EditorFlowSpellingSuggestions(autocorrection: "received", guesses: ["received"]))
            case "teh":
                completion(EditorFlowSpellingSuggestions(autocorrection: "the", guesses: ["the", "tea", "ten"]))
            case "bos":
                completion(EditorFlowSpellingSuggestions(autocorrection: "boy", guesses: ["bus", "box", "boss"]))
            default:
                completion(EditorFlowSpellingSuggestions(autocorrection: nil, guesses: []))
            }
        })
    }

    func testWithoutTheModelOnlyTheWordsAppleIsSureOfAreFixed() async throws {
        let editor = StandInEditor()
        editor.type("I recieved teh package from the bos.")
        let pipeline = EditorFlowPipeline(configuration: EditorFlowPipeline.Configuration(
            checkingClient: misspellingChecker(),
            proseCompletionService: ModelStandIn(isAvailable: false) { _ in nil }.completionService,
            sentenceRepairService: ModelStandIn(isAvailable: false) { _ in nil }.repairService,
            protectedRangeProvider: { _, _ in [] },
            checkDelayNanoseconds: 0,
            proseCompletionDelayNanoseconds: 0,
            sentenceRepairDelayNanoseconds: 0,
            fixDelayNanoseconds: 0,
            protectedRangesDelayNanoseconds: 0
        ))
        pipeline.host = editor
        try await scanRanges(pipeline)

        pipeline.scheduleCheck()
        try await waitOrFail { editor.shownRepairs.count == 1 }
        let fix = try XCTUnwrap(editor.shownRepairs.first)
        XCTAssertEqual(
            fix.correctedSentence,
            "I received teh package from the bos.",
            "Words with other guesses keep the system's underline"
        )
        XCTAssertEqual(fix.acceptance, .direct, "Autocorrection's choice as the only guess applies at once")
    }

    func testTheModelChoosesAmongAppleGuessesForEachWord() async throws {
        let editor = StandInEditor()
        editor.flowOptions = Self.onDeviceOptions
        editor.type("I recieved teh package from the bos.")
        let repair = ModelStandIn { _ in "I received the package from the bus." }
        let pipeline = EditorFlowPipeline(configuration: EditorFlowPipeline.Configuration(
            checkingClient: misspellingChecker(),
            proseCompletionService: ModelStandIn(isAvailable: false) { _ in nil }.completionService,
            sentenceRepairService: repair.repairService,
            protectedRangeProvider: { _, _ in [] },
            checkDelayNanoseconds: 0,
            proseCompletionDelayNanoseconds: 0,
            sentenceRepairDelayNanoseconds: 0,
            fixDelayNanoseconds: 0,
            protectedRangesDelayNanoseconds: 0
        ))
        pipeline.host = editor
        try await scanRanges(pipeline)

        pipeline.scheduleCheck()
        try await waitOrFail { editor.shownRepairs.count == 1 }
        let fix = try XCTUnwrap(editor.shownRepairs.first)
        XCTAssertEqual(fix.correctedSentence, "I received the package from the bus.", "\"bus\", not autocorrection's \"boy\"")
        XCTAssertEqual(fix.acceptance, .reviewOnly, "The model's repairs are reviewed")
        XCTAssertEqual(repair.requests, ["I recieved teh package from the bos."], "The model is asked once")
    }

    func testWhenTheModelRewritesTheSentenceOnlyWhatAppleIsSureOfIsFixed() async throws {
        let editor = StandInEditor()
        editor.flowOptions = Self.onDeviceOptions
        editor.type("I recieved teh package from the bos.")
        let repair = ModelStandIn { _ in "Yesterday, the parcel finally arrived at my home." }
        let pipeline = EditorFlowPipeline(configuration: EditorFlowPipeline.Configuration(
            checkingClient: misspellingChecker(),
            proseCompletionService: ModelStandIn(isAvailable: false) { _ in nil }.completionService,
            sentenceRepairService: repair.repairService,
            protectedRangeProvider: { _, _ in [] },
            checkDelayNanoseconds: 0,
            proseCompletionDelayNanoseconds: 0,
            sentenceRepairDelayNanoseconds: 0,
            fixDelayNanoseconds: 0,
            protectedRangesDelayNanoseconds: 0
        ))
        pipeline.host = editor
        try await scanRanges(pipeline)

        pipeline.scheduleCheck()
        try await waitOrFail { editor.shownRepairs.count == 1 }
        let fix = try XCTUnwrap(editor.shownRepairs.first)
        XCTAssertEqual(
            fix.correctedSentence,
            "I received teh package from the bos.",
            "Not autocorrection's guesses (\"boy\") the model could not confirm: they keep the system's underline"
        )
        XCTAssertEqual(fix.source, .deterministic)
        XCTAssertEqual(fix.acceptance, .direct)
    }

    // MARK: - Helpers

    private static let onDeviceOptions = EditorTextCheckingOptions(
        checksSpelling: true,
        checksGrammar: true,
        inlinePredictions: true,
        onDeviceProseCompletions: true
    )

    private static let completionsOnlyOptions = EditorTextCheckingOptions(
        checksSpelling: false,
        checksGrammar: false,
        inlinePredictions: true,
        onDeviceProseCompletions: true
    )

    private func makePipeline(
        for editor: StandInEditor,
        checker: CheckerStandIn = CheckerStandIn(),
        completion: ModelStandIn? = nil,
        repair: ModelStandIn? = nil,
        checkDelayNanoseconds: UInt64? = 0,
        proseCompletionDelayNanoseconds: UInt64 = 0,
        fixDelayNanoseconds: UInt64 = 0,
        protectedRanges: @escaping @Sendable (String) -> [NSRange] = { _ in [] }
    ) -> EditorFlowPipeline {
        let unavailable = ModelStandIn(isAvailable: false) { _ in nil }
        let pipeline = EditorFlowPipeline(configuration: EditorFlowPipeline.Configuration(
            checkingClient: checker.client,
            proseCompletionService: (completion ?? unavailable).completionService,
            sentenceRepairService: (repair ?? unavailable).repairService,
            protectedRangeProvider: { text, _ in protectedRanges(text) },
            checkDelayNanoseconds: checkDelayNanoseconds,
            proseCompletionDelayNanoseconds: proseCompletionDelayNanoseconds,
            sentenceRepairDelayNanoseconds: 0,
            fixDelayNanoseconds: fixDelayNanoseconds,
            protectedRangesDelayNanoseconds: 0
        ))
        pipeline.host = editor
        return pipeline
    }

    private func scanRanges(_ pipeline: EditorFlowPipeline) async throws {
        pipeline.scheduleProtectedRangesRefresh(delayNanoseconds: 0)
        try await waitOrFail { pipeline.currentProtectedRanges != nil }
    }

    /// Replaces the text as one edit and rescans the protected Markdown, as an editor does.
    private func edit(_ editor: StandInEditor, _ text: String, in pipeline: EditorFlowPipeline) {
        editor.type(text)
        pipeline.scheduleProtectedRangesRefresh(delayNanoseconds: 0)
    }
}

private struct StartedAttempt: Equatable {
    let owner: EditorFlowDiagnosticOwner
    let token: Int
}

private struct EndedAttempt: Equatable {
    let owner: EditorFlowDiagnosticOwner
    let reason: EditorFlowTerminalReason
    let token: Int?
}

/// An editor with nothing on screen: it records what the pipeline asks it to show and how each
/// attempt ended.
@MainActor
private final class StandInEditor: EditorFlowPipelineHost {
    var flowDocumentID: String? = "note.md"
    var flowSourceMode: FlowSourceMode? = .markdown
    var flowOptions = EditorTextCheckingOptions(
        checksSpelling: true,
        checksGrammar: true,
        inlinePredictions: true,
        onDeviceProseCompletions: false
    )
    private(set) var flowText = ""
    private(set) var flowRevision = 0
    private(set) var flowSelection: NSRange?
    var flowSpellDocumentTag: Int { 0 }
    var flowHold: EditorFlowHold = []
    private(set) var scannedRanges: [[NSRange]] = []
    private(set) var shownRepairs: [EditorFlowSuggestion] = []
    private(set) var shownCompletions: [String] = []
    private(set) var shownCompletionsContinueTypedText: [Bool] = []
    private(set) var shownCompletionsAlreadyShown: [Bool] = []
    private var completionOnScreen = false
    private(set) var started: [StartedAttempt] = []
    private(set) var ended: [EndedAttempt] = []

    var flowTextStamp: EditorFlowTextStamp? {
        EditorFlowTextStamp(revision: flowRevision, editCount: 0, mode: .markdown, storage: nil)
    }

    /// Replaces the text, caret at its end, as one edit.
    func type(_ text: String) {
        flowText = text
        flowRevision += 1
        flowSelection = NSRange(location: (text as NSString).length, length: 0)
    }

    func flowRepairIsVisible(_ suggestion: EditorFlowSuggestion) -> Bool { true }
    func flowPresentRepair(_ suggestion: EditorFlowSuggestion) -> Bool {
        shownRepairs.append(suggestion)
        return true
    }
    func flowVisibleCompletion(_ continuation: String, at location: Int) -> String? { continuation }
    func flowPresentCompletion(_ suggestion: EditorFlowProseSuggestion, alreadyShown: Bool) {
        shownCompletions.append(suggestion.continuation)
        shownCompletionsContinueTypedText.append(suggestion.continuesTypedText)
        shownCompletionsAlreadyShown.append(alreadyShown)
        completionOnScreen = true
    }
    func flowWithdrawCompletion() -> Bool {
        defer { completionOnScreen = false }
        return completionOnScreen
    }
    func flowDidScanProtectedRanges(_ ranges: [NSRange]) {
        scannedRanges.append(ranges)
    }
    func flowAvailabilityDidChange() {}

    func flowAttemptDidStart(_ owner: EditorFlowDiagnosticOwner, token: Int) {
        started.append(StartedAttempt(owner: owner, token: token))
    }

    func flowAttemptDidEnd(
        _ owner: EditorFlowDiagnosticOwner,
        reason: EditorFlowTerminalReason,
        token: Int?,
        refreshingAvailability: Bool
    ) {
        ended.append(EndedAttempt(owner: owner, reason: reason, token: token))
    }
}

/// Apple's checker, answering every sentence as clean in English.
private final class CheckerStandIn {
    private(set) var checkedTexts: [String] = []

    var client: EditorFlowCheckingClient {
        EditorFlowCheckingClient { [weak self] text, _, _, _, completion in
            self?.checkedTexts.append(text)
            completion([], NSOrthography(dominantScript: "Latn", languageMap: ["Latn": ["en"]]))
        }
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }
}

/// Apple's on-device model, answering each prompt's text (the prose to continue, or the sentence to
/// repair) with what `answer` returns. `holdsAnswers` keeps every answer back until `release()`.
private final class ModelStandIn: @unchecked Sendable {
    private let lock = NSLock()
    private let isAvailable: Bool
    private let answer: @Sendable (String) -> String?
    private var held: Bool
    private var recordedRequests: [String] = []
    private var answeredCount = 0

    init(isAvailable: Bool = true, holdsAnswers: Bool = false, answer: @escaping @Sendable (String) -> String?) {
        self.isAvailable = isAvailable
        held = holdsAnswers
        self.answer = answer
    }

    var requests: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recordedRequests
    }

    var answered: Int {
        lock.lock()
        defer { lock.unlock() }
        return answeredCount
    }

    func release() {
        lock.lock()
        held = false
        lock.unlock()
    }

    private var isHeld: Bool {
        lock.lock()
        defer { lock.unlock() }
        return held
    }

    private func respond(to text: String) async -> String? {
        lock.withLock { recordedRequests.append(text) }
        while isHeld {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        lock.withLock { answeredCount += 1 }
        return answer(text)
    }

    var completionService: FlowProseCompletionService {
        let isAvailable = self.isAvailable
        return FlowProseCompletionService(isAvailable: { _ in isAvailable }) { [self] request, _ in
            await self.respond(to: request.context)
        }
    }

    var repairService: FlowSentenceRepairService {
        let isAvailable = self.isAvailable
        return FlowSentenceRepairService(isAvailable: { _ in isAvailable }) { [self] request, _ in
            await self.respond(to: request.sentence)
        }
    }
}
