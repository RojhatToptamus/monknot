import AppKit
import MonknotCore
import SwiftUI
import XCTest
@testable import MonknotApp

/// Short enough to keep the corpus fast, but long enough to coalesce character typing.
private let testFlowCheckDelayNanoseconds: UInt64 = 20_000_000

@MainActor
class FlowEditorTestCase: XCTestCase {

    func assertGrammarOnlyAlternativeRejectsValidationResult(
        _ validationResult: @escaping (String, NSRange) -> NSTextCheckingResult,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let source = "thse lanterns is ready"
        let completedSource = source + "."
        let box = EditorTextBox(source)
        var requestedTexts: [String] = []
        let coordinator = makeCoordinator(
            box,
            flowCheckingClient: EditorFlowCheckingClient { checkedText, _, _, _, completion in
                requestedTexts.append(checkedText)
                let checkedSource = checkedText as NSString
                let unrelatedSpelling = NSTextCheckingResult.correctionCheckingResult(
                    range: checkedSource.range(of: "thse"),
                    replacementString: "these"
                )
                if checkedText == completedSource {
                    completion([
                        unrelatedSpelling,
                        self.grammarResult(
                            in: checkedText,
                            target: "is",
                            corrections: ["are", "were"]
                        ),
                    ], self.englishOrthography())
                } else if checkedText.contains(" are ") {
                    let targetRange = checkedSource.range(of: "are")
                    completion([
                        unrelatedSpelling,
                        validationResult(checkedText, targetRange),
                    ], self.englishOrthography())
                } else {
                    completion([unrelatedSpelling], self.englishOrthography())
                }
            }
        )
        let (window, scrollView, textView) = makeHostedTextView(
            coordinator: coordinator,
            text: source
        )
        defer { dismantleHostedTextView(window, scrollView: scrollView, coordinator: coordinator) }
        let options = EditorTextCheckingOptions(
            checksSpelling: false,
            checksGrammar: true,
            inlinePredictions: false
        )
        textView.flowSourceMode = .markdown
        textView.applyTextChecking(options)
        coordinator.configureFlow(mode: .markdown, options: options)
        let rangesReady = await waitUntil { textView.flowWritingToolsReady }
        XCTAssertTrue(rangesReady, file: file, line: line)
        var acceptedSuggestion: EditorFlowSuggestion?
        textView.flowSuggestionAcceptanceHandler = { suggestion in
            acceptedSuggestion = suggestion
            return coordinator.acceptFlowSuggestion(suggestion)
        }

        textView.insertText(".", replacementRange: textView.selectedRange())
        let suggestionReady = await waitUntil {
            textView.flowSuggestion?.correctedSentence == "thse lanterns were ready."
        }
        XCTAssertTrue(suggestionReady, file: file, line: line)
        XCTAssertEqual(
            textView.flowSuggestion?.acceptance,
            .reviewOnly,
            file: file,
            line: line
        )
        await renderFlowSuggestion(in: textView, window: window)
        guard let tabEvent = keyEvent(
            characters: "\t",
            modifiers: [],
            keyCode: 48,
            windowNumber: window.windowNumber
        ) else {
            XCTFail("Could not create Tab event", file: file, line: line)
            return
        }
        textView.keyDown(with: tabEvent)
        let settled = await waitUntil { textView.string == "thse lanterns were ready." }

        XCTAssertTrue(settled, file: file, line: line)
        XCTAssertEqual(Array(requestedTexts.prefix(3)), [
            "thse lanterns is ready.",
            "thse lanterns are ready.",
            "thse lanterns were ready.",
        ], file: file, line: line)
        XCTAssertNil(textView.flowSuggestion, file: file, line: line)
        XCTAssertEqual(acceptedSuggestion?.edits.map(\.originalText), ["is"], file: file, line: line)
        XCTAssertEqual(acceptedSuggestion?.edits.map(\.replacementText), ["were"], file: file, line: line)
        XCTAssertFalse(
            acceptedSuggestion?.exactChangeDescription.contains("thse") == true,
            file: file,
            line: line
        )
    }

    func assertAmbiguousGrammarValidationAbstains(
        cleanReplacements: Set<String>
    ) async {
        let source = "They is ready"
        let box = EditorTextBox(source)
        var requestedTexts: [String] = []
        let coordinator = makeCoordinator(
            box,
            flowCheckingClient: EditorFlowCheckingClient { checkedText, _, _, _, completion in
                requestedTexts.append(checkedText)
                if checkedText == source + "." {
                    completion([
                        self.grammarResult(
                            in: checkedText,
                            target: "is",
                            corrections: ["are", "were"]
                        ),
                    ], self.englishOrthography())
                    return
                }

                let replacement = checkedText.contains(" are ") ? "are" : "were"
                if cleanReplacements.contains(replacement) {
                    completion([], self.englishOrthography())
                } else {
                    completion([
                        self.grammarResult(
                            in: checkedText,
                            target: replacement,
                            corrections: ["is"]
                        ),
                    ], self.englishOrthography())
                }
            }
        )
        let (window, scrollView, textView) = makeHostedTextView(coordinator: coordinator, text: source)
        defer { dismantleHostedTextView(window, scrollView: scrollView, coordinator: coordinator) }
        let options = EditorTextCheckingOptions(
            checksSpelling: false,
            checksGrammar: true,
            inlinePredictions: false
        )
        textView.flowSourceMode = .markdown
        textView.applyTextChecking(options)
        coordinator.configureFlow(mode: .markdown, options: options)
        let rangesReady = await waitUntil { textView.flowWritingToolsReady }
        XCTAssertTrue(rangesReady)

        textView.insertText(".", replacementRange: textView.selectedRange())
        let validationFinished = await waitUntil { requestedTexts.count == 3 }
        XCTAssertTrue(validationFinished)
        try? await Task.sleep(nanoseconds: 80_000_000)

        XCTAssertEqual(requestedTexts, [
            "They is ready.",
            "They are ready.",
            "They were ready.",
        ])
        XCTAssertNil(textView.flowSuggestion)
        XCTAssertEqual(textView.string, "They is ready.")
        XCTAssertEqual(box.value, "They is ready.")
    }

    func grammarResult(
        in text: String,
        target: String,
        corrections: [String]
    ) -> NSTextCheckingResult {
        let source = text as NSString
        let targetRange = source.range(of: target)
        precondition(targetRange.location != NSNotFound)
        return NSTextCheckingResult.grammarCheckingResult(
            range: NSRange(location: 0, length: source.length),
            details: [[
                NSGrammarRange: NSValue(range: targetRange),
                NSGrammarCorrections: corrections,
            ]]
        )
    }

    func englishOrthography() -> NSOrthography {
        NSOrthography(
            dominantScript: "Latn",
            languageMap: ["Latn": ["en"]]
        )
    }

    func prepareWritingTools(
        _ coordinator: MarkdownTextEditor.Coordinator,
        textView: MarkdownNSTextView
    ) async -> Bool {
        textView.flowSourceMode = .markdown
        coordinator.configureFlow(mode: .markdown, options: .defaultValue)
        return await waitUntil { textView.flowWritingToolsReady }
    }

    func prepareProseCompletion(
        _ coordinator: MarkdownTextEditor.Coordinator,
        textView: MarkdownNSTextView,
        checksSpelling: Bool = false,
        inlinePredictions: Bool = true
    ) async -> Bool {
        let options = EditorTextCheckingOptions(
            checksSpelling: checksSpelling,
            checksGrammar: false,
            inlinePredictions: inlinePredictions,
            onDeviceProseCompletions: true
        )
        textView.flowSourceMode = .markdown
        textView.applyTextChecking(options)
        coordinator.configureFlow(mode: .markdown, options: options)
        return await waitUntil { textView.flowWritingToolsReady }
    }

    func makeCoordinator(_ box: EditorTextBox) -> MarkdownTextEditor.Coordinator {
        MarkdownTextEditor.Coordinator(
            text: Binding(
                get: { box.value },
                set: { box.value = $0 }
            ),
            flowSentenceRepairDelayNanoseconds: 0,
            flowFixDelayNanoseconds: 0,
            flowCheckDelayNanoseconds: nil
        )
    }

    func makeCoordinator(
        _ box: EditorTextBox,
        flowCheckingClient: EditorFlowCheckingClient,
        flowCheckDelayNanoseconds: UInt64? = nil
    ) -> MarkdownTextEditor.Coordinator {
        MarkdownTextEditor.Coordinator(
            text: Binding(
                get: { box.value },
                set: { box.value = $0 }
            ),
            flowCheckingClient: flowCheckingClient,
            flowSentenceRepairDelayNanoseconds: 0,
            flowFixDelayNanoseconds: 0,
            flowCheckDelayNanoseconds: flowCheckDelayNanoseconds,
            flowFocusValidator: { _ in true }
        )
    }

    func makeCoordinator(
        _ box: EditorTextBox,
        flowCheckingClient: EditorFlowCheckingClient,
        sentenceRepair: FlowSentenceRepairService,
        flowCheckDelayNanoseconds: UInt64? = nil
    ) -> MarkdownTextEditor.Coordinator {
        MarkdownTextEditor.Coordinator(
            text: Binding(
                get: { box.value },
                set: { box.value = $0 }
            ),
            flowCheckingClient: flowCheckingClient,
            flowSentenceRepairService: sentenceRepair,
            flowSentenceRepairDelayNanoseconds: 0,
            flowFixDelayNanoseconds: 0,
            flowCheckDelayNanoseconds: flowCheckDelayNanoseconds,
            flowFocusValidator: { _ in true }
        )
    }

    func makeCoordinator(
        _ box: EditorTextBox,
        flowCheckingClient: EditorFlowCheckingClient = EditorFlowCheckingClient {
            _, _, _, _, completion in completion([], nil)
        },
        proseCompletion: FlowProseCompletionService,
        proseCompletionDelayNanoseconds: UInt64 = 0,
        flowCheckDelayNanoseconds: UInt64? = nil
    ) -> MarkdownTextEditor.Coordinator {
        MarkdownTextEditor.Coordinator(
            text: Binding(
                get: { box.value },
                set: { box.value = $0 }
            ),
            flowCheckingClient: flowCheckingClient,
            flowProseCompletionService: proseCompletion,
            // Completion tests never reach Apple's real model through a sentence repair.
            flowSentenceRepairService: FlowSentenceRepairService(isAvailable: { _ in false }) { _, _ in nil },
            flowProseCompletionDelayNanoseconds: proseCompletionDelayNanoseconds,
            flowSentenceRepairDelayNanoseconds: 0,
            flowFixDelayNanoseconds: 0,
            flowCheckDelayNanoseconds: flowCheckDelayNanoseconds,
            flowFocusValidator: { _ in true }
        )
    }

    func assertDeferredWritingToolsRequestDoesNotPresent(
        after mutation: DeferredWritingToolsMutation
    ) async {
        let source = "Plain prose"
        let box = EditorTextBox(source)
        let focus = EditorBoolBox(true)
        let provider = BlockingProtectedRangeProvider(blockingCall: 2)
        let presentationCount = EditorIntBox()
        let coordinator = MarkdownTextEditor.Coordinator(
            text: Binding(get: { box.value }, set: { box.value = $0 }),
            protectedRangeProvider: { text, mode in
                provider.protectedRanges(in: text, mode: mode)
            },
            flowFocusValidator: { _ in focus.value },
            writingToolsAvailability: { true },
            writingToolsPresenter: { _ in presentationCount.value += 1 }
        )
        let (window, scrollView, textView) = makeHostedTextView(coordinator: coordinator, text: source)
        defer {
            provider.resumeBlockedCall()
            dismantleHostedTextView(window, scrollView: scrollView, coordinator: coordinator)
        }
        textView.flowSourceMode = .markdown
        coordinator.configureFlow(mode: .markdown, options: .defaultValue)
        let initialRangesReady = await waitUntil { textView.flowWritingToolsReady }
        XCTAssertTrue(initialRangesReady)

        textView.insertText("!", replacementRange: textView.selectedRange())
        XCTAssertTrue(coordinator.requestWritingTools())
        let freshScanBlocked = await waitUntil { provider.isCallBlocked }
        XCTAssertTrue(freshScanBlocked)
        XCTAssertEqual(presentationCount.value, 0)

        switch mutation {
        case .selection:
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            coordinator.textViewDidChangeSelection(Notification(
                name: NSTextView.didChangeSelectionNotification,
                object: textView
            ))
        case .text:
            textView.insertText("x", replacementRange: textView.selectedRange())
        case .focus:
            focus.value = false
            textView.flowSuggestionCancellationHandler?()
            // Returning before the blocked range scan completes must not revive
            // the request that belonged to the previous responder session.
            focus.value = true
        }

        provider.resumeBlockedCall()
        let rangesSettled = await waitUntil(timeout: 3) {
            textView.flowWritingToolsReady && provider.activeCallCount == 0
        }
        XCTAssertTrue(rangesSettled)
        try? await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(presentationCount.value, 0)
    }

    func descendantViews(in root: NSView) -> [NSView] {
        root.subviews.flatMap { child in
            [child] + descendantViews(in: child)
        }
    }

    func nextMainRunLoopTurn() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
    }

    func holdTabUntilAccepted(
        in textView: MarkdownNSTextView,
        window: NSWindow,
        expectedText: String
    ) async throws -> Bool {
        let heldSuggestion = textView.flowProseSuggestion
        textView.keyDown(with: try XCTUnwrap(keyEvent(
            characters: "\t",
            modifiers: [],
            keyCode: 48,
            windowNumber: window.windowNumber
        )))
        // The completion taken goes; the next one may already show after it.
        let accepted = await waitUntil(timeout: 1.5) {
            textView.string == expectedText && textView.flowProseSuggestion != heldSuggestion
        }
        textView.keyUp(with: try XCTUnwrap(keyEvent(
            type: .keyUp,
            characters: "\t",
            modifiers: [],
            keyCode: 48,
            windowNumber: window.windowNumber
        )))
        return accepted
    }

    func renderFlowSuggestion(
        in textView: MarkdownNSTextView,
        window: NSWindow
    ) async {
        for _ in 0..<3 {
            await nextMainRunLoopTurn()
            window.makeFirstResponder(textView)
            textView.layoutSubtreeIfNeeded()
            if let textContainer = textView.textContainer {
                textView.layoutManager?.ensureLayout(for: textContainer)
            }
            textView.needsDisplay = true
            window.contentView?.needsDisplay = true
            window.contentView?.displayIfNeeded()
            textView.displayIfNeededIgnoringOpacity()
            let visibleRect = textView.visibleRect.intersection(textView.bounds)
            if !visibleRect.isEmpty,
               let representation = textView.bitmapImageRepForCachingDisplay(in: visibleRect) {
                textView.cacheDisplay(in: visibleRect, to: representation)
            }
            if let suggestion = textView.flowSuggestion,
               textView.hasRenderedFlowSuggestion(suggestion) {
                return
            }
            if let suggestion = textView.flowProseSuggestion,
               textView.canDirectlyAcceptFlowProseSuggestion(suggestion) {
                return
            }
        }
    }

    func assertSingleDiagnosticAttempt(
        _ diagnostics: FlowDiagnosticEventBox,
        owner: EditorFlowDiagnosticOwner,
        reason: EditorFlowTerminalReason,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async -> EditorFlowDiagnosticEvent? {
        guard let matched = diagnostics.events.first(where: {
            $0.owner == owner && $0.reason == reason
        }) else {
            XCTFail(
                "Missing \(owner.rawValue) diagnostic reason \(reason.rawValue)",
                file: file,
                line: line
            )
            return nil
        }

        let matchedOwner = matched.owner
        let matchedToken = matched.token
        await nextMainRunLoopTurn()
        await nextMainRunLoopTurn()

        let attemptEvents = diagnostics.events.filter {
            $0.owner == matchedOwner && $0.token == matchedToken
        }
        XCTAssertEqual(
            attemptEvents.count,
            1,
            "Diagnostic attempt \(matchedOwner.rawValue)#\(matchedToken) terminated more than once",
            file: file,
            line: line
        )
        XCTAssertEqual(
            attemptEvents.map(\.reason),
            [reason],
            "Diagnostic attempt \(matchedOwner.rawValue)#\(matchedToken) had the wrong sole reason",
            file: file,
            line: line
        )
        return matched
    }

    func makeHostedTextView(
        coordinator: MarkdownTextEditor.Coordinator,
        text: String,
        textView: MarkdownNSTextView? = nil
    ) -> (NSWindow, NSScrollView, MarkdownNSTextView) {
        let window = FlowTestWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 520),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.animationBehavior = .none
        let scrollView = NSScrollView(frame: window.contentView!.bounds)
        let textView = textView ?? MarkdownNSTextView(frame: scrollView.bounds)
        textView.frame = scrollView.bounds
        textView.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        textView.isRichText = false
        textView.allowsUndo = true
        textView.delegate = coordinator
        textView.flowSuggestionAcceptanceHandler = { coordinator.acceptFlowSuggestion($0) }
        textView.flowProseSuggestionAcceptanceHandler = {
            coordinator.acceptFlowProseSuggestion($0, nextWordOnly: $1)
        }
        textView.flowSuggestionDismissalHandler = { coordinator.dismissFlowSuggestion() }
        textView.flowSuggestionCancellationHandler = { coordinator.cancelFlowForFocusLoss() }
        textView.flowProseSuggestionCancellationHandler = {
            coordinator.cancelProseCompletionForGeometryChange()
        }
        textView.string = text
        textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        scrollView.documentView = textView
        window.contentView = scrollView
        coordinator.textView = textView
        coordinator.documentID = "note.md"
        coordinator.externalTextDidChange()
        coordinator.attach(to: scrollView)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        return (window, scrollView, textView)
    }

    func flowSuggestion(
        coordinator: MarkdownTextEditor.Coordinator,
        textView: MarkdownNSTextView,
        checkedText: String,
        replacement: String,
        acceptance: EditorFlowSuggestionAcceptance = .direct
    ) -> EditorFlowSuggestion {
        let originalSentence = textView.string
        let editRange = (originalSentence as NSString).range(of: checkedText)
        let correctedSentence = (originalSentence as NSString).replacingCharacters(
            in: editRange,
            with: replacement
        )
        return EditorFlowSuggestion(
            documentID: coordinator.documentID!,
            revision: coordinator.revision,
            selectedRange: textView.selectedRange(),
            caretUTF16Offset: textView.selectedRange().location + textView.selectedRange().length,
            sentenceRange: NSRange(location: 0, length: (originalSentence as NSString).length),
            originalSentence: originalSentence,
            correctedSentence: correctedSentence,
            source: .deterministic,
            acceptance: acceptance,
            edits: [EditorFlowCorrectionEdit(
                range: editRange,
                originalText: checkedText,
                replacementText: replacement,
                kind: .spelling
            )]
        )
    }

    func dismantleHostedTextView(
        _ window: NSWindow,
        scrollView: NSScrollView,
        coordinator: MarkdownTextEditor.Coordinator
    ) {
        MarkdownTextEditor.dismantleNSView(scrollView, coordinator: coordinator)
        window.makeFirstResponder(nil)
        window.contentView = nil
        window.orderOut(nil)
    }

    func testImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 2, height: 2))
        image.lockFocus()
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: 2, height: 2).fill()
        image.unlockFocus()
        return image
    }

    func keyEvent(
        type: NSEvent.EventType = .keyDown,
        characters: String,
        modifiers: NSEvent.ModifierFlags,
        keyCode: UInt16,
        windowNumber: Int,
        isRepeat: Bool = false
    ) -> NSEvent? {
        NSEvent.keyEvent(
            with: type,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: isRepeat,
            keyCode: keyCode
        )
    }
}

final class EditorTextBox {
    var value: String

    init(_ value: String) {
        self.value = value
    }
}

enum DeferredWritingToolsMutation {
    case selection
    case text
    case focus
}

final class EditorBoolBox {
    var value: Bool

    init(_ value: Bool) {
        self.value = value
    }
}

final class EditorIntBox {
    var value = 0
}

final class FlowDiagnosticEventBox {
    private(set) var events: [EditorFlowDiagnosticEvent] = []

    func append(_ event: EditorFlowDiagnosticEvent) {
        events.append(event)
    }

    func removeAll() {
        events.removeAll()
    }
}

final class FlowProseCompletionSpy: @unchecked Sendable {
    let lock = NSLock()
    let available: Bool
    let result: String?
    let delayNanoseconds: UInt64
    let ignoresCancellation: Bool
    var storedRequests: [FlowProseCompletionRequest] = []

    init(
        isAvailable: Bool = true,
        result: String?,
        delayNanoseconds: UInt64 = 0,
        ignoresCancellation: Bool = false
    ) {
        available = isAvailable
        self.result = result
        self.delayNanoseconds = delayNanoseconds
        self.ignoresCancellation = ignoresCancellation
    }

    var requestCount: Int {
        lock.withLock { storedRequests.count }
    }

    var requests: [FlowProseCompletionRequest] {
        lock.withLock { storedRequests }
    }

    /// The requests for text the user typed: Flow also asks, while a completion shows, for the one
    /// that would follow it, whose text ends with the spy's own answer.
    var typedRequests: [FlowProseCompletionRequest] {
        guard let answer = result?.trimmingCharacters(in: .whitespaces), !answer.isEmpty else {
            return requests
        }
        return requests.filter { !$0.context.hasSuffix(answer) }
    }

    var typedRequestCount: Int {
        typedRequests.count
    }

    var service: FlowProseCompletionService {
        FlowProseCompletionService(
            isAvailable: { [available] _ in available },
            client: { [weak self] request, _ in
                guard let self else { return nil }
                self.lock.withLock { self.storedRequests.append(request) }
                if self.delayNanoseconds > 0 {
                    if self.ignoresCancellation {
                        try? await Task.sleep(nanoseconds: self.delayNanoseconds)
                    } else {
                        try await Task.sleep(nanoseconds: self.delayNanoseconds)
                    }
                }
                return self.result
            }
        )
    }
}

final class ImmediateSpellingFlowChecker {
    let original: String
    let replacement: String
    private(set) var requestCount = 0

    init(original: String, replacement: String) {
        self.original = original
        self.replacement = replacement
    }

    var client: EditorFlowCheckingClient {
        EditorFlowCheckingClient { [weak self] checkedText, _, _, _, completion in
            guard let self else {
                completion([], nil)
                return
            }
            requestCount += 1
            let range = (checkedText as NSString).range(of: original)
            guard range.location != NSNotFound else {
                completion([], nil)
                return
            }
            completion([
                NSTextCheckingResult.correctionCheckingResult(
                    range: range,
                    replacementString: replacement
                ),
            ], nil)
        }
    }
}

final class FlowCheckingRequestBox {
    var completion: EditorFlowCheckingClient.Completion?
    var onRequest: (() -> Void)?

    func capture(_ completion: @escaping EditorFlowCheckingClient.Completion) {
        self.completion = completion
        onRequest?()
    }
}

final class BlockingProtectedRangeProvider: @unchecked Sendable {
    let condition = NSCondition()
    var blockingCall: Int
    var storedCallCount = 0
    var storedActiveCallCount = 0
    var storedMaximumConcurrentCallCount = 0
    var callBlocked = false
    var blockedCallReleased = false

    init(blockingCall: Int = 1) {
        self.blockingCall = blockingCall
    }

    var callCount: Int {
        condition.withLock { storedCallCount }
    }

    var activeCallCount: Int {
        condition.withLock { storedActiveCallCount }
    }

    var maximumConcurrentCallCount: Int {
        condition.withLock { storedMaximumConcurrentCallCount }
    }

    var isCallBlocked: Bool {
        condition.withLock { callBlocked }
    }

    func blockNextCall() {
        condition.withLock {
            blockingCall = storedCallCount + 1
            callBlocked = false
            blockedCallReleased = false
        }
    }

    func protectedRanges(in text: String, mode: FlowSourceMode) -> [NSRange] {
        condition.lock()
        storedCallCount += 1
        storedActiveCallCount += 1
        storedMaximumConcurrentCallCount = max(
            storedMaximumConcurrentCallCount,
            storedActiveCallCount
        )
        let shouldBlock = storedCallCount == blockingCall
        if shouldBlock {
            callBlocked = true
            condition.broadcast()
            while !blockedCallReleased {
                condition.wait()
            }
        }
        condition.unlock()

        let ranges = FlowProtectedRangeService().protectedRanges(in: text, mode: mode)
        condition.withLock {
            storedActiveCallCount -= 1
            condition.broadcast()
        }
        return ranges
    }

    func resumeBlockedCall() {
        condition.withLock {
            blockedCallReleased = true
            condition.broadcast()
        }
    }
}

final class FlowChangeRecordingTextView: MarkdownNSTextView {
    struct ApprovedChange {
        let range: NSRange
        let replacement: String?
    }

    var approvedChanges: [ApprovedChange] = []

    override func shouldChangeText(
        in affectedCharRange: NSRange,
        replacementString: String?
    ) -> Bool {
        approvedChanges.append(ApprovedChange(
            range: affectedCharRange,
            replacement: replacementString
        ))
        return super.shouldChangeText(
            in: affectedCharRange,
            replacementString: replacementString
        )
    }
}

final class NativeCheckingRecordingTextView: MarkdownNSTextView {
    enum Event: Equatable {
        case clear(NSRange)
        case check(NSRange, NSTextCheckingTypes)
    }

    var nativeCheckingEvents: [Event] = []

    override func setSpellingState(_ value: Int, range charRange: NSRange) {
        if value == 0 {
            nativeCheckingEvents.append(.clear(charRange))
        }
        super.setSpellingState(value, range: charRange)
    }

    override func checkText(
        in range: NSRange,
        types checkingTypes: NSTextCheckingTypes,
        options: [NSSpellChecker.OptionKey: Any] = [:]
    ) {
        nativeCheckingEvents.append(.check(range, checkingTypes))
    }
}

final class FlowTestWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@available(macOS 15.0, *)
final class ActiveWritingToolsTextView: MarkdownNSTextView {
    override var isWritingToolsActive: Bool { true }
}
