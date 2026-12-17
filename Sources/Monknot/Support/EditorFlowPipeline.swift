import AppKit
import MonknotCore

/// Whether the sentence at the caret leaves room for a completion.
enum EditorFlowRepairGate: Equatable {
    /// A check is running or was cut short, or a fix is shown: nothing is completed.
    case blocked
    /// Nothing for Flow to fix: a completion may follow.
    case clear
    /// Apple found something Flow does not fix, or ran out of time: the system's own marks stay,
    /// and nothing is completed until the sentence changes.
    case nativeFallback

    var allowsAutocomplete: Bool { self == .clear }
    /// Source lets AppKit's own inline predictions show unless a check is still running.
    var allowsNativePrediction: Bool { self != .blocked }
}

/// What keeps writing assistance from checking or completing at the caret right now. Checks wait
/// for `suspended`, `paused`, `unfocused` and `composing` to clear; completions for all of them.
struct EditorFlowHold: OptionSet {
    let rawValue: Int

    /// Flow leaves the text alone and keeps its state: Writing Tools have the text (Source), or
    /// no page is shown (Preview). Nothing is scheduled, checked or scanned.
    static let suspended = EditorFlowHold(rawValue: 1 << 0)
    /// Flow runs nothing where the caret is: a Preview table cell, or a menu open over the page. A
    /// completion stops; a check already running is dropped as stale when it returns.
    static let paused = EditorFlowHold(rawValue: 1 << 1)
    /// The editor does not have keyboard focus.
    static let unfocused = EditorFlowHold(rawValue: 1 << 2)
    /// An input method is composing text (Source's marked text).
    static let composing = EditorFlowHold(rawValue: 1 << 3)
    /// Something the editor started holds completions back: Writing Tools about to open
    /// (Source), or a patch on its way to the page (Preview).
    static let completionsDeferred = EditorFlowHold(rawValue: 1 << 4)
    /// A fix is shown: no completion beside it.
    static let repairShown = EditorFlowHold(rawValue: 1 << 5)
}

/// The text a protected-range scan was made of. Its ranges count only while the editor still
/// shows exactly that text.
struct EditorFlowTextStamp: Equatable {
    let revision: Int
    /// Source's count of storage edits, which also sees edits that bypass `textDidChange`.
    let editCount: Int
    let mode: FlowSourceMode
    /// The storage the text is in (Source); nil for Preview's adopted copy.
    let storage: ObjectIdentifier?
}

/// The rest of a completion after the user took its next word, shown again once the sentence
/// checks clear.
struct EditorFlowPendingProseRemainder {
    let documentID: String
    let revision: Int
    let sourceUTF16Length: Int
    let selectedRange: NSRange
    let continuation: String
    /// The completion was on screen when its word was taken, so its rest counts as seen.
    let wasShown: Bool
}

/// What `EditorFlowPipeline` needs from the editor it runs in: the text and caret, what holds
/// Flow back, how a fix or completion is shown, and where an attempt's end is recorded.
@MainActor
protocol EditorFlowPipelineHost: AnyObject {
    var flowDocumentID: String? { get }
    /// nil while Flow is off for the text (Source with no source mode).
    var flowSourceMode: FlowSourceMode? { get }
    var flowOptions: EditorTextCheckingOptions { get }
    var flowText: String { get }
    var flowRevision: Int { get }
    /// nil while there is no caret to check at.
    var flowSelection: NSRange? { get }
    /// The text protected ranges are scanned for now, or nil while none can be.
    var flowTextStamp: EditorFlowTextStamp? { get }
    /// The spelling document Flow's checks run in.
    var flowSpellDocumentTag: Int { get }
    var flowHold: EditorFlowHold { get }

    /// Whether the sentence a fix changes is in view (Source scrolls; Preview always shows it).
    func flowRepairIsVisible(_ suggestion: EditorFlowSuggestion) -> Bool
    /// Shows a fix for review, or applies a direct one. False when that did not happen.
    func flowPresentRepair(_ suggestion: EditorFlowSuggestion) -> Bool
    /// The part of a model's completion the editor can show at `location`, or nil for none.
    func flowVisibleCompletion(_ continuation: String, at location: Int) -> String?
    /// `alreadyShown` is the rest of a completion that was on screen before its word was taken.
    func flowPresentCompletion(_ suggestion: EditorFlowProseSuggestion, alreadyShown: Bool)
    /// Removes the completion shown, if any; true when there was one.
    func flowWithdrawCompletion() -> Bool

    /// A scan's ranges were just adopted.
    func flowDidScanProtectedRanges(_ ranges: [NSRange])
    /// The gate, a completion request or the protected ranges changed (Source's AppKit
    /// predictions and Writing Tools follow them).
    func flowAvailabilityDidChange()
    /// An attempt of `owner` runs for `token`; the same token again continues it (a check that
    /// waited for the protected ranges).
    func flowAttemptDidStart(_ owner: EditorFlowDiagnosticOwner, token: Int)
    /// An attempt ended for `reason`; with a `token`, only that attempt. `refreshingAvailability`
    /// refreshes availability first and notes whether AppKit's predictions came back.
    func flowAttemptDidEnd(
        _ owner: EditorFlowDiagnosticOwner,
        reason: EditorFlowTerminalReason,
        token: Int?,
        refreshingAvailability: Bool
    )
}

/// Writing assistance (Flow) as it runs in either editor: the request tokens, tasks and deadlines,
/// the checker → candidates → validation chain, the on-device model's repairs and completions, and
/// the scan of protected Markdown. Every decision, pause and cooldown comes from
/// `EditorFlowRepairPolicy`; `MarkdownTextEditor.Coordinator` (Source) and
/// `MarkdownPreviewFlowCoordinator` (Preview) supply the text and show what this finds.
///
/// `@preconcurrency`: Source's coordinator is not actor-isolated, like the AppKit delegate it is,
/// and calls in on the main thread as it calls AppKit.
@preconcurrency @MainActor
final class EditorFlowPipeline {
    struct Configuration {
        var checkingClient: EditorFlowCheckingClient = .system
        var proseCompletionService: FlowProseCompletionService = .system
        var sentenceRepairService: FlowSentenceRepairService = .system
        var protectedRangeProvider: @Sendable (String, FlowSourceMode) -> [NSRange] = { text, mode in
            FlowProtectedRangeService().protectedRanges(in: text, mode: mode)
        }
        /// Replaces the typing cadence's pause before a check.
        var checkDelayNanoseconds: UInt64?
        /// Replaces the typing cadence's pause before the model is asked for a completion.
        var proseCompletionDelayNanoseconds: UInt64?
        /// Replaces the typing cadence's pause before the model is asked to repair a sentence.
        var sentenceRepairDelayNanoseconds: UInt64?
        /// Replaces the typing cadence's pause before a fix is applied or shown.
        var fixDelayNanoseconds: UInt64?
        var checkingTimeoutNanoseconds = EditorFlowTiming.checkingTimeoutNanoseconds
        var protectedRangesDelayNanoseconds = EditorFlowTiming.protectedRangesDelayNanoseconds
        /// How long the model may take to choose among Apple's fixes before Apple's own shows.
        var modelChoiceTimeoutNanoseconds = EditorFlowTiming.modelChoiceTimeoutNanoseconds
    }

    /// The checker's answer for a text whose protected ranges are still being scanned.
    private struct PendingProtectedRangesRetry {
        let snapshot: EditorFlowCheckSnapshot
        let token: Int
        let results: [NSTextCheckingResult]
        let orthography: NSOrthography?
        let documentTag: Int
    }

    private struct ProtectedRangesSnapshot {
        let stamp: EditorFlowTextStamp
        let ranges: [NSRange]
    }

    private struct ProseCompletionSnapshot {
        let documentID: String
        let revision: Int
        let sourceUTF16Length: Int
        let selectedRange: NSRange
        let context: EditorFlowProseContext
        let mode: FlowSourceMode
        let options: EditorTextCheckingOptions
    }

    private struct PreparedProseCompletion {
        let snapshot: ProseCompletionSnapshot
        let request: FlowProseCompletionRequest
        let service: FlowProseCompletionService
    }

    private enum ProseCompletionPreparation {
        case prepared(PreparedProseCompletion)
        case terminal(EditorFlowTerminalReason)
    }

    private struct PendingProseCompletionRetry {
        let token: Int
        let expiresAt: Date
    }

    /// A completion the model gave while it was still repairing the sentence before the caret:
    /// shown as soon as the repair leaves the sentence as it is.
    private struct ReadyProseCompletion {
        let outcome: FlowModelOutcome
        let continuesTypedText: Bool
        let snapshot: ProseCompletionSnapshot
        let token: Int
    }

    weak var host: EditorFlowPipelineHost?
    let configuration: Configuration
    var gate = EditorFlowRepairGate.blocked
    /// A fix the user took or turned down, not offered again while its sentence is there.
    var suppression: EditorFlowSuggestionSuppression?

    private var requestToken = 0
    private var checkTask: Task<Void, Never>?
    private var repairTask: Task<Void, Never>?
    /// A fix found before the user had paused long enough for it to be shown.
    private var fixPresentationTask: Task<Void, Never>?
    private var pendingProtectedRangesRetry: PendingProtectedRangesRetry?
    private var proseRequestToken = 0
    private var proseCompletionTask: Task<Void, Never>?
    private var pendingProseCompletionRetry: PendingProseCompletionRetry?
    private var pendingProseRemainder: EditorFlowPendingProseRemainder?
    private var readyProseCompletion: ReadyProseCompletion?
    /// The completion request that runs while the model repairs the sentence before the caret.
    private var proseAheadOfRepairToken: Int?
    /// The completion that would follow the one on screen, asked for while the user reads it.
    private var prefetchTask: Task<Void, Never>?
    private var prefetchRequest: FlowProseCompletionRequest?
    /// The user just took a whole completion: the next is asked for as soon as the sentence
    /// checks clean, without waiting for a pause.
    private var chainsNextCompletion = false
    /// The check that follows a completion the user took, whose clean end asks for the next one
    /// at once.
    private var chainedCheckToken: Int?
    private var proseCompletionCooldown = EditorFlowModelCooldown()
    private var sentenceRepairCooldown = EditorFlowModelCooldown()
    private var cadence = EditorFlowTypingCadence()
    private var protectedRangesSnapshot: ProtectedRangesSnapshot?
    private var protectedRangesTask: Task<Void, Never>?
    private var protectedRangesGeneration = 0
    private var protectedRangesDelayNanoseconds: UInt64

    init(configuration: Configuration) {
        self.configuration = configuration
        protectedRangesDelayNanoseconds = configuration.protectedRangesDelayNanoseconds
    }

    /// Whether the on-device model is being asked for a completion, waits to be, or has given one
    /// that waits for the sentence's repair.
    var isRequestingProseCompletion: Bool {
        proseCompletionTask != nil || readyProseCompletion != nil
    }

    /// The pause before the sentence is checked: the editor's own, or the typing cadence's.
    private var checkPauseNanoseconds: UInt64 {
        configuration.checkDelayNanoseconds ?? EditorFlowTiming.nanoseconds(cadence.checkPause)
    }

    /// What is left of the pause before the model is asked for a completion: none right after the
    /// user took one, since they are reading on.
    private var proseCompletionPauseNanoseconds: UInt64 {
        if chainsNextCompletion || chainedCheckToken == requestToken { return 0 }
        return configuration.proseCompletionDelayNanoseconds
            ?? EditorFlowTiming.nanoseconds(cadence.remainingModelPause())
    }

    /// What is left of the pause before the model is asked to repair the sentence.
    private var sentenceRepairPauseNanoseconds: UInt64 {
        configuration.sentenceRepairDelayNanoseconds
            ?? EditorFlowTiming.nanoseconds(cadence.remainingModelPause())
    }

    /// What is left of the pause before a fix is applied or shown.
    private var fixPauseNanoseconds: UInt64 {
        configuration.fixDelayNanoseconds
            ?? EditorFlowTiming.nanoseconds(cadence.remainingFixPause())
    }

    /// Readies the on-device model while the user types, so the first request after a pause does
    /// not wait for it to load. One session is enough: the model they share loads for both, and
    /// each prewarm takes a turn on it.
    private func prewarmModels(for options: EditorTextCheckingOptions) {
        guard options.onDeviceProseCompletions else { return }
        if options.inlinePredictions {
            configuration.proseCompletionService.prewarm(for: .current)
        } else if options.checksSpelling || options.checksGrammar {
            configuration.sentenceRepairService.prewarm(for: .current)
        }
    }

    /// Forgets which fixes the user took or turned down and which models failed: the editor
    /// shows another document, or the settings changed.
    func forgetDecisions() {
        suppression = nil
        chainsNextCompletion = false
        proseCompletionCooldown.end()
        sentenceRepairCooldown.end()
    }

    /// The user took a whole completion, or its last word: the next is asked for as soon as the
    /// sentence it ends checks clean, without the pause that tells a writer has stopped.
    func noteCompletionTaken() {
        chainsNextCompletion = true
    }

    /// Drops the suppressed fix once its sentence and corrected words are gone from the text.
    func refreshSuppression() {
        guard let suppression else { return }
        guard let host,
              suppression.documentID == host.flowDocumentID,
              suppression.targetStillExists(in: host.flowText)
        else {
            self.suppression = nil
            return
        }
    }

    // MARK: - Cancelling

    /// Ends every check, model call and completion. Returns whether a completion was running,
    /// waiting or shown.
    @discardableResult
    func cancel(reason: EditorFlowTerminalReason = .stale) -> Bool {
        let hadProseCompletion = cancelProseCompletion(reason: reason)
        attemptEnded(.sentenceRepair, reason)
        cancelChecks()
        return hadProseCompletion
    }

    /// Ends the sentence check in flight and the model's repair, and leaves what is shown.
    func cancelChecks() {
        requestToken &+= 1
        checkTask?.cancel()
        checkTask = nil
        repairTask?.cancel()
        repairTask = nil
        fixPresentationTask?.cancel()
        fixPresentationTask = nil
        pendingProtectedRangesRetry = nil
    }

    /// Ends the completion asked for, waiting or shown. Returns whether there was one.
    @discardableResult
    func cancelProseCompletion(reason: EditorFlowTerminalReason = .stale) -> Bool {
        let hadCompletion = proseCompletionTask != nil
            || pendingProseCompletionRetry != nil
            || pendingProseRemainder != nil
            || readyProseCompletion != nil
        proseRequestToken &+= 1
        proseCompletionTask?.cancel()
        proseCompletionTask = nil
        pendingProseCompletionRetry = nil
        pendingProseRemainder = nil
        readyProseCompletion = nil
        proseAheadOfRepairToken = nil
        let hadPresentation = host?.flowWithdrawCompletion() == true
        attemptEnded(.autocomplete, reason)
        return hadCompletion || hadPresentation
    }

    // MARK: - Sentence checks

    /// Checks the sentence at the caret once the user pauses (`EditorFlowTypingCadence`), or the
    /// one ending at `endOffset` as finished. `requestsAutocompleteAfterClear` says a key typed
    /// text, which also times the user's typing; `immediate` checks at once (Check Document Now).
    func scheduleCheck(
        completedSentenceEndingAt endOffset: Int? = nil,
        requestsAutocompleteAfterClear: Bool = false,
        immediate: Bool = false
    ) {
        guard let host else { return }
        let chains = chainsNextCompletion
        chainsNextCompletion = false
        chainedCheckToken = nil
        if requestsAutocompleteAfterClear || endOffset != nil {
            cadence.noteKey()
        }
        let hold = host.flowHold
        if hold.contains(.suspended) { return }
        if hold.contains(.paused) {
            gate = .blocked
            cancelProseCompletion()
            return
        }
        let options = host.flowOptions
        let requestsAutocomplete = requestsAutocompleteAfterClear || chains
        if requestsAutocomplete {
            prewarmModels(for: options)
        }
        guard let mode = host.flowSourceMode,
              options.checksSpelling || options.checksGrammar
        else {
            // Nothing to check: the completion follows at once after one was taken whole.
            chainsNextCompletion = chains
            finishSentenceRepairClear(requestsAutocomplete: requestsAutocomplete)
            chainsNextCompletion = false
            return
        }
        let text = host.flowText
        guard hold.isDisjoint(with: [.unfocused, .composing]),
              let documentID = host.flowDocumentID,
              let selection = host.flowSelection,
              let plan = EditorFlowCheckPlanner.plan(
                in: text,
                selectedRange: endOffset.map { NSRange(location: $0, length: 0) } ?? selection
              )
        else {
            gate = .blocked
            host.flowAvailabilityDidChange()
            return
        }

        let offersSentenceBatch = plan.isBatchSafe
            && (endOffset != nil || plan.offersSentenceBatch)
        gate = .blocked
        cancelProseCompletion()
        host.flowAvailabilityDidChange()

        let token = requestToken
        let snapshot = EditorFlowCheckSnapshot(
            documentID: documentID,
            revision: host.flowRevision,
            checkedText: (text as NSString).substring(with: plan.range),
            checkedRange: plan.range,
            selectedRange: selection,
            caretUTF16Offset: NSMaxRange(selection),
            options: options,
            sourceMode: mode,
            coversWholeCurrentSentence: plan.coversWholeCurrentSentence,
            offersSentenceBatch: offersSentenceBatch,
            checksCompletedStructuralSentence: endOffset != nil,
            requestsAutocompleteAfterClear: requestsAutocomplete
        )
        if chains {
            chainedCheckToken = token
        }
        let delayNanoseconds = immediate || chains ? 0 : checkPauseNanoseconds
        checkTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: delayNanoseconds)
            } catch {
                return
            }
            guard let self else { return }
            guard self.isCurrent(snapshot, token: token) else {
                self.attemptEnded(.sentenceRepair, .stale, token: token)
                return
            }
            self.requestCorrection(for: snapshot, token: token)
        }
    }

    /// A line break finished a sentence: check it as complete.
    func scheduleCompletedSentenceCheck(endingAt endOffset: Int) {
        guard let host,
              endOffset > 0,
              endOffset <= (host.flowText as NSString).length
        else { return }
        cancelChecks()
        scheduleCheck(completedSentenceEndingAt: endOffset)
    }

    private func isCurrent(_ snapshot: EditorFlowCheckSnapshot, token: Int) -> Bool {
        guard token == requestToken,
              let host,
              host.flowHold.isDisjoint(with: [.suspended, .paused, .unfocused, .composing]),
              host.flowSourceMode == snapshot.sourceMode,
              host.flowOptions == snapshot.options,
              host.flowDocumentID == snapshot.documentID,
              host.flowRevision == snapshot.revision,
              host.flowSelection == snapshot.selectedRange,
              snapshot.caretUTF16Offset == NSMaxRange(snapshot.selectedRange),
              snapshot.checkedRange.location >= 0
        else { return false }
        let text = host.flowText as NSString
        return NSMaxRange(snapshot.checkedRange) <= text.length
            && text.substring(with: snapshot.checkedRange) == snapshot.checkedText
    }

    private func requestCorrection(for snapshot: EditorFlowCheckSnapshot, token: Int) {
        guard let host, isCurrent(snapshot, token: token) else {
            attemptEnded(.sentenceRepair, .stale, token: token)
            return
        }
        host.flowAttemptDidStart(.sentenceRepair, token: token)
        let documentTag = host.flowSpellDocumentTag
        armCheckingDeadline(snapshot: snapshot, token: token)
        configuration.checkingClient.request(
            snapshot.checkedText,
            NSRange(location: 0, length: (snapshot.checkedText as NSString).length),
            EditorFlowCheckingTypes.value(for: snapshot.options),
            documentTag
        ) { [weak self] results, orthography in
            DispatchQueue.main.async { [weak self] in
                self?.receiveResults(
                    results,
                    orthography: orthography,
                    snapshot: snapshot,
                    token: token,
                    documentTag: documentTag
                )
            }
        }
    }

    private func receiveResults(
        _ results: [NSTextCheckingResult],
        orthography: NSOrthography?,
        snapshot: EditorFlowCheckSnapshot,
        token: Int,
        documentTag: Int
    ) {
        guard isCurrent(snapshot, token: token) else {
            attemptEnded(.sentenceRepair, .stale, token: token)
            return
        }
        guard let ranges = currentProtectedRanges else {
            // The scan for this text is still running; this answer is used when it ends.
            pendingProtectedRangesRetry = PendingProtectedRangesRetry(
                snapshot: snapshot,
                token: token,
                results: results,
                orthography: orthography,
                documentTag: documentTag
            )
            return
        }
        checkTask?.cancel()
        checkTask = nil
        pendingProtectedRangesRetry = nil
        let repairLocale = EditorFlowRepairPolicy.repairLocale(from: orthography)
        let detectedIssues: [EditorFlowDetectedIssue]
        switch EditorFlowRepairPolicy.step(afterChecking: results, snapshot: snapshot, protectedRanges: ranges) {
        case let .end(end):
            finish(end, snapshot: snapshot)
            return
        case .modelRepair:
            attemptModelRepair(
                appleFoundIssues: false,
                snapshot: snapshot,
                token: token,
                documentTag: documentTag,
                locale: repairLocale
            )
            return
        case let .resolve(issues):
            detectedIssues = issues
        }
        let candidates = EditorFlowRepairPolicy.appleCandidates(in: results, snapshot: snapshot)
        let findings = EditorFlowAppleFindings(
            flags: EditorFlowAppleFindings.flags(in: results, checkedText: snapshot.checkedText)
        )
        guard !candidates.spellingLookups.isEmpty else {
            finishAppleCandidateResolution(
                concreteCandidates: candidates.concrete,
                alternativeCandidates: candidates.alternatives,
                detectedIssues: detectedIssues,
                snapshot: snapshot,
                token: token,
                documentTag: documentTag,
                repairLocale: repairLocale,
                protectedRanges: ranges,
                findings: findings
            )
            return
        }
        armCheckingDeadline(snapshot: snapshot, token: token)
        requestSpellingCandidates(
            candidates,
            detectedIssues: detectedIssues,
            snapshot: snapshot,
            token: token,
            documentTag: documentTag,
            repairLocale: repairLocale,
            protectedRanges: ranges,
            findings: findings
        )
    }

    /// Asks Apple, for every misspelled word at once, for its guesses and for the word its
    /// autocorrection would choose, and goes on once all have answered, with the alternatives in
    /// the order of the words (`EditorFlowRepairPolicy.spellingResolution`). A word Flow leaves
    /// alone, most often a name, is no longer an issue to fix, but the model still reads it.
    private func requestSpellingCandidates(
        _ candidates: EditorFlowAppleCandidates,
        detectedIssues: [EditorFlowDetectedIssue],
        snapshot: EditorFlowCheckSnapshot,
        token: Int,
        documentTag: Int,
        repairLocale: Locale,
        protectedRanges: [NSRange],
        findings: EditorFlowAppleFindings
    ) {
        guard isCurrent(snapshot, token: token) else { return }
        let lookups = candidates.spellingLookups
        let language = repairLocale.identifier
        // Each word has two answers: the client's candidates (2 × index) and Apple's
        // autocorrection with its spelling guesses (+ 1).
        let answers = EditorFlowParallelAnswers<EditorFlowSpellingAnswer>(count: lookups.count * 2)
        let finish: ([EditorFlowSpellingAnswer]) -> Void = { [weak self] all in
            guard let self, self.isCurrent(snapshot, token: token) else { return }
            var concrete = candidates.concrete
            var alternatives: [EditorFlowAlternativeCandidate] = []
            var leftAlone: [NSRange] = []
            var findings = findings
            for (index, lookup) in lookups.enumerated() {
                guard case let .guesses(clientCandidates) = all[2 * index],
                      case let .suggestions(suggestions) = all[2 * index + 1]
                else { continue }
                let guesses = suggestions.guesses.map {
                    NSTextCheckingResult.correctionCheckingResult(range: lookup.range, replacementString: $0)
                }
                let resolution = EditorFlowRepairPolicy.spellingResolution(
                    for: lookup,
                    autocorrection: suggestions.autocorrection,
                    candidateResults: guesses + clientCandidates,
                    in: snapshot.checkedText
                )
                if let certain = resolution.certain {
                    concrete.append(certain)
                }
                if let alternative = resolution.alternative {
                    alternatives.append(alternative)
                }
                if resolution.certain == nil, resolution.alternative == nil, lookup.primaryReplacement == nil,
                   EditorFlowRepairPolicy.isLikelyName(lookup.range, in: snapshot.checkedText) {
                    leftAlone.append(lookup.range)
                }
                findings.addSpelling(
                    lookup.range,
                    suggestions: resolution.alternative?.replacementTexts
                        ?? [resolution.certain?.replacementText ?? lookup.primaryReplacement].compactMap { $0 }
                )
            }
            self.finishAppleCandidateResolution(
                concreteCandidates: concrete,
                alternativeCandidates: alternatives + candidates.alternatives,
                detectedIssues: detectedIssues.filter { issue in
                    !(issue.kind == .spelling && leftAlone.contains(issue.range))
                },
                snapshot: snapshot,
                token: token,
                documentTag: documentTag,
                repairLocale: repairLocale,
                protectedRanges: protectedRanges,
                findings: findings
            )
        }
        for (index, lookup) in lookups.enumerated() {
            configuration.checkingClient.requestCandidates(
                snapshot.checkedText,
                lookup.range,
                EditorFlowCheckingTypes.spellingCandidates,
                documentTag
            ) { candidateResults in
                DispatchQueue.main.async {
                    if let all = answers.record(.guesses(candidateResults), at: 2 * index) { finish(all) }
                }
            }
            configuration.checkingClient.requestCorrection(
                snapshot.checkedText,
                lookup.range,
                language,
                documentTag
            ) { suggestions in
                DispatchQueue.main.async {
                    if let all = answers.record(.suggestions(suggestions), at: 2 * index + 1) { finish(all) }
                }
            }
        }
    }

    private func finishAppleCandidateResolution(
        concreteCandidates: [EditorFlowCorrectionCandidate],
        alternativeCandidates: [EditorFlowAlternativeCandidate],
        detectedIssues: [EditorFlowDetectedIssue],
        snapshot: EditorFlowCheckSnapshot,
        token: Int,
        documentTag: Int,
        repairLocale: Locale,
        protectedRanges: [NSRange],
        findings: EditorFlowAppleFindings
    ) {
        guard let host, isCurrent(snapshot, token: token) else { return }
        guard !detectedIssues.isEmpty else {
            // Apple flagged only words Flow leaves alone, most often names: the sentence is as
            // clean as one Apple found clean.
            checkTask?.cancel()
            checkTask = nil
            if snapshot.offersSentenceBatch, snapshot.options.onDeviceProseCompletions {
                attemptModelRepair(
                    appleFoundIssues: false,
                    snapshot: snapshot,
                    token: token,
                    documentTag: documentTag,
                    locale: repairLocale,
                    findings: findings
                )
            } else {
                finish(.clear(.clean), snapshot: snapshot)
            }
            return
        }
        func presentAppleCandidates(_ candidates: [EditorFlowCorrectionCandidate], forcesReview: Bool) {
            checkTask?.cancel()
            checkTask = nil
            if !presentCandidates(
                candidates,
                detectedIssues: detectedIssues,
                snapshot: snapshot,
                token: token,
                documentTag: documentTag,
                repairLocale: repairLocale,
                findings: findings,
                forcesReview: forcesReview
            ) {
                finishAppleCandidatesUnresolved(
                    candidates,
                    snapshot: snapshot,
                    token: token,
                    documentTag: documentTag,
                    repairLocale: repairLocale,
                    findings: findings
                )
            }
        }

        switch EditorFlowRepairPolicy.step(
            concreteCandidates: concreteCandidates,
            alternatives: alternativeCandidates,
            detectedIssues: detectedIssues,
            snapshot: snapshot,
            protectedRanges: protectedRanges,
            sourceUTF16Length: (host.flowText as NSString).length
        ) {
        case let .validate(candidate, remainingCandidates, forcesReview):
            if checkTask == nil {
                armCheckingDeadline(snapshot: snapshot, token: token)
            }
            validateAlternatives(
                candidate,
                concreteCandidates: remainingCandidates,
                detectedIssues: detectedIssues,
                snapshot: snapshot,
                token: token,
                documentTag: documentTag,
                repairLocale: repairLocale,
                forcesReview: forcesReview,
                findings: findings
            )
        case let .present(candidates):
            presentAppleCandidates(candidates, forcesReview: false)
        case let .presentForReview(candidates):
            // Autocorrection's choice for a word with other guesses is right about half the time
            // in a sentence with several misspellings ("rich" for "dich"). The model chooses for
            // each word when it can, with the fixes Apple is sure of as the fallback; without it,
            // only those are fixed, and the other words keep the system's underline.
            let unsure = Set(alternativeCandidates.map(\.range))
            let sure = candidates.filter { !unsure.contains($0.range) }
            let sureIssues = detectedIssues.filter { !($0.kind == .spelling && unsure.contains($0.range)) }
            if modelCanReadSentence(snapshot, locale: repairLocale) {
                checkTask?.cancel()
                checkTask = nil
                attemptModelRepair(
                    appleFoundIssues: true,
                    snapshot: snapshot,
                    token: token,
                    documentTag: documentTag,
                    locale: repairLocale,
                    findings: findings,
                    fallback: sure.isEmpty
                        ? nil
                        : deterministicSuggestion(sure, detectedIssues: sureIssues, snapshot: snapshot)
                            .flatMap { $0.acceptance == .direct ? $0 : nil },
                    choosesAmongAppleFixes: true
                )
                return
            }
            guard !sure.isEmpty else {
                presentAppleCandidates([], forcesReview: false)
                return
            }
            checkTask?.cancel()
            checkTask = nil
            if !presentCandidates(
                sure,
                detectedIssues: sureIssues,
                snapshot: snapshot,
                token: token,
                documentTag: documentTag,
                repairLocale: repairLocale,
                findings: findings
            ) {
                finishAppleCandidatesUnresolved(
                    sure,
                    snapshot: snapshot,
                    token: token,
                    documentTag: documentTag,
                    repairLocale: repairLocale,
                    findings: findings
                )
            }
        }
    }

    private func finishAppleCandidatesUnresolved(
        _ candidates: [EditorFlowCorrectionCandidate],
        snapshot: EditorFlowCheckSnapshot,
        token: Int,
        documentTag: Int,
        repairLocale: Locale,
        findings: EditorFlowAppleFindings
    ) {
        guard gate != .nativeFallback else { return }
        if let end = EditorFlowRepairPolicy.end(
            afterUnresolvedFixes: candidates,
            snapshot: snapshot,
            suppression: suppression
        ) {
            finish(end, snapshot: snapshot)
        } else {
            attemptModelRepair(
                appleFoundIssues: true,
                snapshot: snapshot,
                token: token,
                documentTag: documentTag,
                locale: repairLocale,
                findings: findings
            )
        }
    }

    /// Shows the fix Apple's results make, or applies it when it is certain. A fix that waits for
    /// review goes to the on-device model first when it is on: the model reads the sentence and
    /// chooses among Apple's suggestions ("asking" for "asing" in "When asing a question", where
    /// autocorrection chooses "using"), and Apple's fix shows if the model gives nothing usable.
    /// False when there is none to show, it is out of view, or the editor did not show it.
    private func presentCandidates(
        _ localCandidates: [EditorFlowCorrectionCandidate],
        detectedIssues: [EditorFlowDetectedIssue],
        snapshot: EditorFlowCheckSnapshot,
        token: Int,
        documentTag: Int,
        repairLocale: Locale,
        findings: EditorFlowAppleFindings,
        reviewAlternatives: EditorFlowReviewAlternatives? = nil,
        forcesReview: Bool = false,
        unsureRanges: Set<NSRange> = []
    ) -> Bool {
        guard let host,
              isCurrent(snapshot, token: token),
              let ranges = currentProtectedRanges,
              let suggestion = EditorFlowRepairPolicy.deterministicSuggestion(
                candidates: localCandidates,
                detectedIssues: detectedIssues,
                snapshot: snapshot,
                protectedRanges: ranges,
                sourceUTF16Length: (host.flowText as NSString).length,
                suppression: suppression,
                reviewAlternatives: reviewAlternatives,
                forcesReview: forcesReview
              ),
              suggestion.matches(
                documentID: snapshot.documentID,
                revision: snapshot.revision,
                text: host.flowText,
                selectedRange: snapshot.selectedRange
              )
        else { return false }
        if suggestion.acceptance == .reviewOnly, modelCanReadSentence(snapshot, locale: repairLocale) {
            guard host.flowRepairIsVisible(suggestion) else {
                finishSentenceRepairUnresolved(reason: .unresolvedAppleResult)
                return false
            }
            // If the model gives nothing usable, only what Apple would fix by itself shows: a fix
            // without the words it was unsure of, and only if it would apply without review.
            let sure = localCandidates.filter { !unsureRanges.contains($0.range) }
            let sureFix = sure.isEmpty ? nil : deterministicSuggestion(
                sure,
                detectedIssues: detectedIssues.filter { !unsureRanges.contains($0.range) },
                snapshot: snapshot
            )
            attemptModelRepair(
                appleFoundIssues: true,
                snapshot: snapshot,
                token: token,
                documentTag: documentTag,
                locale: repairLocale,
                findings: findings,
                fallback: sureFix?.acceptance == .direct ? sureFix : nil,
                appleReview: suggestion
            )
            return true
        }
        return presentRepairOncePaused(
            suggestion,
            snapshot: snapshot,
            token: token,
            reason: .visibleDeterministicRepair,
            unresolvedReason: .unresolvedAppleResult
        )
    }

    /// The fix Apple's results make of `candidates`, as `presentCandidates` would show it, or nil.
    private func deterministicSuggestion(
        _ candidates: [EditorFlowCorrectionCandidate],
        detectedIssues: [EditorFlowDetectedIssue],
        snapshot: EditorFlowCheckSnapshot
    ) -> EditorFlowSuggestion? {
        guard let host,
              let ranges = currentProtectedRanges,
              let suggestion = EditorFlowRepairPolicy.deterministicSuggestion(
                candidates: candidates,
                detectedIssues: detectedIssues,
                snapshot: snapshot,
                protectedRanges: ranges,
                sourceUTF16Length: (host.flowText as NSString).length,
                suppression: suppression
              ),
              suggestion.matches(
                documentID: snapshot.documentID,
                revision: snapshot.revision,
                text: host.flowText,
                selectedRange: snapshot.selectedRange
              )
        else { return nil }
        return suggestion
    }

    /// Whether the on-device model can read the sentence now: it is on and available for the
    /// language, it has not just failed on this sentence, and the sentence is one it takes.
    private func modelCanReadSentence(_ snapshot: EditorFlowCheckSnapshot, locale: Locale) -> Bool {
        snapshot.offersSentenceBatch
            && snapshot.options.onDeviceProseCompletions
            && host?.flowOptions.onDeviceProseCompletions == true
            && !sentenceRepairCooldown.applies(to: snapshot.checkedText)
            && FlowSentenceRepairRequest(sentence: snapshot.checkedText, locale: locale) != nil
            && configuration.sentenceRepairService.isAvailable(for: locale)
    }

    /// Shows a fix, or applies a direct one, once the writer has paused for the cadence's fix pause,
    /// so an automatic edit never lands between two keys of the same burst. A key before then makes
    /// the check stale and cancels this. False when the fix cannot be shown now; a fix that cannot
    /// be shown once the pause is over leaves the sentence to the system, as one that cannot be
    /// shown at once does.
    private func presentRepairOncePaused(
        _ suggestion: EditorFlowSuggestion,
        snapshot: EditorFlowCheckSnapshot,
        token: Int,
        reason: EditorFlowTerminalReason,
        unresolvedReason: EditorFlowTerminalReason,
        willPresent: (() -> Void)? = nil
    ) -> Bool {
        let pause = fixPauseNanoseconds
        guard pause > 0 else {
            return presentRepair(
                suggestion,
                reason: reason,
                unresolvedReason: unresolvedReason,
                willPresent: willPresent
            )
        }
        guard host?.flowRepairIsVisible(suggestion) == true else {
            finishSentenceRepairUnresolved(reason: unresolvedReason)
            return false
        }
        fixPresentationTask?.cancel()
        fixPresentationTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: pause)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.fixPresentationTask = nil
            guard self.isCurrent(snapshot, token: token),
                  let host = self.host,
                  suggestion.matches(
                    documentID: snapshot.documentID,
                    revision: snapshot.revision,
                    text: host.flowText,
                    selectedRange: snapshot.selectedRange
                  )
            else {
                self.attemptEnded(.sentenceRepair, .stale, token: token)
                return
            }
            _ = self.presentRepair(
                suggestion,
                reason: reason,
                unresolvedReason: unresolvedReason,
                willPresent: willPresent
            )
        }
        return true
    }

    private func presentRepair(
        _ suggestion: EditorFlowSuggestion,
        reason: EditorFlowTerminalReason,
        unresolvedReason: EditorFlowTerminalReason,
        willPresent: (() -> Void)?
    ) -> Bool {
        guard let host else { return false }
        guard host.flowRepairIsVisible(suggestion) else {
            finishSentenceRepairUnresolved(reason: unresolvedReason)
            return false
        }
        willPresent?()
        cancelProseCompletion()
        gate = .blocked
        attemptEnded(.sentenceRepair, reason)
        guard host.flowPresentRepair(suggestion) else {
            gate = .nativeFallback
            host.flowAvailabilityDidChange()
            return false
        }
        host.flowAvailabilityDidChange()
        return true
    }

    /// Checks the sentence with each of one issue's alternatives in it, all at once, and goes on
    /// once every check has answered, with the clean alternatives in their original order.
    private func validateAlternatives(
        _ candidate: EditorFlowAlternativeCandidate,
        concreteCandidates: [EditorFlowCorrectionCandidate],
        detectedIssues: [EditorFlowDetectedIssue],
        snapshot: EditorFlowCheckSnapshot,
        token: Int,
        documentTag: Int,
        repairLocale: Locale,
        forcesReview: Bool,
        findings: EditorFlowAppleFindings
    ) {
        guard isCurrent(snapshot, token: token) else {
            attemptEnded(.sentenceRepair, .stale, token: token)
            return
        }
        let validations = candidate.replacementTexts.compactMap { replacement in
            EditorFlowRepairPolicy.validationSentence(
                snapshot.checkedText,
                alternativeCandidate: candidate,
                alternativeReplacement: replacement,
                concreteCandidates: concreteCandidates
            ).map { (replacement: replacement, validation: $0) }
        }
        let finish: ([String]) -> Void = { [weak self] cleanReplacements in
            self?.finishAlternativeValidation(
                candidate,
                cleanReplacements: cleanReplacements,
                concreteCandidates: concreteCandidates,
                detectedIssues: detectedIssues,
                snapshot: snapshot,
                token: token,
                documentTag: documentTag,
                repairLocale: repairLocale,
                forcesReview: forcesReview,
                findings: findings
            )
        }
        guard !validations.isEmpty else {
            finish([])
            return
        }
        let answers = EditorFlowParallelAnswers<Bool>(count: validations.count)
        for (index, item) in validations.enumerated() {
            let validation = item.validation
            configuration.checkingClient.request(
                validation.text,
                NSRange(location: 0, length: (validation.text as NSString).length),
                EditorFlowCheckingTypes.validation,
                documentTag
            ) { [weak self] results, orthography in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isCurrent(snapshot, token: token) else { return }
                    let isClean = EditorFlowRepairPolicy.checkingValidationIsClean(
                        results,
                        orthography: orthography,
                        options: snapshot.options,
                        requiredSpellingRange: validation.replacementRange,
                        checkedUTF16Length: (validation.text as NSString).length
                    )
                    guard let all = answers.record(isClean, at: index) else { return }
                    var cleanReplacements: [String] = []
                    for (isClean, item) in zip(all, validations)
                    where isClean && !cleanReplacements.contains(item.replacement) {
                        cleanReplacements.append(item.replacement)
                    }
                    finish(cleanReplacements)
                }
            }
        }
    }

    private func finishAlternativeValidation(
        _ candidate: EditorFlowAlternativeCandidate,
        cleanReplacements: [String],
        concreteCandidates: [EditorFlowCorrectionCandidate],
        detectedIssues: [EditorFlowDetectedIssue],
        snapshot: EditorFlowCheckSnapshot,
        token: Int,
        documentTag: Int,
        repairLocale: Locale,
        forcesReview: Bool,
        findings: EditorFlowAppleFindings
    ) {
        guard isCurrent(snapshot, token: token) else {
            attemptEnded(.sentenceRepair, .stale, token: token)
            return
        }
        checkTask?.cancel()
        checkTask = nil
        let (resolvedCandidates, reviewAlternatives) = EditorFlowRepairPolicy.resolvedAlternativeCandidates(
            candidate,
            cleanReplacements: cleanReplacements,
            concreteCandidates: concreteCandidates,
            checkedRange: snapshot.checkedRange
        )
        if !presentCandidates(
            resolvedCandidates,
            detectedIssues: detectedIssues,
            snapshot: snapshot,
            token: token,
            documentTag: documentTag,
            repairLocale: repairLocale,
            findings: findings,
            reviewAlternatives: reviewAlternatives,
            forcesReview: forcesReview,
            unsureRanges: [candidate.range]
        ) {
            finishAppleCandidatesUnresolved(
                resolvedCandidates,
                snapshot: snapshot,
                token: token,
                documentTag: documentTag,
                repairLocale: repairLocale,
                findings: findings
            )
        }
    }

    /// Leaves the sentence to the system if Apple's checker has not answered in time.
    private func armCheckingDeadline(
        snapshot: EditorFlowCheckSnapshot,
        token: Int,
        recordsModelFailureCooldown: Bool = false
    ) {
        checkTask?.cancel()
        let timeout = configuration.checkingTimeoutNanoseconds
        checkTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: timeout)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            guard let self, self.isCurrent(snapshot, token: token) else { return }
            if recordsModelFailureCooldown {
                self.sentenceRepairCooldown.start(for: snapshot.checkedText)
            }
            self.requestToken &+= 1
            self.checkTask = nil
            self.repairTask?.cancel()
            self.repairTask = nil
            self.pendingProtectedRangesRetry = nil
            self.gate = .nativeFallback
            self.cancelProseCompletion()
            self.attemptEndedAfterRefresh(.sentenceRepair, .checkerTimedOut)
        }
    }

    private func finishSentenceRepairClear(
        requestsAutocomplete: Bool,
        reason: EditorFlowTerminalReason = .clean
    ) {
        sentenceRepairCooldown.end()
        gate = .clear
        attemptEnded(.sentenceRepair, reason)
        if pendingProseRemainder != nil {
            if presentPendingProseRemainderIfReady() {
                readyProseCompletion = nil
                return
            }
            pendingProseRemainder = nil
        }
        host?.flowAvailabilityDidChange()
        // A completion the model gave while it repaired the sentence shows now; one it is still
        // writing shows when it arrives.
        if presentReadyProseCompletion() || proseCompletionTask != nil { return }
        if requestsAutocomplete {
            scheduleProseCompletion()
        }
    }

    /// Leaves the sentence to the system: its own marks stay, and nothing is completed until the
    /// sentence changes.
    func finishSentenceRepairUnresolved(reason: EditorFlowTerminalReason = .unresolvedAppleResult) {
        gate = .nativeFallback
        cancelProseCompletion()
        attemptEndedAfterRefresh(.sentenceRepair, reason)
    }

    private func finishSentenceRepairBlocked(reason: EditorFlowTerminalReason = .unresolvedAppleResult) {
        gate = .blocked
        cancelProseCompletion()
        attemptEnded(.sentenceRepair, reason)
        host?.flowAvailabilityDidChange()
    }

    /// Ends a sentence check that shows nothing, as `EditorFlowRepairPolicy` decided.
    private func finish(_ end: EditorFlowRepairEnd, snapshot: EditorFlowCheckSnapshot) {
        switch end {
        case let .clear(reason):
            finishSentenceRepairClear(
                requestsAutocomplete: snapshot.requestsAutocompleteAfterClear,
                reason: reason
            )
        case let .unresolved(reason):
            finishSentenceRepairUnresolved(reason: reason)
        case .blocked:
            finishSentenceRepairBlocked()
        }
    }

    // MARK: - The on-device model's repairs

    /// Asks the on-device model to repair the sentence, with what Apple's checker found in it
    /// (`findings`) as hints. `appleReview` is Apple's own fix for review: when the model chose
    /// among its alternatives, that review shows with the model's choice first. Nothing shows when
    /// the model keeps the sentence as it is. `fallback`, the part of Apple's fix it is sure of,
    /// shows when the model gives nothing usable or does not answer within
    /// `modelChoiceTimeoutNanoseconds`: an answer the model could not give is no reason to trust
    /// Apple's guesses ("boss" for "jboss") more than it would.
    private func attemptModelRepair(
        appleFoundIssues: Bool,
        snapshot: EditorFlowCheckSnapshot,
        token: Int,
        documentTag: Int,
        locale: Locale,
        findings: EditorFlowAppleFindings = .none,
        fallback: EditorFlowSuggestion? = nil,
        appleReview: EditorFlowSuggestion? = nil,
        choosesAmongAppleFixes: Bool = false
    ) {
        let choosesAmongAppleFixes = choosesAmongAppleFixes || fallback != nil || appleReview != nil
        guard !sentenceRepairCooldown.applies(to: snapshot.checkedText) else {
            finishWithoutModelRepair(
                EditorFlowModelFailure(.retryCoolingDown),
                appleFoundIssues: appleFoundIssues,
                snapshot: snapshot,
                token: token,
                fallback: fallback
            )
            return
        }
        guard snapshot.offersSentenceBatch,
              host?.flowOptions.onDeviceProseCompletions == true,
              isCurrent(snapshot, token: token),
              currentProtectedRanges != nil,
              let request = FlowSentenceRepairRequest(
                sentence: snapshot.checkedText,
                locale: locale,
                hints: findings.hints(in: snapshot.checkedText)
              )
        else {
            finishWithoutModelRepair(
                EditorFlowModelFailure(.unresolvedAppleResult),
                appleFoundIssues: appleFoundIssues,
                snapshot: snapshot,
                token: token,
                fallback: fallback
            )
            return
        }
        guard configuration.sentenceRepairService.isAvailable(for: locale) else {
            finishWithoutModelRepair(
                EditorFlowModelFailure(.modelUnavailable),
                appleFoundIssues: appleFoundIssues,
                snapshot: snapshot,
                token: token,
                fallback: fallback
            )
            return
        }

        gate = .blocked
        cancelProseCompletion()
        repairTask?.cancel()
        let service = configuration.sentenceRepairService
        // The model is asked only once the writer has paused, not between two keys. When it
        // chooses among Apple's fixes, Apple's checker has already found something to fix, so it is
        // asked at once, and Flow gives up on it sooner.
        let pause = choosesAmongAppleFixes ? 0 : sentenceRepairPauseNanoseconds
        let choiceTimeout = choosesAmongAppleFixes ? configuration.modelChoiceTimeoutNanoseconds : nil
        let language = locale.language.languageCode?.identifier
        repairTask = Task { @MainActor [weak self] in
            if pause > 0 {
                do {
                    try await Task.sleep(nanoseconds: pause)
                } catch {
                    return
                }
            }
            guard !Task.isCancelled else { return }
            let outcome: FlowModelOutcome
            if let choiceTimeout {
                outcome = await withTaskGroup(of: FlowModelOutcome.self) { group in
                    group.addTask { await service.repair(for: request) }
                    group.addTask {
                        try? await Task.sleep(nanoseconds: choiceTimeout)
                        return .timedOut
                    }
                    let first = await group.next() ?? .timedOut
                    group.cancelAll()
                    return first
                }
            } else {
                outcome = await service.repair(for: request)
            }
            guard !Task.isCancelled else { return }
            self?.receiveModelRepair(
                outcome,
                appleFoundIssues: appleFoundIssues,
                snapshot: snapshot,
                token: token,
                documentTag: documentTag,
                findings: findings,
                language: language,
                fallback: fallback,
                appleReview: appleReview
            )
        }
        // Apple found the sentence clean, so the completion after it need not wait for the
        // model's repair: it is asked for alongside, and shown if the repair leaves the sentence
        // as it is.
        if !appleFoundIssues, snapshot.requestsAutocompleteAfterClear {
            scheduleProseCompletion(aheadOfRepair: true)
        }
        host?.flowAvailabilityDidChange()
    }

    private func receiveModelRepair(
        _ outcome: FlowModelOutcome,
        appleFoundIssues: Bool,
        snapshot: EditorFlowCheckSnapshot,
        token: Int,
        documentTag: Int,
        findings: EditorFlowAppleFindings,
        language: String?,
        fallback: EditorFlowSuggestion?,
        appleReview: EditorFlowSuggestion?
    ) {
        guard isCurrent(snapshot, token: token) else {
            attemptEnded(.sentenceRepair, .stale, token: token)
            return
        }
        repairTask = nil
        let candidateSentence: String
        let validatedEdits: [EditorFlowCorrectionEdit]
        switch EditorFlowRepairPolicy.modelRepairAnswer(
            outcome,
            snapshot: snapshot,
            findings: findings,
            language: language
        ) {
        case let .failure(failure):
            finishWithoutModelRepair(
                failure,
                appleFoundIssues: appleFoundIssues,
                snapshot: snapshot,
                token: token,
                fallback: fallback
            )
            return
        case .unchanged:
            // The model read the sentence and kept it: Apple's doubtful fix does not show either,
            // and a word Apple flagged keeps the system's underline. Measured on real writing,
            // showing Apple's fix here was wrong more often than right ("freezer" for "freezed").
            sentenceRepairCooldown.end()
            finish(
                EditorFlowRepairPolicy.end(forUnchangedSentenceAfterAppleFoundIssues: appleFoundIssues),
                snapshot: snapshot
            )
            return
        case let .candidate(sentence, edits):
            candidateSentence = sentence
            validatedEdits = edits
        }
        // No word the model wrote may be flagged by Apple's checker before anyone sees it.
        armCheckingDeadline(snapshot: snapshot, token: token, recordsModelFailureCooldown: true)
        configuration.checkingClient.request(
            candidateSentence,
            NSRange(location: 0, length: (candidateSentence as NSString).length),
            EditorFlowCheckingTypes.validation,
            documentTag
        ) { [weak self] results, orthography in
            DispatchQueue.main.async { [weak self] in
                self?.finishModelRepairValidation(
                    candidateSentence: candidateSentence,
                    validatedEdits: validatedEdits,
                    appleFoundIssues: appleFoundIssues,
                    results: results,
                    orthography: orthography,
                    snapshot: snapshot,
                    token: token,
                    fallback: fallback,
                    appleReview: appleReview
                )
            }
        }
    }

    private func finishModelRepairValidation(
        candidateSentence: String,
        validatedEdits: [EditorFlowCorrectionEdit],
        appleFoundIssues: Bool,
        results: [NSTextCheckingResult],
        orthography: NSOrthography?,
        snapshot: EditorFlowCheckSnapshot,
        token: Int,
        fallback: EditorFlowSuggestion?,
        appleReview: EditorFlowSuggestion?
    ) {
        guard isCurrent(snapshot, token: token) else {
            attemptEnded(.sentenceRepair, .stale, token: token)
            return
        }
        checkTask?.cancel()
        checkTask = nil
        guard host != nil, let protectedRanges = currentProtectedRanges else {
            finishWithoutModelRepair(
                EditorFlowModelFailure(.validationRejected, startsCooldown: true),
                appleFoundIssues: appleFoundIssues,
                snapshot: snapshot,
                token: token,
                fallback: fallback
            )
            return
        }
        var suggestion: EditorFlowSuggestion
        switch EditorFlowRepairPolicy.modelSuggestion(
            sentence: candidateSentence,
            edits: validatedEdits,
            checkResults: results,
            orthography: orthography,
            appleFoundIssues: appleFoundIssues,
            snapshot: snapshot,
            protectedRanges: protectedRanges,
            suppression: suppression
        ) {
        case let .rejected(end, startsCooldown):
            if startsCooldown {
                sentenceRepairCooldown.start(for: snapshot.checkedText)
            }
            if let fallback {
                presentFallback(fallback, snapshot: snapshot, token: token)
                return
            }
            finish(end, snapshot: snapshot)
            return
        case let .review(value):
            suggestion = value
        }
        var reason = EditorFlowTerminalReason.visibleAIReviewOnlyRepair
        if let appleReview,
           let merged = EditorFlowRepairPolicy.preferringModelChoice(suggestion.edits, in: appleReview) {
            // The model chose among Apple's own fixes: Apple's review, the model's choice first.
            suggestion = merged
            reason = .visibleDeterministicRepair
        }
        _ = presentRepairOncePaused(
            suggestion,
            snapshot: snapshot,
            token: token,
            reason: reason,
            unresolvedReason: .stale,
            willPresent: { [weak self] in
                self?.sentenceRepairCooldown.end()
            }
        )
    }

    /// Shows Apple's own fix for review, after the model gave nothing better.
    private func presentFallback(_ fallback: EditorFlowSuggestion, snapshot: EditorFlowCheckSnapshot, token: Int) {
        guard let host,
              isCurrent(snapshot, token: token),
              fallback.matches(
                documentID: snapshot.documentID,
                revision: snapshot.revision,
                text: host.flowText,
                selectedRange: snapshot.selectedRange
              )
        else {
            attemptEnded(.sentenceRepair, .stale, token: token)
            return
        }
        _ = presentRepairOncePaused(
            fallback,
            snapshot: snapshot,
            token: token,
            reason: .visibleDeterministicRepair,
            unresolvedReason: .unresolvedAppleResult
        )
    }

    private func finishWithoutModelRepair(
        _ failure: EditorFlowModelFailure,
        appleFoundIssues: Bool,
        snapshot: EditorFlowCheckSnapshot,
        token: Int,
        fallback: EditorFlowSuggestion? = nil
    ) {
        let outcome = EditorFlowRepairPolicy.end(withoutModelRepair: failure, appleFoundIssues: appleFoundIssues)
        if outcome.startsCooldown {
            sentenceRepairCooldown.start(for: snapshot.checkedText)
        }
        if let fallback {
            presentFallback(fallback, snapshot: snapshot, token: token)
            return
        }
        finish(outcome.end, snapshot: snapshot)
    }

    // MARK: - On-device completions

    private var onDeviceProseCompletionIsAvailable: Bool {
        guard let options = host?.flowOptions else { return false }
        return options.inlinePredictions
            && options.onDeviceProseCompletions
            && configuration.proseCompletionService.isAvailable(for: .current)
    }

    private var repairIsRunning: Bool {
        repairTask != nil
    }

    /// The note's name, the title a completion reads when the note has no `#` heading.
    private var completionDocumentName: String? {
        host?.flowDocumentID.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
    }

    /// Whether the service already holds the model's answer for the text before the caret.
    private func hasCachedCompletion(in host: EditorFlowPipelineHost, at selection: NSRange) -> Bool {
        guard let protectedRanges = currentProtectedRanges,
              let context = EditorFlowProseContextPlanner.context(
                in: host.flowText,
                selectedRange: selection,
                protectedRanges: protectedRanges,
                documentName: completionDocumentName
              ),
              let request = FlowProseCompletionRequest(context: context.text, document: context.document, locale: .current)
        else { return false }
        return configuration.proseCompletionService.cachedCompletion(for: request) != nil
    }

    /// Asks the on-device model for a completion after `delayNanoseconds` (by default what is left
    /// of the typing cadence's pause), once the protected ranges are known; `reusingToken` resumes
    /// a request that waited for them. `aheadOfRepair` asks while the model still repairs the
    /// sentence before the caret: the completion waits for that repair and shows only if it leaves
    /// the sentence as it is. A completion the model already gave for the same text, or for the
    /// text before what the user typed of it, comes from the service's cache without asking again
    /// and without the pause. False when nothing was asked.
    @discardableResult
    func scheduleProseCompletion(
        delayNanoseconds: UInt64? = nil,
        reusingToken: Int? = nil,
        aheadOfRepair: Bool = false
    ) -> Bool {
        let runsAheadOfRepair = aheadOfRepair
            || reusingToken != nil && reusingToken == proseAheadOfRepairToken
        guard onDeviceProseCompletionIsAvailable,
              !proseCompletionCooldown.applies(),
              gate.allowsAutocomplete || runsAheadOfRepair && gate == .blocked && repairIsRunning,
              let host,
              host.flowHold.isEmpty,
              let selection = host.flowSelection,
              EditorFlowProseContextPlanner.context(
                in: host.flowText,
                selectedRange: selection,
                protectedRanges: []
              ) != nil
        else { return false }

        let token: Int
        if let reusingToken {
            guard reusingToken == proseRequestToken else { return false }
            token = reusingToken
        } else {
            proseRequestToken &+= 1
            token = proseRequestToken
        }
        // An answer already known for this text needs no pause: the model is not asked.
        let delay = delayNanoseconds
            ?? (hasCachedCompletion(in: host, at: selection) ? 0 : proseCompletionPauseNanoseconds)
        proseAheadOfRepairToken = runsAheadOfRepair ? token : nil
        chainsNextCompletion = false
        proseCompletionTask?.cancel()
        pendingProseCompletionRetry = nil
        proseCompletionTask = Task { @MainActor [weak self] in
            if delay > 0 {
                do {
                    try await Task.sleep(nanoseconds: delay)
                } catch {
                    return
                }
            }
            guard !Task.isCancelled else { return }
            self?.host?.flowAttemptDidStart(.autocomplete, token: token)
            if self?.currentProtectedRanges == nil {
                self?.deferProseCompletionUntilProtectedRanges(token: token)
                return
            }
            guard let self else { return }
            let prepared: PreparedProseCompletion
            switch self.prepareProseCompletion(token: token) {
            case let .prepared(value):
                prepared = value
            case let .terminal(reason):
                self.finishProseCompletionAttempt(token: token, reason: reason)
                return
            }
            // The completion that would follow the one on screen may already be on its way:
            // wait for it rather than ask again. Any other request the model is writing gives way.
            if let prefetch = self.prefetchTask {
                if self.prefetchRequest == prepared.request {
                    await prefetch.value
                    guard !Task.isCancelled else { return }
                } else {
                    prefetch.cancel()
                }
                if self.prefetchTask == prefetch {
                    self.prefetchTask = nil
                    self.prefetchRequest = nil
                }
            }
            let service = prepared.service
            switch service.cachedCompletion(for: prepared.request) {
            case let .completion(continuation, continuesTypedText):
                self.receiveProseCompletion(
                    .success(continuation),
                    continuesTypedText: continuesTypedText,
                    snapshot: prepared.snapshot,
                    token: token
                )
                return
            case .nothing:
                self.receiveProseCompletion(
                    .validationRejected,
                    continuesTypedText: false,
                    snapshot: prepared.snapshot,
                    token: token
                )
                return
            case nil:
                break
            }
            let outcome = await service.completion(for: prepared.request)
            guard !Task.isCancelled else { return }
            self.receiveProseCompletion(
                outcome,
                continuesTypedText: false,
                snapshot: prepared.snapshot,
                token: token
            )
        }
        host.flowAvailabilityDidChange()
        return true
    }

    private func deferProseCompletionUntilProtectedRanges(token: Int) {
        guard token == proseRequestToken else { return }
        let retryNanoseconds = EditorFlowTiming.protectedRangesRetryNanoseconds
        pendingProseCompletionRetry = PendingProseCompletionRetry(
            token: token,
            expiresAt: Date().addingTimeInterval(Double(retryNanoseconds) / 1_000_000_000)
        )
        proseCompletionTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: retryNanoseconds)
            } catch {
                return
            }
            guard let self,
                  token == self.proseRequestToken,
                  self.pendingProseCompletionRetry?.token == token
            else { return }
            self.pendingProseCompletionRetry = nil
            self.proseCompletionTask = nil
            self.attemptEndedAfterRefresh(.autocomplete, .protected)
        }
        host?.flowAvailabilityDidChange()
    }

    private func resumePendingProseCompletionIfReady() {
        guard let retry = pendingProseCompletionRetry else { return }
        pendingProseCompletionRetry = nil
        guard retry.token == proseRequestToken else { return }
        guard retry.expiresAt >= Date() else {
            proseCompletionTask?.cancel()
            proseCompletionTask = nil
            attemptEndedAfterRefresh(.autocomplete, .protected, token: retry.token)
            return
        }
        guard scheduleProseCompletion(delayNanoseconds: 0, reusingToken: retry.token) else {
            // Nothing asked the model again (it went away, a cooldown or a hold began), so the
            // attempt that waited for the ranges ends here instead of staying open.
            proseCompletionTask?.cancel()
            proseCompletionTask = nil
            attemptEndedAfterRefresh(.autocomplete, .stale, token: retry.token)
            return
        }
    }

    private func prepareProseCompletion(token: Int) -> ProseCompletionPreparation {
        guard token == proseRequestToken else { return .terminal(.stale) }
        guard onDeviceProseCompletionIsAvailable else { return .terminal(.modelUnavailable) }
        guard !proseCompletionCooldown.applies() else { return .terminal(.modelFailed) }
        guard let host else { return .terminal(.stale) }
        let hold = host.flowHold
        guard hold.isDisjoint(with: [.suspended, .paused, .completionsDeferred]) else {
            return .terminal(.userCancelled)
        }
        let aheadOfRepair = proseAheadOfRepairToken == token && gate == .blocked && repairIsRunning
        guard gate.allowsAutocomplete || aheadOfRepair else { return .terminal(.unresolvedAppleResult) }
        guard let documentID = host.flowDocumentID,
              let mode = host.flowSourceMode,
              let selectedRange = host.flowSelection
        else { return .terminal(.stale) }
        guard !hold.contains(.unfocused) else { return .terminal(.focusLost) }
        guard hold.isDisjoint(with: [.repairShown, .composing]) else { return .terminal(.stale) }
        guard let protectedRanges = currentProtectedRanges else { return .terminal(.protected) }
        let text = host.flowText
        guard let context = EditorFlowProseContextPlanner.context(
            in: text,
            selectedRange: selectedRange,
            protectedRanges: protectedRanges,
            documentName: completionDocumentName
        ) else {
            let caret = selectedRange.location
            let probe = caret > 0 ? NSRange(location: caret - 1, length: 1) : nil
            return .terminal(probe.map { candidate in
                protectedRanges.contains {
                    NSIntersectionRange($0, candidate).length > 0
                }
            } == true ? .protected : .validationRejected)
        }
        guard let request = FlowProseCompletionRequest(
            context: context.text,
            document: context.document,
            locale: .current
        ) else {
            return .terminal(.validationRejected)
        }
        return .prepared(PreparedProseCompletion(
            snapshot: ProseCompletionSnapshot(
                documentID: documentID,
                revision: host.flowRevision,
                sourceUTF16Length: (text as NSString).length,
                selectedRange: selectedRange,
                context: context,
                mode: mode,
                options: host.flowOptions
            ),
            request: request,
            service: configuration.proseCompletionService
        ))
    }

    private func receiveProseCompletion(
        _ outcome: FlowModelOutcome,
        continuesTypedText: Bool,
        snapshot: ProseCompletionSnapshot,
        token: Int
    ) {
        guard token == proseRequestToken else {
            attemptEnded(.autocomplete, .stale, token: token)
            return
        }
        proseCompletionTask = nil
        if proseAheadOfRepairToken == token,
           gate == .blocked,
           repairIsRunning,
           isCurrent(snapshot, aheadOfRepair: true) {
            // The repair of the sentence before the caret decides whether this shows.
            readyProseCompletion = ReadyProseCompletion(
                outcome: outcome,
                continuesTypedText: continuesTypedText,
                snapshot: snapshot,
                token: token
            )
            host?.flowAvailabilityDidChange()
            return
        }
        proseAheadOfRepairToken = nil
        guard isCurrent(snapshot) else {
            attemptEnded(.autocomplete, .stale, token: token)
            host?.flowAvailabilityDidChange()
            return
        }
        if let failure = EditorFlowModelFailure(outcome) {
            // An answer Flow cannot show says nothing about the model, and the service remembers
            // it for this text: only the model failing or running out of time keeps completions
            // off for a while.
            if failure.startsCooldown, outcome != .validationRejected {
                proseCompletionCooldown.start()
            }
            attemptEndedAfterRefresh(.autocomplete, failure.reason)
            return
        }
        guard case let .success(continuation) = outcome,
              let host,
              let visibleContinuation = host.flowVisibleCompletion(
                continuation,
                at: snapshot.selectedRange.location
              ),
              EditorFlowRepairPolicy.insertionRemainsOutsideProtectedSyntax(
                in: host.flowText as NSString,
                insertionLocation: snapshot.selectedRange.location,
                replacement: visibleContinuation,
                mode: snapshot.mode
              )
        else {
            attemptEndedAfterRefresh(.autocomplete, .validationRejected)
            return
        }
        proseCompletionCooldown.end()
        let suggestion = EditorFlowProseSuggestion(
            documentID: snapshot.documentID,
            revision: snapshot.revision,
            sourceUTF16Length: snapshot.sourceUTF16Length,
            selectedRange: snapshot.selectedRange,
            continuation: visibleContinuation,
            continuesTypedText: continuesTypedText
        )
        host.flowPresentCompletion(suggestion, alreadyShown: false)
        attemptEnded(.autocomplete, .visibleAutocomplete)
        host.flowAvailabilityDidChange()
        prefetchFollowingCompletion(after: snapshot, shown: suggestion)
    }

    /// Shows the completion the model gave while it repaired the sentence before the caret, now
    /// that the repair left that sentence as it is. False when there was none.
    private func presentReadyProseCompletion() -> Bool {
        guard let ready = readyProseCompletion else { return false }
        readyProseCompletion = nil
        proseAheadOfRepairToken = nil
        receiveProseCompletion(
            ready.outcome,
            continuesTypedText: ready.continuesTypedText,
            snapshot: ready.snapshot,
            token: ready.token
        )
        return true
    }

    /// Asks, while the user reads a completion, for the one that would follow it once taken, so
    /// taking it whole (or typing it out) shows the next at once. The answer only fills the
    /// service's cache; a request the user's own pause makes goes first.
    private func prefetchFollowingCompletion(
        after snapshot: ProseCompletionSnapshot,
        shown suggestion: EditorFlowProseSuggestion
    ) {
        let taken = suggestion.continuesTypedText
            ? suggestion.continuation
            : FlowProseCompletionSanitizer.insertionReadyContinuation(
                suggestion.continuation,
                after: snapshot.context.text
            ) ?? suggestion.continuation
        let service = configuration.proseCompletionService
        guard let request = FlowProseCompletionRequest(
                context: snapshot.context.text + taken,
                document: snapshot.context.document,
                locale: .current
              ),
              request != prefetchRequest,
              service.cachedCompletion(for: request) == nil
        else { return }
        prefetchTask?.cancel()
        prefetchRequest = request
        prefetchTask = Task {
            _ = await service.completion(for: request)
        }
    }

    private func finishProseCompletionAttempt(token: Int, reason: EditorFlowTerminalReason) {
        guard token == proseRequestToken else { return }
        proseCompletionTask = nil
        attemptEndedAfterRefresh(.autocomplete, reason)
    }

    /// Whether a completion asked for `snapshot` still fits the editor; `aheadOfRepair` also
    /// accepts the gate the model's repair of the sentence before the caret holds closed.
    private func isCurrent(_ snapshot: ProseCompletionSnapshot, aheadOfRepair: Bool = false) -> Bool {
        guard gate.allowsAutocomplete || aheadOfRepair && gate == .blocked,
              let host,
              host.flowHold.isEmpty,
              host.flowDocumentID == snapshot.documentID,
              host.flowRevision == snapshot.revision,
              host.flowSourceMode == snapshot.mode,
              host.flowOptions == snapshot.options,
              let selection = host.flowSelection,
              selection == snapshot.selectedRange,
              let protectedRanges = currentProtectedRanges
        else { return false }
        let text = host.flowText
        return (text as NSString).length == snapshot.sourceUTF16Length
            && EditorFlowProseContextPlanner.context(
                in: text,
                selectedRange: selection,
                protectedRanges: protectedRanges,
                documentName: completionDocumentName
            ) == snapshot.context
    }

    /// Shows the rest of a completion whose next word was just taken. It stays on screen at once,
    /// as when the user types the word: the sentence is not checked again while the rest shows.
    /// When it cannot be shown now, it waits for the check the edit started.
    func showProseRemainder(_ remainder: EditorFlowPendingProseRemainder) {
        pendingProseRemainder = remainder
        let previousGate = gate
        gate = .clear
        if presentPendingProseRemainderIfReady() {
            cancelChecks()
        } else {
            gate = previousGate
        }
    }

    @discardableResult
    private func presentPendingProseRemainderIfReady() -> Bool {
        guard gate.allowsAutocomplete,
              let pending = pendingProseRemainder,
              let host,
              host.flowHold.isEmpty,
              host.flowDocumentID == pending.documentID,
              host.flowRevision == pending.revision,
              let selection = host.flowSelection,
              selection == pending.selectedRange,
              let mode = host.flowSourceMode,
              let protectedRanges = currentProtectedRanges
        else { return false }
        let text = host.flowText as NSString
        guard text.length == pending.sourceUTF16Length,
              EditorFlowRepairPolicy.caretIsOutsideProtectedRanges(
                protectedRanges,
                selection: selection,
                sourceUTF16Length: text.length
              ),
              EditorFlowRepairPolicy.insertionRemainsOutsideProtectedSyntax(
                in: text,
                insertionLocation: pending.selectedRange.location,
                replacement: pending.continuation,
                mode: mode
              ),
              host.flowVisibleCompletion(
                pending.continuation,
                at: pending.selectedRange.location
              ) == pending.continuation
        else { return false }
        pendingProseRemainder = nil
        host.flowPresentCompletion(
            EditorFlowProseSuggestion(
                documentID: pending.documentID,
                revision: pending.revision,
                sourceUTF16Length: pending.sourceUTF16Length,
                selectedRange: pending.selectedRange,
                continuation: pending.continuation
            ),
            alreadyShown: pending.wasShown
        )
        host.flowAvailabilityDidChange()
        return true
    }

    // MARK: - Protected Markdown

    /// The protected ranges of the text the editor shows now, or nil until a scan of it is in.
    var currentProtectedRanges: [NSRange]? {
        guard let snapshot = protectedRangesSnapshot,
              let stamp = host?.flowTextStamp,
              snapshot.stamp == stamp
        else { return nil }
        return snapshot.ranges
    }

    /// Takes ranges the editor rebased past its own insertion, so what stays on screen can be
    /// taken before the next scan.
    func adoptProtectedRanges(_ ranges: [NSRange]) {
        protectedRangesSnapshot = host?.flowTextStamp.map {
            ProtectedRangesSnapshot(stamp: $0, ranges: ranges)
        }
    }

    /// Forgets the ranges and any scan in flight; the scan, if running, finds nothing to do.
    func invalidateProtectedRanges() {
        protectedRangesGeneration &+= 1
        protectedRangesSnapshot = nil
    }

    /// Stops scanning for good, as the editor goes away, and drops the completion asked for ahead.
    func stopProtectedRangeScan() {
        protectedRangesTask?.cancel()
        protectedRangesTask = nil
        protectedRangesSnapshot = nil
        prefetchTask?.cancel()
        prefetchTask = nil
        prefetchRequest = nil
    }

    private var canScanProtectedRanges: Bool {
        guard let host else { return false }
        return !host.flowHold.contains(.suspended) && host.flowTextStamp != nil
    }

    /// Rescans the protected Markdown after the pause. `scans` false only forgets the ranges
    /// (Preview reads none with every part of the writing assistance off).
    func scheduleProtectedRangesRefresh(delayNanoseconds: UInt64? = nil, scans: Bool = true) {
        protectedRangesGeneration &+= 1
        protectedRangesDelayNanoseconds = delayNanoseconds ?? configuration.protectedRangesDelayNanoseconds
        protectedRangesSnapshot = nil
        host?.flowAvailabilityDidChange()
        guard scans, protectedRangesTask == nil, canScanProtectedRanges else { return }

        let provider = configuration.protectedRangeProvider
        protectedRangesTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.canScanProtectedRanges else {
                    self?.protectedRangesTask = nil
                    return
                }
                let generation = self.protectedRangesGeneration
                let delay = self.protectedRangesDelayNanoseconds
                if delay > 0 {
                    do {
                        try await Task.sleep(nanoseconds: delay)
                    } catch {
                        self.protectedRangesTask = nil
                        return
                    }
                }
                guard !Task.isCancelled else {
                    self.protectedRangesTask = nil
                    return
                }
                guard generation == self.protectedRangesGeneration else { continue }
                guard let host = self.host,
                      !host.flowHold.contains(.suspended),
                      let stamp = host.flowTextStamp
                else {
                    self.protectedRangesTask = nil
                    return
                }
                let text = host.flowText
                let mode = stamp.mode
                let worker = Task.detached(priority: .utility) {
                    provider(text, mode)
                }
                let ranges = await withTaskCancellationHandler {
                    await worker.value
                } onCancel: {
                    worker.cancel()
                }
                guard !Task.isCancelled else {
                    self.protectedRangesTask = nil
                    return
                }
                guard generation == self.protectedRangesGeneration,
                      self.host?.flowTextStamp == stamp
                else { continue }
                self.protectedRangesSnapshot = ProtectedRangesSnapshot(stamp: stamp, ranges: ranges)
                self.protectedRangesTask = nil
                self.host?.flowDidScanProtectedRanges(ranges)
                if let retry = self.pendingProtectedRangesRetry,
                   retry.snapshot.revision == stamp.revision,
                   self.isCurrent(retry.snapshot, token: retry.token) {
                    self.pendingProtectedRangesRetry = nil
                    self.receiveResults(
                        retry.results,
                        orthography: retry.orthography,
                        snapshot: retry.snapshot,
                        token: retry.token,
                        documentTag: retry.documentTag
                    )
                } else if self.gate.allowsAutocomplete {
                    self.resumePendingProseCompletionIfReady()
                }
                return
            }
            self?.protectedRangesTask = nil
        }
    }

    // MARK: - Recording

    private func attemptEnded(
        _ owner: EditorFlowDiagnosticOwner,
        _ reason: EditorFlowTerminalReason,
        token: Int? = nil
    ) {
        host?.flowAttemptDidEnd(owner, reason: reason, token: token, refreshingAvailability: false)
    }

    private func attemptEndedAfterRefresh(
        _ owner: EditorFlowDiagnosticOwner,
        _ reason: EditorFlowTerminalReason,
        token: Int? = nil
    ) {
        host?.flowAttemptDidEnd(owner, reason: reason, token: token, refreshingAvailability: true)
    }
}

/// Answers to requests sent to Apple's checker together, gathered in the order they were sent.
@MainActor
/// One of Apple's two answers for a misspelled word.
private enum EditorFlowSpellingAnswer {
    case guesses([NSTextCheckingResult])
    case suggestions(EditorFlowSpellingSuggestions)
}

private final class EditorFlowParallelAnswers<Value> {
    private var values: [Value?]
    private var answered: [Bool]
    private var remaining: Int

    init(count: Int) {
        values = Array(repeating: nil, count: count)
        answered = Array(repeating: false, count: count)
        remaining = count
    }

    /// Records the answer to request `index`; returns every answer, in order, once the last is in.
    func record(_ value: Value, at index: Int) -> [Value]? {
        guard values.indices.contains(index), !answered[index] else { return nil }
        answered[index] = true
        values[index] = value
        remaining -= 1
        guard remaining == 0 else { return nil }
        return values.map { $0! }
    }
}
