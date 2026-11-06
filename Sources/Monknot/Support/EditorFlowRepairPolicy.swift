import AppKit
import MonknotCore

/// The pauses and limits writing assistance keeps the same in Source and in Preview.
enum EditorFlowTiming {
    /// How long Apple's checker may take before the sentence is left to the system.
    static let checkingTimeoutNanoseconds: UInt64 = 2_000_000_000
    /// The pause after an edit before the protected Markdown is scanned again: shorter than the
    /// shortest check pause, so a check rarely waits for the scan.
    static let protectedRangesDelayNanoseconds: UInt64 = 40_000_000
    /// How long a completion waits for that scan before it is dropped.
    static let protectedRangesRetryNanoseconds: UInt64 = 1_000_000_000
    /// How long a model that failed is left alone (`EditorFlowModelCooldown`).
    static let modelFailureCooldown: TimeInterval = 30
    /// How long the on-device model may take to choose among Apple's fixes for a sentence before
    /// Apple's own fix shows: about four of its usual answers.
    static let modelChoiceTimeoutNanoseconds: UInt64 = 1_500_000_000

    /// The pause before the sentence is checked, for a typist the editor has not timed yet, and
    /// its bounds once it has (`EditorFlowTypingCadence`).
    static let defaultCheckPause: TimeInterval = 0.18
    static let checkPauseRange: ClosedRange<TimeInterval> = 0.1...0.3
    /// The pause before the on-device model is asked for a completion or a repair, likewise.
    static let defaultModelPause: TimeInterval = 0.22
    static let modelPauseRange: ClosedRange<TimeInterval> = 0.14...0.4
    /// The pause before a fix is applied or shown, likewise: long enough that an automatic edit
    /// does not land while the writer is still typing.
    static let defaultFixPause: TimeInterval = 0.45
    static let fixPauseRange: ClosedRange<TimeInterval> = 0.3...0.6

    static func nanoseconds(_ interval: TimeInterval) -> UInt64 {
        UInt64((max(0, interval) * 1_000_000_000).rounded())
    }
}

/// How fast the user types, so writing assistance can tell a pause from the gap between two keys:
/// the sentence is checked once a pause outlasts the user's usual gap, and the on-device model is
/// asked once it clearly does. A fast typist gets answers sooner; a slow one is not interrupted
/// between keys. Gaps longer than a second are pauses, not typing, and are not counted.
struct EditorFlowTypingCadence {
    static let maximumTypingGap: TimeInterval = 1
    static let sampleCount = 24
    static let minimumSampleCount = 6

    private var lastKeyAt: TimeInterval?
    private var gaps: [TimeInterval] = []

    /// A key that typed text, at `time` (seconds on a monotonic clock).
    mutating func noteKey(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if let lastKeyAt {
            let gap = time - lastKeyAt
            if gap > 0, gap <= Self.maximumTypingGap {
                gaps.append(gap)
                if gaps.count > Self.sampleCount {
                    gaps.removeFirst(gaps.count - Self.sampleCount)
                }
            }
        }
        lastKeyAt = time
    }

    /// The median gap between recent keys, or nil until enough have been typed.
    var typicalGap: TimeInterval? {
        guard gaps.count >= Self.minimumSampleCount else { return nil }
        return gaps.sorted()[gaps.count / 2]
    }

    /// How long the user has not typed, at `time`; nil before the first key.
    func idleTime(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TimeInterval? {
        lastKeyAt.map { max(0, time - $0) }
    }

    /// The pause before the sentence at the caret is checked.
    var checkPause: TimeInterval {
        guard let typicalGap else { return EditorFlowTiming.defaultCheckPause }
        return Self.clamped(typicalGap * 1.25, to: EditorFlowTiming.checkPauseRange)
    }

    /// The pause before the on-device model is asked: half again the usual gap, which a typist
    /// seldom leaves between keys of the same word. A request the user types past is cancelled
    /// within milliseconds, so asking early costs little.
    var modelPause: TimeInterval {
        guard let typicalGap else { return EditorFlowTiming.defaultModelPause }
        return Self.clamped(typicalGap * 1.5, to: EditorFlowTiming.modelPauseRange)
    }

    /// The pause before a fix is applied or shown: a beat longer than the model's, so a fix never
    /// lands between two keys of the same burst.
    var fixPause: TimeInterval {
        guard let typicalGap else { return EditorFlowTiming.defaultFixPause }
        return Self.clamped(typicalGap * 2.5, to: EditorFlowTiming.fixPauseRange)
    }

    /// What is left of the model's pause at `time`; zero once the user has paused that long.
    func remainingModelPause(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TimeInterval {
        guard let idle = idleTime(at: time) else { return 0 }
        return max(0, modelPause - idle)
    }

    /// What is left of the fix pause at `time`; zero once the user has paused that long.
    func remainingFixPause(at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TimeInterval {
        guard let idle = idleTime(at: time) else { return 0 }
        return max(0, fixPause - idle)
    }

    private static func clamped(_ value: TimeInterval, to range: ClosedRange<TimeInterval>) -> TimeInterval {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

/// The pause after one of Apple's on-device models failed: no completion is asked for at all, and
/// no repair of the same sentence (compared without its surrounding whitespace).
struct EditorFlowModelCooldown {
    private var until: Date?
    private var sentence: String?

    mutating func start(for sentence: String? = nil, now: Date = Date()) {
        until = now.addingTimeInterval(EditorFlowTiming.modelFailureCooldown)
        self.sentence = sentence.map(Self.key)
    }

    mutating func end() {
        until = nil
        sentence = nil
    }

    /// Whether the pause covers `sentence` (or, started for no sentence, everything) now. A pause
    /// that has run out ends.
    mutating func applies(to sentence: String? = nil, now: Date = Date()) -> Bool {
        guard let until else { return false }
        guard until > now else {
            end()
            return false
        }
        return self.sentence == sentence.map(Self.key)
    }

    private static func key(_ sentence: String) -> String {
        sentence.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// How a sentence check ends when Flow shows nothing for it. Source records the reason in its
/// diagnostics; Preview has none.
enum EditorFlowRepairEnd: Equatable {
    /// Nothing for Flow to fix, so a completion may follow.
    case clear(EditorFlowTerminalReason)
    /// Apple found something Flow does not fix: the system's own marks stay, and nothing is
    /// completed until the sentence changes.
    case unresolved(EditorFlowTerminalReason)
    /// Apple found nothing in a check that did not cover the whole sentence: wait for the rest.
    case blocked
}

/// What Apple's answer for a checked sentence leads to.
enum EditorFlowCheckStep: Equatable {
    case end(EditorFlowRepairEnd)
    /// Apple found nothing; Apple's on-device model may still repair the sentence.
    case modelRepair
    /// Apple's issues, all outside protected Markdown, to resolve into fixes.
    case resolve([EditorFlowDetectedIssue])
}

/// Apple's answers for a sentence with issues: the exact fixes for the kinds of check that are on,
/// the grammar issues that come with alternatives, and the misspelled words whose guesses are still
/// to be asked for.
struct EditorFlowAppleCandidates: Equatable {
    let concrete: [EditorFlowCorrectionCandidate]
    let alternatives: [EditorFlowAlternativeCandidate]
    let spellingLookups: [EditorFlowSpellingCandidateLookup]
}

/// What Apple's fixes and alternatives for a sentence lead to.
enum EditorFlowCandidateStep: Equatable {
    /// Check each of one issue's alternatives in the corrected sentence before any is offered.
    case validate(
        EditorFlowAlternativeCandidate,
        concreteCandidates: [EditorFlowCorrectionCandidate],
        forcesReview: Bool
    )
    /// Present these fixes, if they resolve into a suggestion.
    case present([EditorFlowCorrectionCandidate])
    /// Present these fixes for review: each of several misspelled words takes the fix Apple's
    /// autocorrection would make, which another of its guesses may beat.
    case presentForReview([EditorFlowCorrectionCandidate])
}

/// What Apple's checker found in a sentence: each flagged word or phrase, with Apple's suggestions
/// for it, best first. The on-device model reads them as hints, and `EditorFlowModelEditFilter`
/// lets the model fix a flagged word where it would not change a word Apple accepted.
struct EditorFlowAppleFindings: Equatable {
    var flags: [EditorFlowModelEditFilter.Flag] = []

    static let none = EditorFlowAppleFindings()

    /// Apple's grammar issues with their corrections, and its own spelling corrections, in a
    /// check's results; misspelled words without a correction join once their guesses are in.
    static func flags(
        in results: [NSTextCheckingResult],
        checkedText: String
    ) -> [EditorFlowModelEditFilter.Flag] {
        let length = (checkedText as NSString).length
        var flags: [EditorFlowModelEditFilter.Flag] = []
        for result in results {
            guard result.range.location != NSNotFound, NSMaxRange(result.range) <= length else { continue }
            switch result.resultType {
            case .correction:
                if let replacement = result.replacementString, !replacement.isEmpty {
                    flags.append(EditorFlowModelEditFilter.Flag(range: result.range, kind: .spelling, suggestions: [replacement]))
                }
            case .grammar:
                for detail in result.grammarDetails ?? [] {
                    var range = result.range
                    if let value = detail[NSGrammarRange] as? NSValue {
                        let local = value.rangeValue
                        guard local.location != NSNotFound, NSMaxRange(local) <= result.range.length else { continue }
                        range = NSRange(location: result.range.location + local.location, length: local.length)
                    }
                    let corrections = (detail[NSGrammarCorrections] as? [String]) ?? []
                    flags.append(EditorFlowModelEditFilter.Flag(
                        range: range,
                        kind: .grammar,
                        suggestions: Array(corrections.prefix(EditorFlowCorrectionResolver.maximumValidatedAlternatives))
                    ))
                }
            default:
                continue
            }
        }
        return flags
    }

    /// Adds a misspelled word with Apple's suggestions for it, unless the word is flagged already.
    mutating func addSpelling(_ range: NSRange, suggestions: [String]) {
        if let index = flags.firstIndex(where: { $0.range == range && $0.kind == .spelling }) {
            var merged = flags[index].suggestions
            for suggestion in suggestions where !merged.contains(suggestion) {
                merged.append(suggestion)
            }
            flags[index] = EditorFlowModelEditFilter.Flag(range: range, kind: .spelling, suggestions: merged)
        } else {
            flags.append(EditorFlowModelEditFilter.Flag(range: range, kind: .spelling, suggestions: suggestions))
        }
        flags.sort { $0.range.location < $1.range.location }
    }

    /// What the model reads about `sentence`, in its order.
    func hints(in sentence: String) -> [FlowSentenceRepairHint] {
        let source = sentence as NSString
        return flags.compactMap { flag in
            guard flag.range.location >= 0, NSMaxRange(flag.range) <= source.length else { return nil }
            return FlowSentenceRepairHint(
                text: source.substring(with: flag.range),
                suggestions: Array(flag.suggestions.prefix(4)),
                isGrammar: flag.kind == .grammar
            )
        }
    }
}

/// Why there is no model answer to show (the model was not asked, is not there, or failed), and
/// whether that counts as the model failing, which keeps Flow from asking it again for a while
/// (`EditorFlowModelCooldown`).
struct EditorFlowModelFailure: Equatable {
    let reason: EditorFlowTerminalReason
    let startsCooldown: Bool

    init(_ reason: EditorFlowTerminalReason, startsCooldown: Bool = false) {
        self.reason = reason
        self.startsCooldown = startsCooldown
    }

    /// The failure in a model's outcome; nil for an answer. A model that is not there has not
    /// failed; one that errs, runs out of time or answers something unusable has.
    init?(_ outcome: FlowModelOutcome) {
        switch outcome {
        case .success:
            return nil
        case .unavailable:
            self.init(.modelUnavailable)
        case .failed:
            self.init(.modelFailed, startsCooldown: true)
        case .timedOut:
            self.init(.modelTimedOut, startsCooldown: true)
        case .validationRejected:
            self.init(.validationRejected, startsCooldown: true)
        }
    }
}

/// What the on-device model's answer to a repair request leads to.
enum EditorFlowModelRepairAnswer: Equatable {
    /// A repair, still to be checked with Apple's checker before anyone sees it.
    case candidate(sentence: String, edits: [EditorFlowCorrectionEdit])
    /// The model left the sentence as it was.
    case unchanged
    case failure(EditorFlowModelFailure)
}

/// The model's repair once Apple's checker has seen its sentence.
enum EditorFlowModelSuggestion: Equatable {
    /// Always for review: the model's repairs never apply by themselves.
    case review(EditorFlowSuggestion)
    /// Not shown; `startsCooldown` keeps the model off this sentence for a while.
    case rejected(EditorFlowRepairEnd, startsCooldown: Bool)
}

/// Decisions writing assistance (Flow) makes the same way in Source and in Preview: which checker
/// results become a fix, whether a fix applies at once or waits for review, when the on-device
/// model is asked and what its answers lead to, and which edits keep clear of Markdown syntax.
/// `EditorFlowPipeline` runs the checker, planners and models through these for both editors; only
/// how a suggestion is shown and taken differs between Source and Preview.
enum EditorFlowRepairPolicy {
    // MARK: - Routing a check

    /// What Apple's answer for a checked sentence leads to. An issue in protected Markdown, wholly
    /// or in part, is never Flow's to fix; fixes come only from a check of a whole sentence that
    /// offers them as one batch; a clean sentence may still go to the model when on-device writing
    /// assistance is on.
    static func step(
        afterChecking results: [NSTextCheckingResult],
        snapshot: EditorFlowCheckSnapshot,
        protectedRanges: [NSRange]
    ) -> EditorFlowCheckStep {
        let allDetectedIssues = EditorFlowCorrectionResolver.detectedIssues(
            in: snapshot.checkedText,
            caretUTF16Offset: (snapshot.checkedText as NSString).length,
            results: results,
            options: snapshot.options
        )
        let (issues, hasPartiallyProtectedIssue) = unprotectedIssues(
            allDetectedIssues,
            checkedRange: snapshot.checkedRange,
            protectedRanges: protectedRanges
        )
        if hasPartiallyProtectedIssue || issues.isEmpty && !allDetectedIssues.isEmpty {
            return .end(.unresolved(.protected))
        }
        if issues.isEmpty {
            guard snapshot.coversWholeCurrentSentence else { return .end(.blocked) }
            return snapshot.offersSentenceBatch && snapshot.options.onDeviceProseCompletions
                ? .modelRepair
                : .end(.clear(.clean))
        }
        guard snapshot.offersSentenceBatch else { return .end(.unresolved(.unresolvedAppleResult)) }
        return .resolve(issues)
    }

    /// Apple's fixes and alternatives in a sentence with issues. With more misspelled words than
    /// can be looked up, nothing resolves, and the sentence goes to the model.
    static func appleCandidates(
        in results: [NSTextCheckingResult],
        snapshot: EditorFlowCheckSnapshot
    ) -> EditorFlowAppleCandidates {
        let checked = snapshot.checkedText
        let caret = (checked as NSString).length
        let spellingLookups = snapshot.options.checksSpelling
            ? EditorFlowCorrectionResolver.spellingCandidateLookups(
                in: checked,
                caretUTF16Offset: caret,
                results: results
            )
            : []
        guard let spellingLookups else {
            return EditorFlowAppleCandidates(concrete: [], alternatives: [], spellingLookups: [])
        }
        let concrete = EditorFlowCorrectionResolver.concreteCorrections(
            in: checked,
            caretUTF16Offset: caret,
            results: results
        ).filter { candidate in
            switch candidate.kind {
            case .spelling: return snapshot.options.checksSpelling
            case .grammar: return snapshot.options.checksGrammar
            }
        }
        return EditorFlowAppleCandidates(
            concrete: concrete,
            alternatives: EditorFlowCorrectionResolver.ambiguousGrammarCorrections(
                in: checked,
                caretUTF16Offset: caret,
                results: results
            ),
            spellingLookups: spellingLookups
        )
    }

    /// The alternatives Apple's guesses for a misspelled word make, or nil when its automatic fix
    /// already is the only guess.
    static func spellingAlternative(
        for lookup: EditorFlowSpellingCandidateLookup,
        candidateResults: [NSTextCheckingResult],
        in checkedText: String
    ) -> EditorFlowAlternativeCandidate? {
        let replacements = EditorFlowCorrectionResolver.spellingReviewReplacements(
            in: checkedText,
            lookup: lookup,
            candidateResults: candidateResults
        )
        guard replacements.contains(where: { $0 != lookup.primaryReplacement }) else { return nil }
        return EditorFlowAlternativeCandidate(range: lookup.range, replacementTexts: replacements, kind: .spelling)
    }

    /// What Apple has for one misspelled word: the fix it is sure of, and the guesses a review
    /// offers, best first. The word's own correction result comes first, then the word AppKit's
    /// autocorrection would choose (`autocorrection`), then Apple's guesses in its order, which is
    /// a touch bar's and often puts a worse word first ("carefully" for "carefull"). A word whose
    /// only guess is autocorrection's choice is a certain fix. A capitalized word past the start of
    /// the sentence is most often a name ("Riak", which autocorrection makes "Rain"): Flow leaves
    /// it to the on-device model, which reads the sentence, and otherwise alone. Guesses spelled
    /// far from the word ("cupping" for "cpuinfo") are not offered.
    static func spellingResolution(
        for lookup: EditorFlowSpellingCandidateLookup,
        autocorrection: String?,
        candidateResults: [NSTextCheckingResult],
        in checkedText: String
    ) -> (certain: EditorFlowCorrectionCandidate?, alternative: EditorFlowAlternativeCandidate?) {
        let source = checkedText as NSString
        guard lookup.range.location >= 0, NSMaxRange(lookup.range) <= source.length else { return (nil, nil) }
        let original = source.substring(with: lookup.range)
        if lookup.primaryReplacement == nil, isLikelyName(lookup.range, in: checkedText) {
            return (nil, nil)
        }
        let usableAutocorrection = autocorrection.flatMap {
            $0.isEmpty || $0 == original ? nil : $0
        }
        let primary = lookup.primaryReplacement ?? usableAutocorrection
        var replacements = EditorFlowCorrectionResolver.spellingReviewReplacements(
            in: checkedText,
            lookup: EditorFlowSpellingCandidateLookup(range: lookup.range, primaryReplacement: primary),
            candidateResults: candidateResults
        )
        guard let primary else {
            let word = Array(original.lowercased())
            replacements = replacements.filter { guess in
                let distance = EditorFlowModelEditFilter.damerauLevenshtein(word, Array(guess.lowercased()))
                return distance <= 2 && distance * 3 <= max(word.count, 3)
            }
            return (
                nil,
                replacements.isEmpty
                    ? nil
                    : EditorFlowAlternativeCandidate(range: lookup.range, replacementTexts: replacements, kind: .spelling)
            )
        }
        // Autocorrection's choice is certain only for a slip of one letter (a letter missing,
        // added, changed, or two swapped): further than that, or split into two words, it is often
        // a word the checker does not know ("graphic" for "graphql", "ethereal" for "ethereum",
        // "heat map" for "heatmap"), so it waits for review.
        let isSlip = !primary.contains(" ") && EditorFlowModelEditFilter.damerauLevenshtein(
            Array(original.lowercased()),
            Array(primary.lowercased())
        ) <= 1
        let certain = lookup.primaryReplacement == nil
            ? EditorFlowCorrectionCandidate(range: lookup.range, replacementText: primary, kind: .spelling)
            : nil
        let hasOtherGuess = replacements.contains(where: { $0 != primary })
        let alternative = hasOtherGuess || certain != nil && !isSlip
            ? EditorFlowAlternativeCandidate(
                range: lookup.range,
                replacementTexts: replacements.isEmpty ? [primary] : replacements,
                kind: .spelling
            )
            : nil
        return (certain, alternative)
    }

    /// Whether the flagged word at `range` is most likely a name: capitalized, past the start of
    /// the sentence ("Riak", "Shiftr").
    static func isLikelyName(_ range: NSRange, in checkedText: String) -> Bool {
        let source = checkedText as NSString
        guard range.location >= 0, range.length > 0, NSMaxRange(range) <= source.length else { return false }
        let startsSentence = EditorFlowModelEditFilter.wordRanges(in: checkedText).first?.location == range.location
        return !startsSentence && source.substring(with: range).first?.isUppercase == true
    }

    /// What a sentence's fixes and alternatives lead to. Exactly one issue with alternatives has
    /// them checked first, and a spelling one always waits for review. With more than one, each
    /// misspelled word takes the fix autocorrection would make, for review, and a word it would
    /// leave alone stays as it is; without such a fix for each, nothing is presented and the
    /// sentence goes to the model.
    static func step(
        concreteCandidates: [EditorFlowCorrectionCandidate],
        alternatives: [EditorFlowAlternativeCandidate],
        detectedIssues: [EditorFlowDetectedIssue],
        snapshot: EditorFlowCheckSnapshot,
        protectedRanges: [NSRange],
        sourceUTF16Length: Int
    ) -> EditorFlowCandidateStep {
        if alternatives.count == 1, let alternative = alternatives.first {
            let remaining = concreteCandidates.filter {
                $0.range != alternative.range || $0.kind != alternative.kind
            }
            if let candidate = alternativeCandidateForValidation(
                alternative,
                concreteCandidates: remaining,
                detectedIssues: detectedIssues,
                snapshot: snapshot,
                protectedRanges: protectedRanges,
                sourceUTF16Length: sourceUTF16Length
            ) {
                return .validate(candidate, concreteCandidates: remaining, forcesReview: candidate.kind == .spelling)
            }
        }
        if alternatives.count > 1,
           alternatives.allSatisfy({ alternative in
               alternative.kind == .spelling && concreteCandidates.contains {
                   $0.range == alternative.range && $0.kind == .spelling
               }
           }) {
            return .presentForReview(concreteCandidates)
        }
        return .present(alternatives.isEmpty ? concreteCandidates : [])
    }

    /// How a sentence ends when Apple's issues resolved into nothing Flow could show, or nil when
    /// the model is asked to repair it: it is not when the user already turned this fix down or
    /// took it back.
    static func end(
        afterUnresolvedFixes candidates: [EditorFlowCorrectionCandidate],
        snapshot: EditorFlowCheckSnapshot,
        suppression: EditorFlowSuggestionSuppression?
    ) -> EditorFlowRepairEnd? {
        suppression?.applies(to: candidates, snapshot: snapshot) == true
            ? .unresolved(.suppressedDuplicate)
            : nil
    }

    // MARK: - The on-device model's repairs

    /// What the model's answer leads to. A repair must keep every protected fragment as it was and
    /// pass `EditorFlowAIRepairValidator`, or the model counts as failing. Of its edits, only those
    /// `EditorFlowModelEditFilter` keeps are offered; an answer with none of them (one that only
    /// restyles the sentence, or rewrites a phrase) counts as failing too.
    static func modelRepairAnswer(
        _ outcome: FlowModelOutcome,
        snapshot: EditorFlowCheckSnapshot,
        findings: EditorFlowAppleFindings = .none,
        language: String? = nil
    ) -> EditorFlowModelRepairAnswer {
        if let failure = EditorFlowModelFailure(outcome) { return .failure(failure) }
        guard case let .success(sentence) = outcome, sentence != snapshot.checkedText else { return .unchanged }
        guard protectedFragments(in: sentence, mode: snapshot.sourceMode)
                == protectedFragments(in: snapshot.checkedText, mode: snapshot.sourceMode),
              let edits = EditorFlowAIRepairValidator.edits(
                originalSentence: snapshot.checkedText,
                candidateSentence: sentence
              ),
              let kept = EditorFlowModelEditFilter.acceptedEdits(
                edits,
                in: snapshot.checkedText,
                flags: findings.flags,
                language: language
              )
        else { return .failure(EditorFlowModelFailure(.validationRejected, startsCooldown: true)) }
        // An answer that changed the sentence only in ways Flow leaves to the writer is no more
        // usable than one it refused: the same sentence is not asked again for a while.
        guard !kept.isEmpty,
              let corrected = applying(kept, to: snapshot.checkedText, sentenceRange: NSRange(
                location: 0,
                length: (snapshot.checkedText as NSString).length
              ))
        else { return .failure(EditorFlowModelFailure(.validationRejected, startsCooldown: true)) }
        return .candidate(sentence: corrected, edits: kept)
    }

    /// The fix Apple's checker made for review, with the choice the model made for its one word
    /// that has alternatives shown first, when the model's edits are Apple's but for that choice.
    /// nil when the model chose something else, which is then offered as the model's own fix.
    static func preferringModelChoice(
        _ modelEdits: [EditorFlowCorrectionEdit],
        in fallback: EditorFlowSuggestion
    ) -> EditorFlowSuggestion? {
        guard modelEdits.count == fallback.edits.count else { return nil }
        let differing = zip(modelEdits, fallback.edits).filter {
            $0.0.range != $0.1.range || $0.0.replacementText != $0.1.replacementText
        }
        if differing.isEmpty { return fallback }
        guard differing.count == 1,
              let (modelEdit, appleEdit) = differing.first,
              modelEdit.range == appleEdit.range,
              let alternatives = fallback.reviewAlternatives,
              alternatives.absoluteRange == appleEdit.range,
              alternatives.replacementTexts.contains(modelEdit.replacementText)
        else { return nil }
        let edits = fallback.edits.map { edit in
            edit.range == appleEdit.range
                ? EditorFlowCorrectionEdit(
                    range: edit.range,
                    originalText: edit.originalText,
                    replacementText: modelEdit.replacementText,
                    kind: edit.kind
                )
                : edit
        }
        guard let corrected = applying(edits, to: fallback.originalSentence, sentenceRange: fallback.sentenceRange) else {
            return nil
        }
        return EditorFlowSuggestion(
            documentID: fallback.documentID,
            revision: fallback.revision,
            selectedRange: fallback.selectedRange,
            caretUTF16Offset: fallback.caretUTF16Offset,
            sentenceRange: fallback.sentenceRange,
            originalSentence: fallback.originalSentence,
            correctedSentence: corrected,
            source: fallback.source,
            acceptance: fallback.acceptance,
            edits: edits,
            reviewAlternatives: EditorFlowReviewAlternatives(
                absoluteRange: alternatives.absoluteRange,
                replacementTexts: [modelEdit.replacementText]
                    + alternatives.replacementTexts.filter { $0 != modelEdit.replacementText },
                kind: alternatives.kind
            )
        )
    }

    /// How a sentence ends when the model gives no repair for it: Apple's issues are left to the
    /// system, and a sentence Apple found clean is clear for completions. A failure starts the
    /// sentence's cooldown only in the first case.
    static func end(
        withoutModelRepair failure: EditorFlowModelFailure,
        appleFoundIssues: Bool
    ) -> (end: EditorFlowRepairEnd, startsCooldown: Bool) {
        appleFoundIssues
            ? (.unresolved(failure.reason), failure.startsCooldown)
            : (.clear(failure.reason), false)
    }

    /// How a sentence ends when the model left it as it was; this also ends any cooldown.
    static func end(forUnchangedSentenceAfterAppleFoundIssues appleFoundIssues: Bool) -> EditorFlowRepairEnd {
        appleFoundIssues ? .unresolved(.validationRejected) : .clear(.clean)
    }

    /// The model's repair once Apple has checked its sentence: shown for review only when Apple
    /// finds nothing wrong with a word the model wrote (a name it kept as it was may still be
    /// flagged), the user has not already turned down exactly these edits, and no edit touches
    /// protected Markdown.
    static func modelSuggestion(
        sentence: String,
        edits: [EditorFlowCorrectionEdit],
        checkResults: [NSTextCheckingResult],
        orthography: NSOrthography?,
        appleFoundIssues: Bool,
        snapshot: EditorFlowCheckSnapshot,
        protectedRanges: [NSRange],
        suppression: EditorFlowSuggestionSuppression?
    ) -> EditorFlowModelSuggestion {
        guard orthography != nil, !checkingResults(checkResults, flag: edits, inCorrectedSentence: sentence) else {
            let outcome = end(
                withoutModelRepair: EditorFlowModelFailure(.validationRejected, startsCooldown: true),
                appleFoundIssues: appleFoundIssues
            )
            return .rejected(outcome.end, startsCooldown: outcome.startsCooldown)
        }
        let absoluteEdits = edits.map { edit in
            EditorFlowCorrectionEdit(
                range: NSRange(location: snapshot.checkedRange.location + edit.range.location, length: edit.range.length),
                originalText: edit.originalText,
                replacementText: edit.replacementText,
                kind: edit.kind
            )
        }
        if let suppression,
           suppression.edits.count == absoluteEdits.count,
           absoluteEdits.allSatisfy(suppression.suppresses) {
            return .rejected(.unresolved(.suppressedDuplicate), startsCooldown: false)
        }
        guard absoluteEdits.allSatisfy({
            editRangeIsOutsideProtectedRanges($0.range, protectedRanges: protectedRanges)
        }) else {
            return .rejected(.unresolved(.validationRejected), startsCooldown: true)
        }
        return .review(EditorFlowSuggestion(
            documentID: snapshot.documentID,
            revision: snapshot.revision,
            selectedRange: snapshot.selectedRange,
            caretUTF16Offset: snapshot.caretUTF16Offset,
            sentenceRange: snapshot.checkedRange,
            originalSentence: snapshot.checkedText,
            correctedSentence: sentence,
            source: .ai,
            acceptance: .reviewOnly,
            edits: absoluteEdits
        ))
    }

    // MARK: - Protected Markdown

    /// Protected ranges after `length` UTF-16 units were inserted at `location`: a range that starts
    /// at the insertion or after it moves past it.
    static func rebasedProtectedRanges(
        _ ranges: [NSRange],
        insertingAt location: Int,
        length: Int
    ) -> [NSRange] {
        ranges.map { range in
            guard range.location >= location else { return range }
            return NSRange(location: range.location + length, length: range.length)
        }
    }

    /// Whether the selection is a caret with no protected Markdown at it: the character after it,
    /// or the last one at the end of the text.
    static func caretIsOutsideProtectedRanges(
        _ ranges: [NSRange],
        selection: NSRange,
        sourceUTF16Length: Int
    ) -> Bool {
        guard selection.length == 0 else { return false }
        guard sourceUTF16Length > 0 else { return true }
        let caret = min(max(0, selection.location), sourceUTF16Length)
        let probe = caret < sourceUTF16Length
            ? NSRange(location: caret, length: 1)
            : NSRange(location: sourceUTF16Length - 1, length: 1)
        return !ranges.contains { NSIntersectionRange($0, probe).length > 0 }
    }

    static func editRangeIsOutsideProtectedRanges(
        _ range: NSRange,
        protectedRanges: [NSRange]
    ) -> Bool {
        if range.length == 0 {
            // NSRange is half-open. An insertion at either boundary is
            // outside the protected source; only an insertion strictly
            // between its bounds would alter protected syntax.
            return !protectedRanges.contains {
                range.location > $0.location
                    && range.location < NSMaxRange($0)
            }
        }
        return !protectedRanges.contains {
            NSIntersectionRange($0, range).length > 0
        }
    }

    static func insertionRemainsOutsideProtectedSyntax(
        in source: NSString,
        insertionLocation: Int,
        replacement: String,
        mode: FlowSourceMode
    ) -> Bool {
        let maximumExcerptLength = 2_048
        let replacementLength = (replacement as NSString).length
        let maximumSourceLength = maximumExcerptLength - replacementLength
        let tentativeStart = max(0, insertionLocation - maximumSourceLength / 2)
        let precedingNewline = source.range(
            of: "\n",
            options: .backwards,
            range: NSRange(
                location: tentativeStart,
                length: insertionLocation - tentativeStart
            )
        )
        let excerptStart = precedingNewline.location == NSNotFound
            ? tentativeStart
            : NSMaxRange(precedingNewline)
        let maximumEnd = min(source.length, excerptStart + maximumSourceLength)
        let followingNewline = source.range(
            of: "\n",
            range: NSRange(
                location: insertionLocation,
                length: maximumEnd - insertionLocation
            )
        )
        let excerptEnd = followingNewline.location == NSNotFound
            ? maximumEnd
            : NSMaxRange(followingNewline)
        let excerptRange = NSRange(
            location: excerptStart,
            length: excerptEnd - excerptStart
        )
        guard insertionLocation >= excerptStart,
              insertionLocation <= excerptEnd
        else { return false }
        let sourceExcerpt = source.substring(with: excerptRange) as NSString
        let localInsertedRange = NSRange(
            location: insertionLocation - excerptStart,
            length: replacementLength
        )
        let excerpt = sourceExcerpt.replacingCharacters(
            in: NSRange(location: localInsertedRange.location, length: 0),
            with: replacement
        )
        let excerptLength = (excerpt as NSString).length
        let localCaret = NSMaxRange(localInsertedRange)
        let caretProbe: NSRange?
        if localCaret < excerptLength {
            caretProbe = NSRange(location: localCaret, length: 1)
        } else if localCaret > 0 {
            caretProbe = NSRange(location: localCaret - 1, length: 1)
        } else {
            caretProbe = nil
        }
        let ranges = FlowProtectedRangeService().protectedRanges(
            in: excerpt,
            mode: mode
        )
        return !ranges.contains { protectedRange in
            NSIntersectionRange(protectedRange, localInsertedRange).length > 0
                || caretProbe.map {
                    NSIntersectionRange(protectedRange, $0).length > 0
                } == true
        }
    }

    static func isFlowAutocompleteTrigger(_ replacement: String) -> Bool {
        guard !replacement.isEmpty,
              !replacement.containsNewline,
              replacement != "\t",
              replacement.count == 1
        else { return false }
        return replacement.unicodeScalars.allSatisfy {
            !CharacterSet.controlCharacters.contains($0)
        }
    }

    static func protectedFragments(
        in text: String,
        mode: FlowSourceMode
    ) -> [String] {
        let source = text as NSString
        return FlowProtectedRangeService().protectedRanges(in: text, mode: mode)
            .compactMap { range in
                guard range.location != NSNotFound,
                      range.location >= 0,
                      range.length > 0,
                      NSMaxRange(range) <= source.length
                else { return nil }
                return source.substring(with: range)
            }
    }

    // MARK: - Fixes

    /// Apple's issues in the checked sentence that do not lie wholly inside protected Markdown. An
    /// issue that only partly overlaps protected source is reported, imprecise, so the sentence is
    /// left unresolved rather than half of a code span or link repaired.
    private static func unprotectedIssues(
        _ issues: [EditorFlowDetectedIssue],
        checkedRange: NSRange,
        protectedRanges: [NSRange]
    ) -> (issues: [EditorFlowDetectedIssue], hasPartiallyProtectedIssue: Bool) {
        var hasPartiallyProtectedIssue = false
        let unprotected = issues.compactMap { issue -> EditorFlowDetectedIssue? in
            let absoluteRange = NSRange(
                location: checkedRange.location + issue.range.location,
                length: issue.range.length
            )
            let protectedIntersection = protectedRanges.reduce(0) { length, protectedRange in
                length + NSIntersectionRange(protectedRange, absoluteRange).length
            }
            if protectedIntersection >= absoluteRange.length {
                return nil
            }
            if protectedIntersection > 0 {
                hasPartiallyProtectedIssue = true
                return EditorFlowDetectedIssue(
                    range: issue.range,
                    kind: issue.kind,
                    hasPreciseRange: false
                )
            }
            return issue
        }
        return (unprotected, hasPartiallyProtectedIssue)
    }

    private static func alternativeCandidateForValidation(
        _ candidate: EditorFlowAlternativeCandidate,
        concreteCandidates: [EditorFlowCorrectionCandidate],
        detectedIssues: [EditorFlowDetectedIssue],
        snapshot: EditorFlowCheckSnapshot,
        protectedRanges: [NSRange],
        sourceUTF16Length: Int
    ) -> EditorFlowAlternativeCandidate? {
        let checksCandidateKind: Bool
        switch candidate.kind {
        case .spelling:
            checksCandidateKind = snapshot.options.checksSpelling
        case .grammar:
            checksCandidateKind = snapshot.options.checksGrammar
        }
        guard snapshot.offersSentenceBatch,
              checksCandidateKind,
              !candidate.replacementTexts.isEmpty,
              candidate.replacementTexts.count <= EditorFlowCorrectionResolver
                .maximumValidatedAlternatives,
              detectedIssues.contains(where: {
                $0.range == candidate.range && $0.kind == candidate.kind
              })
        else { return nil }

        let checkedSource = snapshot.checkedText as NSString
        guard candidate.range.location >= 0,
              candidate.range.length > 0,
              NSMaxRange(candidate.range) <= checkedSource.length,
              concreteCandidates.allSatisfy({
                NSIntersectionRange($0.range, candidate.range).length == 0
              })
        else { return nil }
        let absoluteRange = NSRange(
            location: snapshot.checkedRange.location + candidate.range.location,
            length: candidate.range.length
        )
        guard NSMaxRange(absoluteRange) <= sourceUTF16Length,
              !protectedRanges.contains(where: {
                NSIntersectionRange($0, absoluteRange).length > 0
              })
        else { return nil }

        return candidate
    }

    /// The concrete fixes once Apple's alternatives for one issue have been checked: the first
    /// alternative that leaves the sentence clean joins the other fixes, and two or more clean
    /// ones become the choices a review offers.
    static func resolvedAlternativeCandidates(
        _ candidate: EditorFlowAlternativeCandidate,
        cleanReplacements: [String],
        concreteCandidates: [EditorFlowCorrectionCandidate],
        checkedRange: NSRange
    ) -> (candidates: [EditorFlowCorrectionCandidate], reviewAlternatives: EditorFlowReviewAlternatives?) {
        var resolvedCandidates = concreteCandidates
        if let replacement = cleanReplacements.first {
            resolvedCandidates.append(EditorFlowCorrectionCandidate(
                range: candidate.range,
                replacementText: replacement,
                kind: candidate.kind
            ))
        }
        resolvedCandidates.sort { left, right in
            if left.range.location == right.range.location {
                return left.range.length < right.range.length
            }
            return left.range.location < right.range.location
        }
        let reviewAlternatives: EditorFlowReviewAlternatives?
        if cleanReplacements.count > 1 {
            reviewAlternatives = EditorFlowReviewAlternatives(
                absoluteRange: NSRange(
                    location: checkedRange.location + candidate.range.location,
                    length: candidate.range.length
                ),
                replacementTexts: cleanReplacements,
                kind: candidate.kind
            )
        } else {
            reviewAlternatives = nil
        }
        return (resolvedCandidates, reviewAlternatives)
    }

    /// The deterministic repair for a checked sentence, or nil when Apple's results do not resolve
    /// into one exact, conflict-free set of fixes covering every issue it found. A fix that
    /// deletes letters, any grammar fix that touches words, a fix with alternatives, and a forced
    /// review all wait for the user; the rest apply at once.
    static func deterministicSuggestion(
        candidates localCandidates: [EditorFlowCorrectionCandidate],
        detectedIssues: [EditorFlowDetectedIssue],
        snapshot: EditorFlowCheckSnapshot,
        protectedRanges ranges: [NSRange],
        sourceUTF16Length sourceLength: Int,
        suppression: EditorFlowSuggestionSuppression?,
        reviewAlternatives: EditorFlowReviewAlternatives? = nil,
        forcesReview: Bool = false
    ) -> EditorFlowSuggestion? {
        guard !localCandidates.isEmpty,
              !detectedIssues.isEmpty,
              detectedIssues.allSatisfy(\.hasPreciseRange),
              snapshot.offersSentenceBatch
        else { return nil }
        let caretProbe: NSRange?
        if snapshot.caretUTF16Offset < sourceLength {
            caretProbe = NSRange(location: snapshot.caretUTF16Offset, length: 1)
        } else if snapshot.caretUTF16Offset > 0 {
            caretProbe = NSRange(location: snapshot.caretUTF16Offset - 1, length: 1)
        } else {
            caretProbe = nil
        }
        if !snapshot.checksCompletedStructuralSentence {
            guard caretProbe.map({ probe in
                !ranges.contains { NSIntersectionRange($0, probe).length > 0 }
            }) != false else { return nil }
        }

        let checkedSource = snapshot.checkedText as NSString
        let eligibleCandidates = localCandidates.compactMap { candidate -> EditorFlowCorrectionEdit? in
            guard (candidate.kind == .spelling && snapshot.options.checksSpelling) ||
                    (candidate.kind == .grammar && snapshot.options.checksGrammar)
            else { return nil }
            let absoluteRange = NSRange(
                location: snapshot.checkedRange.location + candidate.range.location,
                length: candidate.range.length
            )
            guard NSMaxRange(absoluteRange) <= sourceLength,
                  editRangeIsOutsideProtectedRanges(
                      absoluteRange,
                      protectedRanges: ranges
                  )
            else { return nil }
            let originalText = checkedSource.substring(with: candidate.range)
            return EditorFlowCorrectionEdit(
                range: absoluteRange,
                originalText: originalText,
                replacementText: candidate.replacementText,
                kind: candidate.kind
            )
        }
        let eligibleLocalCandidates = eligibleCandidates.map { edit in
            (
                range: NSRange(
                    location: edit.range.location - snapshot.checkedRange.location,
                    length: edit.range.length
                ),
                kind: edit.kind
            )
        }
        var eligibleEdits: [EditorFlowCorrectionEdit] = []
        for edit in eligibleCandidates {
            if let duplicateIndex = eligibleEdits.firstIndex(where: {
                $0.range == edit.range && $0.replacementText == edit.replacementText
            }) {
                if eligibleEdits[duplicateIndex].kind == .grammar, edit.kind == .spelling {
                    eligibleEdits[duplicateIndex] = edit
                }
            } else {
                eligibleEdits.append(edit)
            }
        }
        let conflictFreeEdits = eligibleEdits.enumerated().compactMap { index, edit in
            let overlapsAnother = eligibleEdits.enumerated().contains { otherIndex, other in
                guard index != otherIndex else { return false }
                return NSIntersectionRange(edit.range, other.range).length > 0
            }
            return overlapsAnother ? nil : edit
        }
        let unsuppressedEdits = conflictFreeEdits.filter {
            suppression?.suppresses($0) != true
        }
        guard unsuppressedEdits.count == eligibleEdits.count,
              conflictFreeEdits.count == eligibleEdits.count,
              !unsuppressedEdits.isEmpty
        else { return nil }
        let selectedLocalEdits = unsuppressedEdits.map { edit in
            (
                range: NSRange(
                    location: edit.range.location - snapshot.checkedRange.location,
                    length: edit.range.length
                ),
                kind: edit.kind
            )
        }
        func overlaps(_ left: NSRange, _ right: NSRange) -> Bool {
            NSIntersectionRange(left, right).length > 0
                || left.length == 0 && left.location >= right.location && left.location <= NSMaxRange(right)
                || right.length == 0 && right.location >= left.location && right.location <= NSMaxRange(left)
        }
        guard detectedIssues.allSatisfy({ issue in
            eligibleLocalCandidates.contains {
                $0.kind == issue.kind && overlaps($0.range, issue.range)
            }
        }), selectedLocalEdits.allSatisfy({ edit in
            detectedIssues.contains {
                $0.kind == edit.kind && overlaps(edit.range, $0.range)
            }
        }) else { return nil }
        let selectedEdits = unsuppressedEdits
        guard let correctedSentence = applying(
            selectedEdits,
            to: snapshot.checkedText,
            sentenceRange: snapshot.checkedRange
        ) else { return nil }
        let hasLetterDeletingSpellingRepair = selectedEdits.contains { edit in
            edit.kind == .spelling
                && edit.replacementText.filter { $0.isLetter || $0.isNumber }.count
                    < edit.originalText.filter { $0.isLetter || $0.isNumber }.count
        }
        let hasLexicalGrammarRepair = selectedEdits.contains { edit in
            guard edit.kind == .grammar else { return false }
            return edit.originalText.contains { $0.isLetter || $0.isNumber }
                || edit.replacementText.contains { $0.isLetter || $0.isNumber }
        }
        let acceptance: EditorFlowSuggestionAcceptance = forcesReview
            || reviewAlternatives != nil
            || hasLetterDeletingSpellingRepair
            || hasLexicalGrammarRepair
            ? .reviewOnly
            : .direct
        return EditorFlowSuggestion(
            documentID: snapshot.documentID,
            revision: snapshot.revision,
            selectedRange: snapshot.selectedRange,
            caretUTF16Offset: snapshot.caretUTF16Offset,
            sentenceRange: snapshot.checkedRange,
            originalSentence: snapshot.checkedText,
            correctedSentence: correctedSentence,
            source: .deterministic,
            acceptance: acceptance,
            edits: selectedEdits,
            reviewAlternatives: reviewAlternatives
        )
    }

    /// Whether a sentence with one of Apple's alternatives in it checks clean. The checker is asked
    /// for everything (`EditorFlowCheckingTypes.validation`); grammar counts only while it is
    /// checked, and with spelling off only a misspelling in the alternative itself counts.
    static func checkingValidationIsClean(
        _ results: [NSTextCheckingResult],
        orthography: NSOrthography?,
        options: EditorTextCheckingOptions,
        requiredSpellingRange: NSRange,
        checkedUTF16Length: Int
    ) -> Bool {
        orthography != nil && !results.contains { result in
            switch result.resultType {
            case .grammar:
                return options.checksGrammar
            case .spelling, .correction:
                guard !options.checksSpelling else { return true }
                guard result.range.location != NSNotFound,
                      result.range.location >= 0,
                      result.range.length > 0,
                      NSMaxRange(result.range) <= checkedUTF16Length
                else { return true }
                return NSIntersectionRange(
                    result.range,
                    requiredSpellingRange
                ).length > 0
            default:
                return false
            }
        }
    }

    /// Whether Apple's results for a corrected sentence flag a word one of `edits` wrote.
    private static func checkingResults(
        _ results: [NSTextCheckingResult],
        flag edits: [EditorFlowCorrectionEdit],
        inCorrectedSentence sentence: String
    ) -> Bool {
        var written: [NSRange] = []
        var delta = 0
        for edit in edits.sorted(by: { $0.range.location < $1.range.location }) {
            let length = (edit.replacementText as NSString).length
            written.append(NSRange(location: edit.range.location + delta, length: length))
            delta += length - edit.range.length
        }
        return results.contains { result in
            guard result.resultType == .grammar
                    || result.resultType == .spelling
                    || result.resultType == .correction
            else { return false }
            var ranges = [result.range]
            if result.resultType == .grammar {
                ranges = (result.grammarDetails ?? []).compactMap { detail in
                    (detail[NSGrammarRange] as? NSValue).map {
                        NSRange(location: result.range.location + $0.rangeValue.location, length: $0.rangeValue.length)
                    }
                }
                if ranges.isEmpty { ranges = [result.range] }
            }
            return ranges.contains { range in
                written.contains { NSIntersectionRange($0, range).length > 0 || $0.length == 0 && NSLocationInRange($0.location, range) }
            }
        }
    }

    static func repairLocale(from orthography: NSOrthography?) -> Locale {
        guard let language = orthography?.dominantLanguage,
              !language.isEmpty,
              Locale(identifier: language).language.languageCode
                != Locale.LanguageCode("und")
        else { return .current }
        return Locale(identifier: language)
    }

    static func validationSentence(
        _ sentence: String,
        alternativeCandidate: EditorFlowAlternativeCandidate,
        alternativeReplacement: String,
        concreteCandidates: [EditorFlowCorrectionCandidate]
    ) -> (text: String, replacementRange: NSRange)? {
        var replacements = concreteCandidates
        replacements.append(EditorFlowCorrectionCandidate(
            range: alternativeCandidate.range,
            replacementText: alternativeReplacement,
            kind: alternativeCandidate.kind
        ))
        replacements.sort { left, right in
            if left.range.location == right.range.location {
                return left.range.length < right.range.length
            }
            return left.range.location < right.range.location
        }
        var unique: [EditorFlowCorrectionCandidate] = []
        for replacement in replacements {
            if let previous = unique.last {
                if previous.range == replacement.range,
                   previous.replacementText == replacement.replacementText {
                    continue
                }
                guard NSIntersectionRange(previous.range, replacement.range).length == 0 else {
                    return nil
                }
            }
            unique.append(replacement)
        }
        let result = NSMutableString(string: sentence)
        for replacement in unique.reversed() {
            guard replacement.range.location >= 0,
                  replacement.range.length > 0,
                  NSMaxRange(replacement.range) <= result.length
            else { return nil }
            result.replaceCharacters(
                in: replacement.range,
                with: replacement.replacementText
            )
        }
        let precedingDelta = unique.reduce(0) { delta, replacement in
            guard replacement.range.location < alternativeCandidate.range.location else {
                return delta
            }
            return delta
                + (replacement.replacementText as NSString).length
                - replacement.range.length
        }
        return (
            result as String,
            NSRange(
                location: alternativeCandidate.range.location + precedingDelta,
                length: (alternativeReplacement as NSString).length
            )
        )
    }

    static func applying(
        _ edits: [EditorFlowCorrectionEdit],
        to sentence: String,
        sentenceRange: NSRange
    ) -> String? {
        let result = NSMutableString(string: sentence)
        for edit in edits.reversed() {
            let localRange = NSRange(
                location: edit.range.location - sentenceRange.location,
                length: edit.range.length
            )
            guard localRange.location >= 0,
                  localRange.length >= 0,
                  NSMaxRange(localRange) <= result.length
            else { return nil }
            result.replaceCharacters(in: localRange, with: edit.replacementText)
        }
        return result as String
    }
}

/// A suggestion the user accepted or dismissed. It is kept while its sentence (or, once accepted,
/// its corrected words) is still in the document, so the same fix is not offered again: after an
/// undo, a Delete that takes a fix back, or Esc.
struct EditorFlowSuggestionSuppression {
    struct Anchor {
        let range: NSRange
        let text: String
    }

    let documentID: String
    let originalAnchor: Anchor
    let edits: [EditorFlowCorrectionEdit]
    let acceptedAnchors: [Anchor]?

    init(_ suggestion: EditorFlowSuggestion, accepted: Bool) {
        documentID = suggestion.documentID
        originalAnchor = Anchor(
            range: suggestion.sentenceRange,
            text: suggestion.originalSentence
        )
        edits = suggestion.edits
        guard accepted else {
            acceptedAnchors = nil
            return
        }
        var delta = 0
        acceptedAnchors = suggestion.edits.map { edit in
            let replacementLength = (edit.replacementText as NSString).length
            let anchor = Anchor(
                range: NSRange(
                    location: edit.range.location + delta,
                    length: replacementLength
                ),
                text: edit.replacementText
            )
            delta += replacementLength - edit.range.length
            return anchor
        }
    }

    func suppresses(_ candidateEdit: EditorFlowCorrectionEdit) -> Bool {
        edits.contains {
            $0.range == candidateEdit.range
                && $0.originalText == candidateEdit.originalText
                && $0.replacementText == candidateEdit.replacementText
        }
    }

    func targetStillExists(in text: String) -> Bool {
        let source = text as NSString
        let originalStillExists = originalAnchor.range.location >= 0
            && NSMaxRange(originalAnchor.range) <= source.length
            && source.substring(with: originalAnchor.range) == originalAnchor.text
        if originalStillExists { return true }
        guard let acceptedAnchors,
              acceptedAnchors.allSatisfy({
            $0.range.location >= 0
                && NSMaxRange($0.range) <= source.length
                && source.substring(with: $0.range) == $0.text
        })
        else { return false }
        return true
    }

    func matchesCheckedSource(
        documentID: String?,
        checkedRange: NSRange,
        checkedText: String
    ) -> Bool {
        self.documentID == documentID
            && originalAnchor.range == checkedRange
            && originalAnchor.text == checkedText
    }

    /// Whether this suppression covers what a check just found: the same sentence, or one of the
    /// same fixes.
    func applies(
        to candidates: [EditorFlowCorrectionCandidate],
        snapshot: EditorFlowCheckSnapshot
    ) -> Bool {
        if matchesCheckedSource(
            documentID: snapshot.documentID,
            checkedRange: snapshot.checkedRange,
            checkedText: snapshot.checkedText
        ) {
            return true
        }
        let checked = snapshot.checkedText as NSString
        return candidates.contains { candidate in
            guard candidate.range.location >= 0,
                  candidate.range.length >= 0,
                  NSMaxRange(candidate.range) <= checked.length
            else { return false }
            return suppresses(EditorFlowCorrectionEdit(
                range: NSRange(
                    location: snapshot.checkedRange.location + candidate.range.location,
                    length: candidate.range.length
                ),
                originalText: checked.substring(with: candidate.range),
                replacementText: candidate.replacementText,
                kind: candidate.kind
            ))
        }
    }
}
