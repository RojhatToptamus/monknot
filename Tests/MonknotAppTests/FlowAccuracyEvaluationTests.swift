import AppKit
import MonknotCore
import XCTest
@testable import MonknotApp

/// Measures what writing assistance does with real sentences, through the real pipeline with
/// Apple's real spell checker and, with `MONKNOT_FLOW_EVAL_MODEL=1`, the real on-device model.
///
/// Opt-in: `MONKNOT_FLOW_EVAL_CORPUS` names a JSON Lines file of cases
/// (`{"id", "dataset", "kind", "category", "source", "references"}`), and the test writes what Flow
/// did with each to `MONKNOT_FLOW_EVAL_REPORT`. Each sentence is checked as the editor checks one
/// the writer just finished: alone in its paragraph, the caret after its last character.
@MainActor
final class FlowAccuracyEvaluationTests: XCTestCase {
    private struct Case: Decodable {
        let id: String
        let dataset: String
        let kind: String
        let category: String
        let source: String
        let references: [String]
    }

    private struct Outcome: Encodable {
        let id: String
        let dataset: String
        let kind: String
        let category: String
        let source: String
        let references: [String]
        /// "fix" when Flow applied or showed a fix, "none" otherwise.
        let result: String
        let corrected: String?
        /// "deterministic" (Apple's checker) or "ai" (the on-device model).
        let origin: String?
        /// "direct" (applied at once) or "review" (shown for the writer to take).
        let acceptance: String?
        let alternatives: [String]?
        let endReason: String?
        let elapsedMilliseconds: Double
    }

    /// With `MONKNOT_RUN_FOUNDATION_MODELS=1`: a request cut off by the next key holds up nothing.
    func testOptInACancelledCompletionIsNotRememberedAndFreesTheModel() async throws {
        guard ProcessInfo.processInfo.environment["MONKNOT_RUN_FOUNDATION_MODELS"] == "1" else {
            throw XCTSkip("Set MONKNOT_RUN_FOUNDATION_MODELS=1 on a supported Mac to ask the real model.")
        }
        let locale = Locale(identifier: "en_US")
        let service = FlowProseCompletionService.system
        guard service.isAvailable(for: locale) else {
            throw XCTSkip("Foundation Models is not available for en_US.")
        }
        let request = try XCTUnwrap(FlowProseCompletionRequest(
            context: "The garden was quiet in the early morning, and the old gardener",
            locale: locale
        ))
        let task = Task { await service.completion(for: request) }
        try await Task.sleep(nanoseconds: 60_000_000)
        task.cancel()
        let cancelledOutcome = await task.value
        XCTAssertNotEqual(cancelledOutcome, .timedOut)
        XCTAssertNil(service.cachedCompletion(for: request), "A cut-off answer is never remembered")

        let next = try XCTUnwrap(FlowProseCompletionRequest(
            context: "The train left the station on time, and every passenger",
            locale: locale
        ))
        let started = ContinuousClock.now
        let outcome = await service.completion(for: next)
        let elapsed = started.duration(to: .now)
        XCTAssertNotEqual(outcome, .unavailable, "The cancelled request no longer holds the model")
        XCTAssertLessThan(elapsed, .seconds(3.5))
    }

    func testOptInFlowAccuracyOnARealCorpus() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let corpusPath = environment["MONKNOT_FLOW_EVAL_CORPUS"],
              let reportPath = environment["MONKNOT_FLOW_EVAL_REPORT"]
        else {
            throw XCTSkip("Set MONKNOT_FLOW_EVAL_CORPUS and MONKNOT_FLOW_EVAL_REPORT to evaluate Flow.")
        }
        let usesModel = environment["MONKNOT_FLOW_EVAL_MODEL"] == "1"
        let limit = environment["MONKNOT_FLOW_EVAL_LIMIT"].flatMap(Int.init) ?? .max
        let only = environment["MONKNOT_FLOW_EVAL_ONLY"].map { Set($0.split(separator: ",").map(String.init)) }
        let decoder = JSONDecoder()
        let cases = try String(contentsOfFile: corpusPath, encoding: .utf8)
            .split(separator: "\n")
            .map { try decoder.decode(Case.self, from: Data($0.utf8)) }
            .filter { only?.contains($0.id) ?? true }
            .prefix(limit)
        if usesModel, !FlowSentenceRepairService.system.isAvailable(for: Locale(identifier: "en_US")) {
            throw XCTSkip("The on-device model is not available.")
        }

        let documentTag = NSSpellChecker.uniqueSpellDocumentTag()
        defer { NSSpellChecker.shared.closeSpellDocument(withTag: documentTag) }
        let unavailableRepair = FlowSentenceRepairService(isAvailable: { _ in false }) { _, _ in nil }
        let unavailableCompletion = FlowProseCompletionService(isAvailable: { _ in false }) { _, _ in nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var lines: [String] = []
        var fixes = 0

        for testCase in cases {
            let host = EvaluationEditor(text: testCase.source, documentTag: documentTag, usesModel: usesModel)
            let configuration = EditorFlowPipeline.Configuration(
                checkingClient: .system,
                proseCompletionService: unavailableCompletion,
                sentenceRepairService: usesModel ? .system : unavailableRepair,
                checkDelayNanoseconds: 0,
                proseCompletionDelayNanoseconds: 0,
                sentenceRepairDelayNanoseconds: 0,
                fixDelayNanoseconds: 0,
                protectedRangesDelayNanoseconds: 0
            )
            let pipeline = EditorFlowPipeline(configuration: configuration)
            pipeline.host = host
            pipeline.scheduleProtectedRangesRefresh(delayNanoseconds: 0)
            try await waitUntil(timeout: 5) { pipeline.currentProtectedRanges != nil }

            let started = ContinuousClock.now
            pipeline.scheduleCheck(immediate: true)
            try await waitUntil(timeout: 20) { host.finished }
            let elapsed = started.duration(to: .now)
            pipeline.cancel()

            let shown = host.shownRepairs.first
            if shown != nil { fixes += 1 }
            let outcome = Outcome(
                id: testCase.id,
                dataset: testCase.dataset,
                kind: testCase.kind,
                category: testCase.category,
                source: testCase.source,
                references: testCase.references,
                result: shown == nil ? "none" : "fix",
                corrected: shown?.correctedSentence,
                origin: shown.map { $0.source == .ai ? "ai" : "deterministic" },
                acceptance: shown.map { $0.acceptance == .direct ? "direct" : "review" },
                alternatives: shown?.reviewAlternatives?.replacementTexts,
                endReason: host.endReason?.rawValue,
                elapsedMilliseconds: Double(elapsed.components.attoseconds) / 1e15
                    + Double(elapsed.components.seconds) * 1_000
            )
            lines.append(String(decoding: try encoder.encode(outcome), as: UTF8.self))
            if lines.count % 25 == 0 {
                try (lines.joined(separator: "\n") + "\n").write(toFile: reportPath, atomically: true, encoding: .utf8)
            }
        }
        try (lines.joined(separator: "\n") + "\n").write(toFile: reportPath, atomically: true, encoding: .utf8)
        print("FLOW_EVAL cases=\(lines.count) fixes=\(fixes) model=\(usesModel) report=\(reportPath)")
    }

    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 2_000_000)
        }
    }
}

/// One sentence alone in its paragraph, the caret after it: records the fix the pipeline shows and
/// how the sentence's check ended.
@MainActor
private final class EvaluationEditor: EditorFlowPipelineHost {
    let flowDocumentID: String? = "evaluation.md"
    let flowSourceMode: FlowSourceMode? = .markdown
    let flowOptions: EditorTextCheckingOptions
    let flowText: String
    let flowRevision = 1
    let flowSelection: NSRange?
    let flowSpellDocumentTag: Int
    let flowHold: EditorFlowHold = []
    private(set) var shownRepairs: [EditorFlowSuggestion] = []
    private(set) var endReason: EditorFlowTerminalReason?

    init(text: String, documentTag: Int, usesModel: Bool) {
        flowText = text
        flowSelection = NSRange(location: (text as NSString).length, length: 0)
        flowSpellDocumentTag = documentTag
        flowOptions = EditorTextCheckingOptions(
            checksSpelling: true,
            checksGrammar: true,
            inlinePredictions: false,
            onDeviceProseCompletions: usesModel
        )
    }

    var finished: Bool { !shownRepairs.isEmpty || endReason != nil }

    var flowTextStamp: EditorFlowTextStamp? {
        EditorFlowTextStamp(revision: flowRevision, editCount: 0, mode: .markdown, storage: nil)
    }

    func flowRepairIsVisible(_ suggestion: EditorFlowSuggestion) -> Bool { true }
    func flowPresentRepair(_ suggestion: EditorFlowSuggestion) -> Bool {
        shownRepairs.append(suggestion)
        return true
    }
    func flowVisibleCompletion(_ continuation: String, at location: Int) -> String? { nil }
    func flowPresentCompletion(_ suggestion: EditorFlowProseSuggestion, alreadyShown: Bool) {}
    func flowWithdrawCompletion() -> Bool { false }
    func flowDidScanProtectedRanges(_ ranges: [NSRange]) {}
    func flowAvailabilityDidChange() {}
    func flowAttemptDidStart(_ owner: EditorFlowDiagnosticOwner, token: Int) {}

    func flowAttemptDidEnd(
        _ owner: EditorFlowDiagnosticOwner,
        reason: EditorFlowTerminalReason,
        token: Int?,
        refreshingAvailability: Bool
    ) {
        guard owner == .sentenceRepair, reason != .stale, endReason == nil else { return }
        switch reason {
        case .visibleDeterministicRepair, .visibleAIReviewOnlyRepair:
            return  // the fix itself is recorded when it is shown
        default:
            endReason = reason
        }
    }
}
