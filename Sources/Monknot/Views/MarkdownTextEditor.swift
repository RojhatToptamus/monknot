import AppKit
import MonknotCore
import SwiftUI

@MainActor
enum MonknotNativeMarkdownCommand {
    static var canCopyRenderedSelection: Bool {
        focusedMarkdownTextView?.selectedRange().length ?? 0 > 0
    }

    @discardableResult
    static func copyRenderedSelection() -> Bool {
        guard let textView = focusedMarkdownTextView else { return false }
        do {
            return try textView.copyRenderedMarkdown(to: .general)
        } catch {
            NSSound.beep()
            return false
        }
    }

    private static var focusedMarkdownTextView: MarkdownNSTextView? {
        NSApp.keyWindow?.firstResponder as? MarkdownNSTextView
    }
}

@MainActor
enum MonknotNativeSpellingCommand {
    static var canCheckDocument: Bool {
        if let preview = focusedPreview {
            return preview.canCheckDocumentNow
        }
        guard let textView = focusedTextView else { return false }
        return writingToolsAreInactive(in: textView)
            && textView.flowWritingToolsInvocationEligible
    }

    @discardableResult
    static func checkSpelling() -> Bool {
        if let preview = focusedPreview {
            // Preview has no document-wide marks to refresh; its writing assistance checks the
            // sentence before the caret now and shows the fix the way typing would.
            return preview.checkDocumentNow()
        }
        guard let textView = focusedTextView,
              writingToolsAreInactive(in: textView),
              textView.flowWritingToolsInvocationEligible
        else { return false }
        // Use the modern text-checking pipeline so the delegate can remove
        // Markdown-protected results before AppKit presents them.
        textView.checkTextInDocument(nil)
        return true
    }

    private static var focusedTextView: MarkdownNSTextView? {
        // A menu or the shared spelling panel can become the key window while the
        // document window remains main. Keep command validation anchored to the
        // document responder in that state.
        // https://developer.apple.com/documentation/appkit/nsapplication/mainwindow
        for window in [NSApp.keyWindow, NSApp.mainWindow].compactMap({ $0 }) {
            if let textView = window.firstResponder as? MarkdownNSTextView {
                return textView
            }
        }
        return nil
    }

    private static func writingToolsAreInactive(in textView: MarkdownNSTextView) -> Bool {
        if #available(macOS 15.0, *) {
            return !textView.isWritingToolsActive
        }
        return true
    }
}

@MainActor
enum MonknotNativeWritingToolsCommand {
    static var canShowWritingTools: Bool {
        if let preview = focusedPreview {
            return preview.canShowWritingTools
        }
        guard #available(macOS 15.2, *),
              NSWritingToolsCoordinator.isWritingToolsAvailable,
              let textView = focusedTextView
        else { return false }
        return textView.flowSourceMode != nil
            && textView.isEditable
            && !textView.isWritingToolsActive
            && (!textView.flowWritingToolsReady || textView.flowWritingToolsInvocationEligible)
    }

    @discardableResult
    static func showWritingTools() -> Bool {
        if let preview = focusedPreview {
            // Writing Tools rewrite text in place; Preview changes only through source patches, so
            // the document switches to Source and opens them there.
            return preview.showWritingTools()
        }
        guard #available(macOS 15.2, *),
              NSWritingToolsCoordinator.isWritingToolsAvailable,
              let textView = focusedTextView,
              !textView.isWritingToolsActive,
              textView.writingToolsRequestHandler?() == true
        else { return false }
        return true
    }

    private static var focusedTextView: MarkdownNSTextView? {
        NSApp.keyWindow?.firstResponder as? MarkdownNSTextView
    }
}

/// Preview's commands while its page has keyboard focus. Only the key window counts: Preview's
/// writing assistance runs only while its window is key.
@MainActor
private var focusedPreview: MarkdownPreviewEditorCommands? {
    (NSApp.keyWindow?.firstResponder as? MarkdownEditorWebView)?.previewCommands
}

struct EditorTextCheckingOptions: Equatable {
    static let spellingPreferenceKey = "Monknot.checkSpellingWhileTyping"
    static let grammarPreferenceKey = "Monknot.checkGrammarWhileTyping"
    static let inlinePredictionsPreferenceKey = "Monknot.inlinePredictions"
    static let onDeviceProseCompletionsPreferenceKey = "Monknot.onDeviceProseCompletions"
    static let defaultChecksSpelling = true
    static let defaultChecksGrammar = true
    static let defaultInlinePredictions = true
    static let defaultOnDeviceProseCompletions = false
    static let defaultValue = EditorTextCheckingOptions(
        checksSpelling: defaultChecksSpelling,
        checksGrammar: defaultChecksGrammar,
        inlinePredictions: defaultInlinePredictions,
        onDeviceProseCompletions: defaultOnDeviceProseCompletions
    )

    let checksSpelling: Bool
    let checksGrammar: Bool
    let inlinePredictions: Bool
    let onDeviceProseCompletions: Bool

    init(
        checksSpelling: Bool,
        checksGrammar: Bool,
        inlinePredictions: Bool = defaultInlinePredictions,
        onDeviceProseCompletions: Bool = defaultOnDeviceProseCompletions
    ) {
        self.checksSpelling = checksSpelling
        self.checksGrammar = checksGrammar
        self.inlinePredictions = inlinePredictions
        self.onDeviceProseCompletions = onDeviceProseCompletions
    }
}

enum EditorFlowCheckingTypes {
    static func value(for options: EditorTextCheckingOptions) -> NSTextCheckingTypes {
        var types = NSTextCheckingResult.CheckingType.orthography.rawValue
        if options.checksSpelling {
            types |= NSTextCheckingResult.CheckingType.spelling.rawValue
            types |= NSTextCheckingResult.CheckingType.correction.rawValue
        }
        if options.checksGrammar {
            // The unified checker on macOS may omit grammar results unless the
            // spelling bit is present. Flow still filters spelling candidates
            // below when the user has disabled spelling suggestions.
            types |= NSTextCheckingResult.CheckingType.spelling.rawValue
            types |= NSTextCheckingResult.CheckingType.correction.rawValue
            types |= NSTextCheckingResult.CheckingType.grammar.rawValue
        }
        return types
    }

    /// What a sentence with a fix or the model's repair in it is checked for before anyone sees it:
    /// everything, since the unified checker may omit grammar when asked for grammar alone. Any
    /// issue left in the sentence rejects it.
    static let validation: NSTextCheckingTypes = NSTextCheckingResult.CheckingType.orthography.rawValue
        | NSTextCheckingResult.CheckingType.spelling.rawValue
        | NSTextCheckingResult.CheckingType.correction.rawValue
        | NSTextCheckingResult.CheckingType.grammar.rawValue

    /// Apple's guesses for one misspelled word.
    static let spellingCandidates: NSTextCheckingTypes = NSTextCheckingResult.CheckingType.spelling.rawValue
        | NSTextCheckingResult.CheckingType.correction.rawValue
}

enum EditorFlowCorrectionKind: Equatable {
    case spelling
    case grammar
}

enum EditorFlowSuggestionSource: Equatable {
    case deterministic
    case ai
}

enum EditorFlowSuggestionAcceptance: Equatable {
    case direct
    case reviewOnly
}

enum EditorFlowDiagnosticOwner: String, Equatable {
    case sentenceRepair
    case autocomplete
}

enum EditorFlowTerminalReason: String, Equatable {
    case clean
    case visibleDeterministicRepair
    case visibleAIReviewOnlyRepair
    case visibleAutocomplete
    case protected
    case stale
    case userCancelled
    case focusLost
    case modelUnavailable
    case modelFailed
    case modelTimedOut
    case validationRejected
    case checkerTimedOut
    case unresolvedAppleResult
    case suppressedDuplicate
    case retryCoolingDown
}

struct EditorFlowDiagnosticEvent: Equatable {
    let owner: EditorFlowDiagnosticOwner
    let token: Int
    let reason: EditorFlowTerminalReason
    let elapsedMilliseconds: Int
    let nativeFallbackRestored: Bool
}

struct EditorFlowCorrectionEdit: Equatable {
    let range: NSRange
    let originalText: String
    let replacementText: String
    let kind: EditorFlowCorrectionKind
}

struct EditorFlowDisplayChange: Equatable {
    let originalRange: NSRange
    let correctedRange: NSRange
    let originalText: String
    let replacementText: String
}

struct EditorFlowReviewAlternatives: Equatable {
    let absoluteRange: NSRange
    let replacementTexts: [String]
    let kind: EditorFlowCorrectionKind
}

struct EditorFlowSuggestion: Equatable {
    let documentID: String
    let revision: Int
    let selectedRange: NSRange
    let caretUTF16Offset: Int
    let sentenceRange: NSRange
    let originalSentence: String
    let correctedSentence: String
    let source: EditorFlowSuggestionSource
    let acceptance: EditorFlowSuggestionAcceptance
    let edits: [EditorFlowCorrectionEdit]
    let reviewAlternatives: EditorFlowReviewAlternatives?

    init(
        documentID: String,
        revision: Int,
        selectedRange: NSRange,
        caretUTF16Offset: Int,
        sentenceRange: NSRange,
        originalSentence: String,
        correctedSentence: String,
        source: EditorFlowSuggestionSource,
        acceptance: EditorFlowSuggestionAcceptance = .direct,
        edits: [EditorFlowCorrectionEdit],
        reviewAlternatives: EditorFlowReviewAlternatives? = nil
    ) {
        self.documentID = documentID
        self.revision = revision
        self.selectedRange = selectedRange
        self.caretUTF16Offset = caretUTF16Offset
        self.sentenceRange = sentenceRange
        self.originalSentence = originalSentence
        self.correctedSentence = correctedSentence
        self.source = source
        self.acceptance = acceptance
        self.edits = edits.sorted { left, right in
            if left.range.location == right.range.location {
                return left.range.length < right.range.length
            }
            return left.range.location < right.range.location
        }
        self.reviewAlternatives = reviewAlternatives
    }

    /// Where the caret goes once the fix is in: where it was, moved by every edit before it.
    var acceptedSelection: NSRange {
        let delta = edits.reduce(0) { delta, edit in
            guard edit.range.location < caretUTF16Offset else { return delta }
            return delta + (edit.replacementText as NSString).length - edit.range.length
        }
        return NSRange(location: max(0, caretUTF16Offset + delta), length: 0)
    }

    /// The fix's undo step. Preview's ⌫ finds the step it takes back by this name.
    var acceptanceActionName: String {
        edits.count == 1 ? "Accept Flow Correction" : "Fix \(edits.count) Flow Issues"
    }

    var sourceAccessibilityText: String {
        switch source {
        case .deterministic:
            return "Apple spelling and grammar"
        case .ai:
            return "On-device writing assistance"
        }
    }

    var displayChanges: [EditorFlowDisplayChange] {
        var delta = 0
        return edits.compactMap { edit in
            let originalOffset = edit.range.location - sentenceRange.location
            let replacementLength = (edit.replacementText as NSString).length
            defer { delta += replacementLength - edit.range.length }
            guard originalOffset >= 0,
                  NSMaxRange(edit.range) <= NSMaxRange(sentenceRange),
                  let minimal = Self.minimalChange(
                    from: edit.originalText,
                    to: edit.replacementText
                  )
            else { return nil }
            return EditorFlowDisplayChange(
                originalRange: NSRange(
                    location: originalOffset + minimal.prefixLength,
                    length: minimal.originalLength
                ),
                correctedRange: NSRange(
                    location: originalOffset + delta + minimal.prefixLength,
                    length: minimal.replacementLength
                ),
                originalText: minimal.originalText,
                replacementText: minimal.replacementText
            )
        }
    }

    var originalChangedRanges: [NSRange] {
        displayChanges.map(\.originalRange)
    }

    var correctedChangedRanges: [NSRange] {
        displayChanges.map(\.correctedRange)
    }

    var exactChangeDescription: String {
        displayChanges.map {
            if $0.originalText.isEmpty {
                return "insert “\($0.replacementText)”"
            }
            if $0.replacementText.isEmpty {
                return "remove “\($0.originalText)”"
            }
            return "replace “\($0.originalText)” with “\($0.replacementText)”"
        }.joined(separator: ", ")
    }

    private static func minimalChange(
        from original: String,
        to replacement: String
    ) -> (
        prefixLength: Int,
        originalLength: Int,
        replacementLength: Int,
        originalText: String,
        replacementText: String
    )? {
        let originalLength = (original as NSString).length
        let replacementLength = (replacement as NSString).length
        let originalWords = lexicalWordRanges(in: original)
        let replacementWords = lexicalWordRanges(in: replacement)
        if originalWords == [NSRange(location: 0, length: originalLength)],
           replacementWords == [NSRange(location: 0, length: replacementLength)],
           original != replacement {
            return (
                prefixLength: 0,
                originalLength: originalLength,
                replacementLength: replacementLength,
                originalText: original,
                replacementText: replacement
            )
        }
        let originalCharacters = Array(original)
        let replacementCharacters = Array(replacement)
        var prefixCount = 0
        while prefixCount < originalCharacters.count,
              prefixCount < replacementCharacters.count,
              originalCharacters[prefixCount] == replacementCharacters[prefixCount] {
            prefixCount += 1
        }
        var suffixCount = 0
        while suffixCount < originalCharacters.count - prefixCount,
              suffixCount < replacementCharacters.count - prefixCount,
              originalCharacters[originalCharacters.count - suffixCount - 1]
                == replacementCharacters[replacementCharacters.count - suffixCount - 1] {
            suffixCount += 1
        }
        let rawPrefix = String(originalCharacters.prefix(prefixCount))
        var prefixLength = (rawPrefix as NSString).length
        prefixLength = min(
            lexicalBoundaryBefore(prefixLength, in: original),
            lexicalBoundaryBefore(prefixLength, in: replacement)
        )

        let originalSource = original as NSString
        let replacementSource = replacement as NSString
        let rawSuffix = String(originalCharacters.suffix(suffixCount))
        let rawSuffixLength = (rawSuffix as NSString).length
        var originalSuffixStart = lexicalBoundaryAfter(
            originalSource.length - rawSuffixLength,
            in: original
        )
        var replacementSuffixStart = lexicalBoundaryAfter(
            replacementSource.length - rawSuffixLength,
            in: replacement
        )
        if originalSuffixStart < prefixLength
            || replacementSuffixStart < prefixLength
            || originalSource.substring(from: originalSuffixStart)
                != replacementSource.substring(from: replacementSuffixStart) {
            originalSuffixStart = originalSource.length
            replacementSuffixStart = replacementSource.length
        }
        let originalMiddleRange = NSRange(
            location: prefixLength,
            length: originalSuffixStart - prefixLength
        )
        let replacementMiddleRange = NSRange(
            location: prefixLength,
            length: replacementSuffixStart - prefixLength
        )
        let originalMiddle = originalSource.substring(with: originalMiddleRange)
        let replacementMiddle = replacementSource.substring(with: replacementMiddleRange)
        guard originalMiddle != replacementMiddle else { return nil }
        return (
            prefixLength: prefixLength,
            originalLength: originalMiddleRange.length,
            replacementLength: replacementMiddleRange.length,
            originalText: originalMiddle,
            replacementText: replacementMiddle
        )
    }

    private static func lexicalBoundaryBefore(_ location: Int, in text: String) -> Int {
        for range in lexicalWordRanges(in: text)
        where location > range.location && location < NSMaxRange(range) {
            return range.location
        }
        return location
    }

    private static func lexicalBoundaryAfter(_ location: Int, in text: String) -> Int {
        for range in lexicalWordRanges(in: text)
        where location > range.location && location < NSMaxRange(range) {
            return NSMaxRange(range)
        }
        return location
    }

    static func lexicalWordRanges(in text: String) -> [NSRange] {
        var ranges: [NSRange] = []
        text.enumerateSubstrings(
            in: text.startIndex..<text.endIndex,
            options: [.byWords, .substringNotRequired]
        ) { _, range, _, _ in
            ranges.append(NSRange(range, in: text))
        }
        return ranges
    }

    var accessibilityText: String {
        "Suggested correction: \(correctedSentence)\n"
            + "Changes: \(exactChangeDescription). Tab applies; Right Arrow shows the next "
            + "alternative; Escape dismisses. Source: \(sourceAccessibilityText)."
    }

    var accessibilityAnnouncementText: String {
        "Suggested correction: \(correctedSentence). Tab to apply. Escape to dismiss."
    }

    var accessibilityReviewText: String {
        accessibilityText
    }

    var accessibilityReviewAnnouncementText: String {
        accessibilityAnnouncementText
    }

    func rebased(revision: Int, selectedRange: NSRange) -> EditorFlowSuggestion {
        EditorFlowSuggestion(
            documentID: documentID,
            revision: revision,
            selectedRange: selectedRange,
            caretUTF16Offset: selectedRange.location + selectedRange.length,
            sentenceRange: sentenceRange,
            originalSentence: originalSentence,
            correctedSentence: correctedSentence,
            source: source,
            acceptance: acceptance,
            edits: edits,
            reviewAlternatives: reviewAlternatives
        )
    }

    func selectingReviewAlternative(_ replacementText: String) -> EditorFlowSuggestion? {
        guard reviewAlternativesAreValid,
              let alternatives = reviewAlternatives,
              alternatives.replacementTexts.contains(replacementText),
              let editIndex = edits.firstIndex(where: {
                  $0.range == alternatives.absoluteRange && $0.kind == alternatives.kind
              })
        else { return nil }
        var selectedEdits = edits
        let currentEdit = selectedEdits[editIndex]
        selectedEdits[editIndex] = EditorFlowCorrectionEdit(
            range: currentEdit.range,
            originalText: currentEdit.originalText,
            replacementText: replacementText,
            kind: currentEdit.kind
        )
        guard let correctedSentence = Self.applyingEdits(
            selectedEdits,
            to: originalSentence,
            sentenceRange: sentenceRange
        ) else { return nil }
        return EditorFlowSuggestion(
            documentID: documentID,
            revision: revision,
            selectedRange: selectedRange,
            caretUTF16Offset: caretUTF16Offset,
            sentenceRange: sentenceRange,
            originalSentence: originalSentence,
            correctedSentence: correctedSentence,
            source: source,
            acceptance: acceptance,
            edits: selectedEdits,
            reviewAlternatives: alternatives
        )
    }

    func approvedReviewVariant(_ candidate: EditorFlowSuggestion) -> EditorFlowSuggestion? {
        if candidate == self { return self }
        guard reviewAlternativesAreValid,
              let alternatives = reviewAlternatives,
              candidate.reviewAlternatives == alternatives,
              let selectedEdit = candidate.edits.first(where: {
                  $0.range == alternatives.absoluteRange && $0.kind == alternatives.kind
              }),
              alternatives.replacementTexts.contains(selectedEdit.replacementText),
              selectingReviewAlternative(selectedEdit.replacementText) == candidate
        else { return nil }
        return candidate
    }

    func matches(
        documentID: String?,
        revision: Int,
        text: String,
        selectedRange: NSRange
    ) -> Bool {
        guard self.documentID == documentID,
              self.revision == revision,
              self.selectedRange == selectedRange,
              caretUTF16Offset == selectedRange.location + selectedRange.length,
              sentenceRange.location != NSNotFound,
              sentenceRange.location >= 0,
              sentenceRange.length > 0,
              !edits.isEmpty,
              source != .ai || !originalSentence.isEmpty,
              reviewAlternativesAreValid
        else { return false }
        let source = text as NSString
        guard NSMaxRange(sentenceRange) <= source.length,
              source.substring(with: sentenceRange) == originalSentence
        else { return false }
        var previousUpperBound = -1
        for edit in edits {
            guard edit.range.location != NSNotFound,
                  edit.range.location >= 0,
                  edit.range.length >= 0,
                  NSMaxRange(edit.range) <= source.length,
                  edit.range.location >= sentenceRange.location,
                  NSMaxRange(edit.range) <= NSMaxRange(sentenceRange),
                  edit.range.location >= previousUpperBound,
                  source.substring(with: edit.range) == edit.originalText,
                  edit.originalText != edit.replacementText
            else { return false }
            previousUpperBound = NSMaxRange(edit.range)
        }
        return Self.applyingEdits(
            edits,
            to: originalSentence,
            sentenceRange: sentenceRange
        ) == correctedSentence
    }

    private var reviewAlternativesAreValid: Bool {
        guard let alternatives = reviewAlternatives else { return true }
        let replacements = alternatives.replacementTexts
        guard source == .deterministic,
              acceptance == .reviewOnly,
              replacements.count >= 2,
              replacements.count <= EditorFlowCorrectionResolver.maximumValidatedAlternatives,
              Set(replacements).count == replacements.count,
              replacements.allSatisfy({ !$0.isEmpty }),
              alternatives.absoluteRange.location != NSNotFound,
              alternatives.absoluteRange.location >= sentenceRange.location,
              NSMaxRange(alternatives.absoluteRange) <= NSMaxRange(sentenceRange)
        else { return false }
        let matchingEdits = edits.filter {
            $0.range == alternatives.absoluteRange && $0.kind == alternatives.kind
        }
        guard matchingEdits.count == 1, let edit = matchingEdits.first else { return false }
        return replacements.allSatisfy { $0 != edit.originalText }
            && replacements.contains(edit.replacementText)
    }

    private static func applyingEdits(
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
                  NSMaxRange(localRange) <= result.length
            else { return nil }
            result.replaceCharacters(in: localRange, with: edit.replacementText)
        }
        return result as String
    }
}

extension EditorFlowSuggestion {
    /// The ranges of the corrected text to highlight, in the document as it reads once the
    /// correction is applied (`correctedDocumentUTF16Length` long). A deletion highlights the
    /// nearest word instead, collapsing from the side the removed text was on.
    func correctionHighlights(
        correctedDocumentUTF16Length: Int
    ) -> [EditorFlowCorrectionHighlight] {
        let sentenceWords = Self.lexicalWordRanges(in: correctedSentence)
        var highlights: [EditorFlowCorrectionHighlight] = []
        for change in displayChanges {
            var localRange = change.correctedRange
            var deletionEdge: EditorFlowDeletionCollapse.Edge?
            if localRange.length == 0,
               !change.originalText.isEmpty,
               let anchor = Self.deletionAnchor(
                    at: localRange.location,
                    wordRanges: sentenceWords
               ) {
                localRange = anchor.range
                deletionEdge = anchor.edge
            }
            guard localRange.location >= 0,
                  sentenceRange.location <= Int.max - localRange.location
            else { continue }
            let absolute = NSRange(
                location: sentenceRange.location + localRange.location,
                length: localRange.length
            )
            guard absolute.location >= 0,
                  NSMaxRange(absolute) <= correctedDocumentUTF16Length,
                  !highlights.contains(where: { $0.range == absolute })
            else { continue }
            let deletionCollapse = deletionEdge.map { edge in
                EditorFlowDeletionCollapse(
                    range: absolute,
                    edge: edge,
                    removedUTF16Length: max(1, (change.originalText as NSString).length)
                )
            }
            highlights.append(EditorFlowCorrectionHighlight(
                range: absolute,
                deletionCollapse: deletionCollapse
            ))
        }
        return highlights
    }

    /// What VoiceOver says once the correction is in.
    var settlementAnnouncement: String {
        "\(settlementDescription) Delete to undo."
    }

    /// The correction in words, for when Delete does not take it back.
    var settlementDescription: String {
        guard displayChanges.count == 1, let change = displayChanges.first else {
            return "Applied \(displayChanges.count) corrections."
        }
        let original = change.originalText.trimmingCharacters(in: .whitespacesAndNewlines)
        let replacement = change.replacementText.trimmingCharacters(in: .whitespacesAndNewlines)
        if original.isEmpty, replacement.isEmpty {
            return "Adjusted spacing."
        } else if replacement.isEmpty {
            return "Removed \(original)."
        } else if original.isEmpty {
            return "Inserted \(replacement)."
        }
        return "Corrected \(original) to \(replacement)."
    }

    /// The word nearest a deletion at `location` (sentence offsets), and which of its edges faces
    /// the removed text.
    static func deletionAnchor(
        at location: Int,
        wordRanges: [NSRange]
    ) -> (range: NSRange, edge: EditorFlowDeletionCollapse.Edge)? {
        let previous = wordRanges.last { NSMaxRange($0) <= location }
        let following = wordRanges.first { $0.location >= location }
        switch (previous, following) {
        case let (previous?, following?):
            let previousDistance = location - NSMaxRange(previous)
            let followingDistance = following.location - location
            return previousDistance <= followingDistance
                ? (previous, .trailing)
                : (following, .leading)
        case let (previous?, nil):
            return (previous, .trailing)
        case let (nil, following?):
            return (following, .leading)
        case (nil, nil):
            return nil
        }
    }
}

struct EditorFlowProseSuggestion: Equatable {
    let documentID: String
    let revision: Int
    let sourceUTF16Length: Int
    let selectedRange: NSRange
    let continuation: String
    /// The rest of a completion whose start the user typed: it continues their word exactly as shown,
    /// so taking it adds no space before it.
    var continuesTypedText = false

    var caretUTF16Offset: Int {
        selectedRange.location + selectedRange.length
    }

    var accessibilityText: String {
        "Completion: \(continuation)\nTap Tab for the next word; hold Tab for all; Escape dismisses."
    }

    func matches(
        documentID: String?,
        revision: Int,
        text: String,
        selectedRange: NSRange
    ) -> Bool {
        self.documentID == documentID
            && self.revision == revision
            && sourceUTF16Length == (text as NSString).length
            && self.selectedRange == selectedRange
            && selectedRange.length == 0
            && !continuation.isEmpty
            && !continuation.containsNewline
    }
}

private struct EditorFlowSettlement: Equatable {
    static let shimmerDuration = EditorFlowSettlementHighlight.duration

    let resultingText: String
    let selectedRange: NSRange
    let revertCaretUTF16Offset: Int
    let correctedRanges: [NSRange]
    let deletionCollapses: [EditorFlowDeletionCollapse]
    let accessibilityAnnouncement: String
    let startedAt: Date

    func matches(text: String, selectedRange: NSRange) -> Bool {
        resultingText == text
            && self.selectedRange == selectedRange
    }

    func isShimmering(at date: Date) -> Bool {
        date.timeIntervalSince(startedAt) < Self.shimmerDuration
    }
}

struct EditorFlowDeletionCollapse: Equatable {
    enum Edge: Equatable {
        case leading
        case trailing
    }

    static let duration: TimeInterval = 0.28

    let range: NSRange
    let edge: Edge
    let removedUTF16Length: Int
}

struct EditorFlowCorrectionHighlight {
    let range: NSRange
    let deletionCollapse: EditorFlowDeletionCollapse?
}

private enum EditorFlowTabInteraction: Equatable {
    case armed(EditorFlowProseSuggestion)
    case swallowingUntilRelease
}

private struct EditorFlowAcceptanceFlash: Equatable {
    let range: NSRange
    let startedAt: Date
}

struct EditorFlowProseContext: Equatable {
    let range: NSRange
    let text: String
    /// What the model reads about the rest of the note.
    var document: FlowCompletionDocument = .none
}

enum EditorFlowProseContextPlanner {
    /// How much of the text before the current paragraph a completion request carries, nearest
    /// first, and how far back the section heading is looked for.
    static let earlierTextBudget = 1_200
    static let headingSearchLimit = 16_384

    /// The text a completion continues (the paragraph before the caret), with what the model
    /// reads about the rest of the note: its title (the first `#` heading, or `documentName`),
    /// the heading of the section the caret is in, and the text before the paragraph.
    static func context(
        in text: String,
        selectedRange: NSRange,
        protectedRanges: [NSRange],
        documentName: String?
    ) -> EditorFlowProseContext? {
        guard var context = context(in: text, selectedRange: selectedRange, protectedRanges: protectedRanges) else {
            return nil
        }
        context.document = document(
            in: text,
            before: context.range.location,
            documentName: documentName,
            protectedRanges: protectedRanges
        )
        return context
    }

    /// The title, section and earlier text of the note before `location`, the start of the
    /// paragraph a completion continues. A line whose text lies inside `protectedRanges` (code,
    /// front matter, HTML) is neither prose nor a heading. Reads at most `headingSearchLimit`
    /// characters from each end, so a long note costs what a short one does.
    static func document(
        in text: String,
        before location: Int,
        documentName: String?,
        protectedRanges: [NSRange] = []
    ) -> FlowCompletionDocument {
        let source = text as NSString
        let end = min(max(0, location), source.length)

        // The title: the note's first line after any front matter, when it is a `#` heading.
        // The body starts after both.
        var title: String?
        var bodyStart = 0
        var isFirstLine = true
        var inFrontMatter = false
        enumerateLines(in: source, from: 0, to: min(end, headingSearchLimit)) { range, line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            defer { isFirstLine = false }
            if isFirstLine, trimmed == "---" {
                inFrontMatter = true
                return true
            }
            if inFrontMatter {
                if trimmed == "---" || trimmed == "..." {
                    inFrontMatter = false
                    bodyStart = NSMaxRange(range)
                }
                return true
            }
            guard !trimmed.isEmpty else { return true }
            if let heading = headingText(trimmed, level: 1) {
                title = heading
                bodyStart = NSMaxRange(range)
            }
            return false
        }
        if title == nil, let name = documentName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !name.isEmpty, !name.lowercased().hasPrefix("untitled") {
            title = name
        }

        // The section: the nearest heading above the paragraph, other than the title.
        var section: String?
        let sectionStart = max(bodyStart, end - headingSearchLimit)
        let sectionStartCutsALine = sectionStart > bodyStart && source.character(at: sectionStart - 1) != 0x0A
        enumerateLinesBackward(in: source, from: sectionStart, to: end) { range, line in
            if range.location == sectionStart, sectionStartCutsALine { return false }
            guard let heading = headingText(line.trimmingCharacters(in: .whitespacesAndNewlines), level: nil),
                  !isProtectedLine(range, in: source, protectedRanges: protectedRanges)
            else { return true }
            section = heading
            return false
        }

        // The earlier text: the lines before the paragraph that are prose, within the budget.
        let earlierStart = max(bodyStart, end - earlierTextBudget)
        var kept: [(range: NSRange, text: String)] = []
        enumerateLines(in: source, from: earlierStart, to: end) { range, line in
            if !isProtectedLine(range, in: source, protectedRanges: protectedRanges) {
                kept.append((range, line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : line))
            }
            return true
        }
        if let first = kept.first, first.range.location == earlierStart, earlierStart > bodyStart,
           source.character(at: earlierStart - 1) != 0x0A {
            // The budget cut this line: it starts at its first whole sentence, or word.
            if let sentenceEnd = first.text.range(of: #"[.!?]["')\]]*\s+"#, options: .regularExpression) {
                kept[0].text = String(first.text[sentenceEnd.upperBound...])
            } else if let space = first.text.firstIndex(where: \.isWhitespace) {
                kept[0].text = String(first.text[space...]).trimmingCharacters(in: .whitespaces)
            } else {
                kept.removeFirst()
            }
        }
        let earlier = kept.map(\.text).joined(separator: "\n")
            .replacingOccurrences(of: "\n\n\n+", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return FlowCompletionDocument(title: title, section: section == title ? nil : section, earlier: earlier)
    }

    /// Calls `body` with each line from `start` to `end`, without its line break, until it returns false.
    private static func enumerateLines(
        in source: NSString,
        from start: Int,
        to end: Int,
        _ body: (NSRange, String) -> Bool
    ) {
        var location = start
        while location < end {
            let newline = source.range(of: "\n", range: NSRange(location: location, length: end - location))
            let line = NSRange(location: location, length: (newline.location == NSNotFound ? end : newline.location) - location)
            guard body(line, source.substring(with: line)), newline.location != NSNotFound else { return }
            location = NSMaxRange(newline)
        }
    }

    /// Calls `body` with each line from `end` back to `start`, nearest first, until it returns false.
    private static func enumerateLinesBackward(
        in source: NSString,
        from start: Int,
        to end: Int,
        _ body: (NSRange, String) -> Bool
    ) {
        var lineEnd = end
        while lineEnd >= start {
            let newline = source.range(
                of: "\n",
                options: .backwards,
                range: NSRange(location: start, length: lineEnd - start)
            )
            let lineStart = newline.location == NSNotFound ? start : NSMaxRange(newline)
            let line = NSRange(location: lineStart, length: lineEnd - lineStart)
            guard body(line, source.substring(with: line)), newline.location != NSNotFound else { return }
            lineEnd = newline.location
        }
    }

    /// Whether a line's text, past its indentation, lies inside one protected range (sorted and
    /// merged, as `FlowProtectedRangeService` returns them): code, front matter or HTML, not prose.
    private static func isProtectedLine(_ line: NSRange, in source: NSString, protectedRanges: [NSRange]) -> Bool {
        var start = line.location
        let end = NSMaxRange(line)
        while start < end, source.character(at: start) == 0x20 || source.character(at: start) == 0x09 {
            start += 1
        }
        guard start < end, !protectedRanges.isEmpty else { return false }
        var low = 0
        var high = protectedRanges.count
        while low < high {
            let middle = (low + high) / 2
            if protectedRanges[middle].location <= start { low = middle + 1 } else { high = middle }
        }
        return low > 0 && NSMaxRange(protectedRanges[low - 1]) >= end
    }

    /// The text of an ATX heading (`## Notes`), of `level` when given.
    private static func headingText(_ line: String, level: Int?) -> String? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), level == nil || hashes == level else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        let text = rest.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "\\s+#+$", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    static func context(
        in text: String,
        selectedRange: NSRange,
        protectedRanges: [NSRange]
    ) -> EditorFlowProseContext? {
        let source = text as NSString
        guard selectedRange.length == 0,
              selectedRange.location >= 0,
              selectedRange.location <= source.length,
              selectedRange.location > 0
        else { return nil }

        let caret = selectedRange.location
        let boundedStart = max(0, caret - FlowProseCompletionRequest.maximumContextUTF16Length)
        let preceding = NSRange(location: boundedStart, length: caret - boundedStart)
        let paragraphBreak = source.range(
            of: "\n\n",
            options: .backwards,
            range: preceding
        )
        var start = paragraphBreak.location == NSNotFound
            ? boundedStart
            : NSMaxRange(paragraphBreak)

        let following = NSRange(location: caret, length: source.length - caret)
        let nextNewline = source.range(of: "\n", range: following)
        let lineEnd = nextNewline.location == NSNotFound ? source.length : nextNewline.location
        let suffix = source.substring(with: NSRange(location: caret, length: lineEnd - caret))
        guard suffix.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }

        let caretProbe = NSRange(location: caret - 1, length: 1)
        guard !protectedRanges.contains(where: {
            NSIntersectionRange($0, caretProbe).length > 0
        }) else { return nil }
        for protectedRange in protectedRanges where protectedRange.location < caret {
            if NSMaxRange(protectedRange) > start {
                start = max(start, NSMaxRange(protectedRange))
            }
        }
        guard start < caret else { return nil }

        let composedRange = source.rangeOfComposedCharacterSequence(at: min(start, source.length - 1))
        if composedRange.location < start {
            start = NSMaxRange(composedRange)
        }
        let previousIsWhitespace = start == 0 || Unicode.Scalar(source.character(at: start - 1)).map {
            CharacterSet.whitespacesAndNewlines.contains($0)
        } == true
        if start > 0,
           start < caret,
           !previousIsWhitespace {
            let boundary = source.rangeOfCharacter(
                from: .whitespacesAndNewlines,
                range: NSRange(location: start, length: caret - start)
            )
            if boundary.location != NSNotFound {
                start = NSMaxRange(boundary)
            }
        }
        guard start < caret else { return nil }

        let range = NSRange(location: start, length: caret - start)
        let context = source.substring(with: range)
        let meaningful = context.trimmingCharacters(in: .whitespacesAndNewlines)
        guard meaningful.count >= 8, wordCount(in: meaningful) >= 2 else { return nil }
        return EditorFlowProseContext(range: range, text: context)
    }

    private static func wordCount(in text: String) -> Int {
        var count = 0
        text.enumerateSubstrings(
            in: text.startIndex..<text.endIndex,
            options: [.byWords, .substringNotRequired]
        ) { _, _, _, _ in
            count += 1
        }
        return count
    }
}


private struct EditorFlowCuePalette {
    /// The key cap's fill: `surf3`, like every reference key cap.
    let surface: NSColor
    let editorBackground: NSColor
    let primaryText: NSColor
    let secondaryText: NSColor
    let ghostText: NSColor
    let accent: NSColor
    let isDark: Bool

    static func themed(_ theme: AppTheme) -> EditorFlowCuePalette {
        EditorFlowCuePalette(
            surface: NSColor(theme.insetFillColor),
            editorBackground: NSColor(hex: theme.background),
            primaryText: NSColor(theme.foregroundColor),
            secondaryText: NSColor(theme.mutedForegroundColor),
            ghostText: NSColor(hex: AppTheme.blendHex(
                theme.foreground,
                toward: theme.accent,
                amount: theme.isDark ? 0.42 : 0.54
            )),
            accent: NSColor(hex: theme.accent),
            isDark: theme.isDark
        )
    }

    static let native = EditorFlowCuePalette(
        surface: .windowBackgroundColor,
        editorBackground: .textBackgroundColor,
        primaryText: .labelColor,
        secondaryText: .secondaryLabelColor,
        ghostText: .tertiaryLabelColor,
        accent: .controlAccentColor,
        isDark: false
    )
}

enum EditorFlowSettlementHighlight {
    static let peakTime: TimeInterval = 0.22
    static let duration: TimeInterval = 1

    static func strength(
        elapsed: TimeInterval,
        isDark: Bool,
        increaseContrast: Bool,
        reduceMotion: Bool
    ) -> CGFloat {
        let persistent: CGFloat
        if increaseContrast {
            persistent = isDark ? 0.34 : 0.28
        } else {
            persistent = isDark ? 0.24 : 0.18
        }
        guard !reduceMotion else { return persistent }

        let peak: CGFloat = isDark ? 0.44 : 0.34
        let elapsed = max(0, elapsed)
        guard elapsed < duration else { return persistent }
        if elapsed <= peakTime {
            return persistent + ((peak - persistent) * smoothstep(elapsed / peakTime))
        }
        let fallingProgress = (elapsed - peakTime) / (duration - peakTime)
        return peak + ((persistent - peak) * smoothstep(fallingProgress))
    }

    static func color(
        background: NSColor,
        accent: NSColor,
        elapsed: TimeInterval,
        isDark: Bool,
        increaseContrast: Bool,
        reduceMotion: Bool
    ) -> NSColor {
        let amount = strength(
            elapsed: elapsed,
            isDark: isDark,
            increaseContrast: increaseContrast,
            reduceMotion: reduceMotion
        )
        return background.blended(withFraction: amount, of: accent) ?? background
    }

    private static func smoothstep(_ progress: TimeInterval) -> CGFloat {
        let value = CGFloat(min(1, max(0, progress)))
        return value * value * (3 - (2 * value))
    }
}

struct EditorFlowCheckSnapshot: Equatable {
    let documentID: String
    let revision: Int
    let checkedText: String
    let checkedRange: NSRange
    let selectedRange: NSRange
    let caretUTF16Offset: Int
    let options: EditorTextCheckingOptions
    let sourceMode: FlowSourceMode
    let coversWholeCurrentSentence: Bool
    let offersSentenceBatch: Bool
    let checksCompletedStructuralSentence: Bool
    let requestsAutocompleteAfterClear: Bool
}

struct EditorFlowCorrectionCandidate: Equatable {
    let range: NSRange
    let replacementText: String
    let kind: EditorFlowCorrectionKind
}

struct EditorFlowAlternativeCandidate: Equatable {
    let range: NSRange
    let replacementTexts: [String]
    let kind: EditorFlowCorrectionKind
}

struct EditorFlowSpellingCandidateLookup: Equatable {
    let range: NSRange
    let primaryReplacement: String?
}

struct EditorFlowDetectedIssue: Equatable {
    let range: NSRange
    let kind: EditorFlowCorrectionKind
    let hasPreciseRange: Bool
}

enum EditorFlowCorrectionResolver {
    static let maximumValidatedAlternatives = 3
    static let maximumSpellingCandidateLookupCount = 8
    static let maximumRawSpellingCandidateResultCount = 16

    static func concreteCorrections(
        in text: String,
        caretUTF16Offset: Int,
        results: [NSTextCheckingResult]
    ) -> [EditorFlowCorrectionCandidate] {
        let source = text as NSString
        let sourceLength = source.length
        let candidates = results.flatMap { result -> [EditorFlowCorrectionCandidate] in
            guard result.range.location != NSNotFound,
                  result.range.location >= 0,
                  result.range.length > 0,
                  NSMaxRange(result.range) <= sourceLength,
                  NSMaxRange(result.range) <= caretUTF16Offset
            else { return [] }

            switch result.resultType {
            case .correction, .spelling:
                guard let replacement = concreteReplacement(result.replacementString) else {
                    return []
                }
                return [.init(range: result.range, replacementText: replacement, kind: .spelling)]
            case .grammar:
                return grammarCandidates(from: result, sourceLength: sourceLength)
            default:
                return []
            }
        }

        return candidates
            .filter { candidate in
                let original = (text as NSString).substring(with: candidate.range)
                return original != candidate.replacementText
            }
            .sorted { left, right in
                if left.range.location == right.range.location {
                    if left.range.length == right.range.length {
                        return left.replacementText < right.replacementText
                    }
                    return left.range.length < right.range.length
                }
                return left.range.location < right.range.location
            }
            .reduce(into: []) { unique, candidate in
                if let last = unique.last,
                   last.range == candidate.range,
                   last.replacementText == candidate.replacementText,
                   last.kind == candidate.kind {
                    return
                }
                unique.append(candidate)
            }
    }

    static func spellingCandidateLookups(
        in text: String,
        caretUTF16Offset: Int,
        results: [NSTextCheckingResult]
    ) -> [EditorFlowSpellingCandidateLookup]? {
        let source = text as NSString
        var lookups: [EditorFlowSpellingCandidateLookup] = []
        for result in results {
            guard result.resultType == .spelling || result.resultType == .correction,
                  result.range.location != NSNotFound,
                  result.range.location >= 0,
                  result.range.length > 0,
                  NSMaxRange(result.range) <= source.length,
                  NSMaxRange(result.range) <= caretUTF16Offset
            else { continue }
            let replacement = concreteReplacement(result.replacementString).flatMap {
                $0 == source.substring(with: result.range) ? nil : $0
            }
            if let index = lookups.firstIndex(where: { $0.range == result.range }) {
                if lookups[index].primaryReplacement == nil, let replacement {
                    lookups[index] = EditorFlowSpellingCandidateLookup(
                        range: result.range,
                        primaryReplacement: replacement
                    )
                }
            } else {
                lookups.append(EditorFlowSpellingCandidateLookup(
                    range: result.range,
                    primaryReplacement: replacement
                ))
            }
        }
        let ambiguousLookups = lookups.filter { lookup in
            guard let primary = lookup.primaryReplacement else { return true }
            return lexicalCharacterCount(in: primary)
                < lexicalCharacterCount(in: source.substring(with: lookup.range))
        }
        guard ambiguousLookups.count <= maximumSpellingCandidateLookupCount else { return nil }
        return ambiguousLookups
    }

    static func spellingReviewReplacements(
        in text: String,
        lookup: EditorFlowSpellingCandidateLookup,
        candidateResults: [NSTextCheckingResult]
    ) -> [String] {
        let source = text as NSString
        guard lookup.range.location != NSNotFound,
              lookup.range.location >= 0,
              lookup.range.length > 0,
              NSMaxRange(lookup.range) <= source.length
        else { return [] }
        let original = source.substring(with: lookup.range)
        var replacements: [String] = []
        for replacement in [lookup.primaryReplacement].compactMap({ $0 })
            + candidateResults.prefix(maximumRawSpellingCandidateResultCount).compactMap({ result -> String? in
                guard result.range == lookup.range,
                      let rawReplacement = result.replacementString
                else { return nil }
                let replacement = rawReplacement.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !replacement.isEmpty,
                      !replacement.unicodeScalars.contains(where: {
                        CharacterSet.controlCharacters.contains($0)
                            || CharacterSet.whitespacesAndNewlines.contains($0)
                      })
                else { return nil }
                return replacement
            }) {
            guard replacement != original,
                  !replacements.contains(replacement)
            else { continue }
            replacements.append(replacement)
            if replacements.count == maximumValidatedAlternatives { break }
        }
        return replacements
    }

    static func ambiguousGrammarCorrections(
        in text: String,
        caretUTF16Offset: Int,
        results: [NSTextCheckingResult]
    ) -> [EditorFlowAlternativeCandidate] {
        let source = text as NSString
        return results.flatMap { result -> [EditorFlowAlternativeCandidate] in
            guard result.resultType == .grammar,
                  result.range.location != NSNotFound,
                  result.range.location >= 0,
                  result.range.length > 0,
                  NSMaxRange(result.range) <= source.length,
                  NSMaxRange(result.range) <= caretUTF16Offset
            else { return [] }

            return (result.grammarDetails ?? []).compactMap { detail in
                guard detail[NSGrammarRange] != nil,
                      let corrections = detail[NSGrammarCorrections] as? [String],
                      let range = grammarRange(
                          from: detail,
                          resultRange: result.range,
                          sourceLength: source.length
                      ),
                      NSMaxRange(range) <= caretUTF16Offset
                else {
                    return nil
                }
                let original = source.substring(with: range)
                var uniqueReplacements: [String] = []
                for correction in corrections {
                    guard let replacement = concreteReplacement(correction),
                          replacement != original,
                          !uniqueReplacements.contains(replacement)
                    else { continue }
                    uniqueReplacements.append(replacement)
                    if uniqueReplacements.count == maximumValidatedAlternatives {
                        break
                    }
                }
                guard uniqueReplacements.count > 1 else { return nil }
                return EditorFlowAlternativeCandidate(
                    range: range,
                    replacementTexts: uniqueReplacements,
                    kind: .grammar
                )
            }
        }
    }

    static func detectedIssues(
        in text: String,
        caretUTF16Offset: Int,
        results: [NSTextCheckingResult],
        options: EditorTextCheckingOptions
    ) -> [EditorFlowDetectedIssue] {
        let sourceLength = (text as NSString).length
        let issues = results.flatMap { result -> [EditorFlowDetectedIssue] in
            guard result.range.location != NSNotFound,
                  result.range.location >= 0,
                  result.range.length > 0,
                  NSMaxRange(result.range) <= sourceLength,
                  NSMaxRange(result.range) <= caretUTF16Offset
            else { return [] }
            switch result.resultType {
            case .spelling where options.checksSpelling,
                 .correction where options.checksSpelling:
                return [EditorFlowDetectedIssue(
                    range: result.range,
                    kind: .spelling,
                    hasPreciseRange: true
                )]
            case .grammar where options.checksGrammar:
                let details = result.grammarDetails ?? []
                if details.isEmpty {
                    return [EditorFlowDetectedIssue(
                        range: result.range,
                        kind: .grammar,
                        hasPreciseRange: false
                    )]
                }
                var hasInvalidDetail = false
                let detailedIssues: [EditorFlowDetectedIssue] = details.compactMap { detail in
                    guard let range = grammarRange(
                        from: detail,
                        resultRange: result.range,
                        sourceLength: sourceLength
                    ) else {
                        hasInvalidDetail = true
                        return nil
                    }
                    return EditorFlowDetectedIssue(
                        range: range,
                        kind: .grammar,
                        hasPreciseRange: detail[NSGrammarRange] != nil
                    )
                }
                // A malformed or out-of-bounds detail still means Apple found
                // a grammar issue. Keep the enclosing result as imprecise so
                // the repair lane fails closed instead of releasing autocomplete.
                if detailedIssues.isEmpty {
                    return [EditorFlowDetectedIssue(
                        range: result.range,
                        kind: .grammar,
                        hasPreciseRange: false
                    )]
                }
                return hasInvalidDetail
                    ? detailedIssues + [EditorFlowDetectedIssue(
                        range: result.range,
                        kind: .grammar,
                        hasPreciseRange: false
                    )]
                    : detailedIssues
            default:
                return []
            }
        }
        return issues.sorted { left, right in
            if left.range.location == right.range.location {
                return left.range.length < right.range.length
            }
            return left.range.location < right.range.location
        }.reduce(into: []) { unique, issue in
            if let index = unique.firstIndex(where: {
                $0.range == issue.range && $0.kind == issue.kind
            }) {
                if issue.hasPreciseRange && !unique[index].hasPreciseRange {
                    unique[index] = issue
                }
            } else {
                unique.append(issue)
            }
        }
    }

    private static func grammarCandidates(
        from result: NSTextCheckingResult,
        sourceLength: Int
    ) -> [EditorFlowCorrectionCandidate] {
        (result.grammarDetails ?? []).compactMap { detail in
            guard detail[NSGrammarRange] != nil,
                  let corrections = detail[NSGrammarCorrections] as? [String],
                  corrections.count == 1,
                  let replacement = concreteReplacement(corrections[0])
            else { return nil }

            guard let range = grammarRange(
                from: detail,
                resultRange: result.range,
                sourceLength: sourceLength
            ) else { return nil }
            return .init(range: range, replacementText: replacement, kind: .grammar)
        }
    }

    private static func grammarRange(
        from detail: [String: Any],
        resultRange: NSRange,
        sourceLength: Int
    ) -> NSRange? {
        let range: NSRange
        if let value = detail[NSGrammarRange] as? NSValue {
            let relativeRange = value.rangeValue
            guard relativeRange.location != NSNotFound,
                  relativeRange.location >= 0,
                  relativeRange.length > 0,
                  NSMaxRange(relativeRange) <= resultRange.length
            else { return nil }
            range = NSRange(
                location: resultRange.location + relativeRange.location,
                length: relativeRange.length
            )
        } else {
            range = resultRange
        }

        guard range.location >= 0,
              range.length > 0,
              NSMaxRange(range) <= sourceLength
        else { return nil }
        return range
    }

    private static func concreteReplacement(_ replacement: String?) -> String? {
        guard let replacement, !replacement.isEmpty else { return nil }
        return replacement
    }

    private static func lexicalCharacterCount(in value: String) -> Int {
        value.reduce(into: 0) { count, character in
            if character.isLetter || character.isNumber {
                count += 1
            }
        }
    }

}

/// Which text a check covers: the sentence at the caret, as far back as its block starts or 900
/// UTF-16 units. When to check is the pipeline's (`EditorFlowTypingCadence`).
enum EditorFlowCheckPlanner {
    private static let maximumCheckedUTF16Length = 900

    struct Plan: Equatable {
        let range: NSRange
        let coversWholeCurrentSentence: Bool
        let offersSentenceBatch: Bool
        let isBatchSafe: Bool
    }

    static func plan(in text: String, selectedRange: NSRange) -> Plan? {
        let source = text as NSString
        let caret = selectedRange.location + selectedRange.length
        guard selectedRange.length == 0,
              caret > 0,
              caret <= source.length
        else { return nil }

        let paragraphStart = logicalBlockStart(in: source, caret: caret)
        var candidateStart = max(paragraphStart, caret - maximumCheckedUTF16Length)
        if candidateStart > paragraphStart {
            let composedRange = source.rangeOfComposedCharacterSequence(at: candidateStart)
            candidateStart = composedRange.location < candidateStart
                ? NSMaxRange(composedRange)
                : candidateStart
            while candidateStart < caret {
                guard let scalar = UnicodeScalar(source.character(at: candidateStart)),
                      !CharacterSet.whitespacesAndNewlines.contains(scalar),
                      !CharacterSet.punctuationCharacters.contains(scalar)
                else { break }
                candidateStart = NSMaxRange(source.rangeOfComposedCharacterSequence(
                    at: candidateStart
                ))
            }
            while candidateStart < caret,
                  let scalar = UnicodeScalar(source.character(at: candidateStart)),
                  CharacterSet.whitespacesAndNewlines.contains(scalar) {
                candidateStart += 1
            }
        }
        let boundedRange = NSRange(location: candidateStart, length: caret - candidateStart)
        let range = trimmingTrailingWhitespace(
            from: latestSentenceRange(in: source, boundedRange: boundedRange),
            in: source
        )
        guard range.length > 0 else { return nil }
        let sentenceStartsAtArtificialLimit = candidateStart > paragraphStart
            && range.location == candidateStart
        let coversWholeCurrentSentence = !sentenceStartsAtArtificialLimit
        let isBatchSafe = coversWholeCurrentSentence
            && !containsAmbiguousInternalTerminal(in: source, range: range)

        return Plan(
            range: range,
            coversWholeCurrentSentence: coversWholeCurrentSentence,
            offersSentenceBatch: isBatchSafe
                && endsAtSentenceBoundary(source, caret: caret),
            isBatchSafe: isBatchSafe
        )
    }

    private static func containsAmbiguousInternalTerminal(
        in source: NSString,
        range: NSRange
    ) -> Bool {
        let terminals = CharacterSet(charactersIn: ".!?。！？")
        let closers = CharacterSet(charactersIn: "\"'”’)]}»›")
        let end = NSMaxRange(range)
        var index = range.location
        while index < end - 1 {
            guard let scalar = UnicodeScalar(source.character(at: index)),
                  terminals.contains(scalar)
            else {
                index += 1
                continue
            }
            var cursor = index + 1
            while cursor < end,
                  let next = UnicodeScalar(source.character(at: cursor)),
                  terminals.contains(next) {
                cursor += 1
            }
            while cursor < end,
                  let next = UnicodeScalar(source.character(at: cursor)),
                  closers.contains(next) {
                cursor += 1
            }
            guard cursor < end,
                  let separator = UnicodeScalar(source.character(at: cursor)),
                  CharacterSet.whitespacesAndNewlines.contains(separator)
            else {
                index += 1
                continue
            }
            while cursor < end,
                  let whitespace = UnicodeScalar(source.character(at: cursor)),
                  CharacterSet.whitespacesAndNewlines.contains(whitespace) {
                cursor += 1
            }
            if cursor < end { return true }
            index += 1
        }
        return false
    }

    private static func latestSentenceRange(
        in source: NSString,
        boundedRange: NSRange
    ) -> NSRange {
        let excerpt = source.substring(with: boundedRange)
        let excerptNSString = excerpt as NSString
        var probe = excerptNSString.length - 1
        while probe >= 0,
              let scalar = UnicodeScalar(excerptNSString.character(at: probe)),
              CharacterSet.whitespacesAndNewlines.contains(scalar) {
            probe -= 1
        }
        guard probe >= 0 else { return boundedRange }

        // Foundation treats every hard line break as a sentence boundary. A
        // same-length shadow keeps the returned UTF-16 ranges authoritative
        // while allowing visually hard-wrapped prose to remain one sentence.
        let sentenceShadow = NSMutableString(string: excerpt)
        for offset in 0..<sentenceShadow.length {
            let value = sentenceShadow.character(at: offset)
            if value == 0x0A || value == 0x0D {
                sentenceShadow.replaceCharacters(
                    in: NSRange(location: offset, length: 1),
                    with: " "
                )
            }
        }
        let shadow = sentenceShadow as String
        var latest = NSRange(location: 0, length: excerptNSString.length)
        shadow.enumerateSubstrings(
            in: shadow.startIndex..<shadow.endIndex,
            options: [.bySentences, .substringNotRequired]
        ) { _, substringRange, _, stop in
            let localRange = NSRange(substringRange, in: shadow)
            if probe >= localRange.location && probe < NSMaxRange(localRange) {
                latest = localRange
                stop = true
            }
        }
        return NSRange(
            location: boundedRange.location + latest.location,
            length: latest.length
        )
    }

    private static func logicalBlockStart(in source: NSString, caret: Int) -> Int {
        let scanStart = max(0, caret - maximumCheckedUTF16Length - 256)
        var lineEnd = caret
        var isCurrentLine = true
        while lineEnd > scanStart {
            let newline = source.range(
                of: "\n",
                options: .backwards,
                range: NSRange(location: scanStart, length: lineEnd - scanStart)
            )
            let lineStart = newline.location == NSNotFound
                ? scanStart
                : NSMaxRange(newline)
            let line = source.substring(with: NSRange(
                location: lineStart,
                length: lineEnd - lineStart
            )).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty {
                return min(caret, lineEnd + 1)
            }
            if isMarkdownStructuralLine(line) {
                return isCurrentLine
                    ? lineStart
                    : min(caret, lineEnd + 1)
            }
            guard newline.location != NSNotFound else { break }
            lineEnd = newline.location
            isCurrentLine = false
        }
        return 0
    }

    private static func isMarkdownStructuralLine(_ line: String) -> Bool {
        if line.hasPrefix("#") || line.hasPrefix(">")
            || line.hasPrefix("```") || line.hasPrefix("~~~")
            || line == "---" || line == "***" || line == "___" {
            return true
        }
        if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
            return true
        }
        let prefix = line.prefix { $0.isNumber }
        guard !prefix.isEmpty else { return false }
        let suffix = line.dropFirst(prefix.count)
        return suffix.hasPrefix(". ") || suffix.hasPrefix(") ")
    }

    private static func endsAtSentenceBoundary(_ source: NSString, caret: Int) -> Bool {
        guard caret > 0 else { return false }
        var index = caret - 1
        var crossedNewline = false
        while index >= 0,
              let scalar = UnicodeScalar(source.character(at: index)),
              CharacterSet.whitespacesAndNewlines.contains(scalar) {
            crossedNewline = crossedNewline || CharacterSet.newlines.contains(scalar)
            index -= 1
        }
        if crossedNewline { return true }
        let closingDelimiters = CharacterSet(charactersIn: "\"'”’)]}»›")
        while index >= 0,
              let scalar = UnicodeScalar(source.character(at: index)),
              closingDelimiters.contains(scalar) {
            index -= 1
        }
        guard index >= 0, let scalar = UnicodeScalar(source.character(at: index)) else {
            return false
        }
        return ".!?。！？".unicodeScalars.contains(scalar)
    }

    private static func trimmingTrailingWhitespace(
        from range: NSRange,
        in source: NSString
    ) -> NSRange {
        var upperBound = NSMaxRange(range)
        while upperBound > range.location,
              let scalar = UnicodeScalar(source.character(at: upperBound - 1)),
              CharacterSet.whitespacesAndNewlines.contains(scalar) {
            upperBound -= 1
        }
        return NSRange(location: range.location, length: upperBound - range.location)
    }
}

/// Apple's suggestions for one misspelled word.
struct EditorFlowSpellingSuggestions: Equatable, Sendable {
    /// The word AppKit's autocorrection would choose, or nil.
    let autocorrection: String?
    /// Apple's spelling guesses, best first.
    let guesses: [String]
}

struct EditorFlowCheckingClient {
    typealias Completion = ([NSTextCheckingResult], NSOrthography?) -> Void
    typealias CandidateCompletion = ([NSTextCheckingResult]) -> Void
    typealias Request = (
        _ text: String,
        _ range: NSRange,
        _ checkingTypes: NSTextCheckingTypes,
        _ documentTag: Int,
        _ completion: @escaping Completion
    ) -> Void
    typealias CandidateRequest = (
        _ text: String,
        _ selectedRange: NSRange,
        _ checkingTypes: NSTextCheckingTypes,
        _ documentTag: Int,
        _ completion: @escaping CandidateCompletion
    ) -> Void
    /// What Apple has for the misspelled word at `wordRange`, for text in `language`: the word its
    /// autocorrection would put in its place (nil when it would leave the word alone, often a name
    /// or a term) and its spelling guesses.
    typealias CorrectionRequest = (
        _ text: String,
        _ wordRange: NSRange,
        _ language: String,
        _ documentTag: Int,
        _ completion: @escaping (EditorFlowSpellingSuggestions) -> Void
    ) -> Void

    let request: Request
    let requestCandidates: CandidateRequest
    let requestCorrection: CorrectionRequest

    init(
        _ request: @escaping Request,
        requestCandidates: @escaping CandidateRequest = { _, _, _, _, completion in
            completion([])
        },
        requestCorrection: @escaping CorrectionRequest = { _, _, _, _, completion in
            completion(EditorFlowSpellingSuggestions(autocorrection: nil, guesses: []))
        }
    ) {
        self.request = request
        self.requestCandidates = requestCandidates
        self.requestCorrection = requestCorrection
    }

    /// Where Apple's autocorrection is asked, one word at a time and off the main thread: the call
    /// waits for the spell server (about 2 ms a word).
    private static let correctionQueue = DispatchQueue(
        label: "Monknot.Flow.SpellingCorrection",
        qos: .userInitiated
    )

    static let system = EditorFlowCheckingClient(
        { text, range, checkingTypes, documentTag, completion in
            NSSpellChecker.shared.requestChecking(
                of: text,
                range: range,
                types: checkingTypes,
                options: nil,
                inSpellDocumentWithTag: documentTag
            ) { _, results, orthography, _ in
                completion(
                    keepingWordsOfThePreferredVariant(results, in: text, orthography: orthography, documentTag: documentTag),
                    orthography
                )
            }
        },
        // The guesses come from `requestCorrection`: the touch bar's candidates, which this would
        // ask for, include completions of the word ("dichotomy" for "dich").
        requestCandidates: { _, _, _, _, completion in
            completion([])
        },
        requestCorrection: { text, range, language, documentTag, completion in
            // The choice AppKit's own autocorrection makes ("careful" for "carefull", where the
            // guesses offer "carefully" too), and Apple's spelling guesses, in the writer's own
            // variant of the language.
            // https://developer.apple.com/documentation/appkit/nsspellchecker/correction(forwordrange:in:language:inspelldocumentwithtag:)
            // https://developer.apple.com/documentation/appkit/nsspellchecker/guesses(forwordrange:in:language:inspelldocumenttag:)
            EditorFlowCheckingClient.correctionQueue.async {
                let variant = preferredVariant(of: language)
                let checker = NSSpellChecker.shared
                completion(EditorFlowSpellingSuggestions(
                    autocorrection: checker.correction(
                        forWordRange: range,
                        in: text,
                        language: variant,
                        inSpellDocumentWithTag: documentTag
                    ),
                    guesses: checker.guesses(
                        forWordRange: range,
                        in: text,
                        language: variant,
                        inSpellDocumentWithTag: documentTag
                    ) ?? []
                ))
            }
        }
    )

    /// The writer's own variant of `language` ("en_GB" for "en"), from their spelling languages in
    /// System Settings, or `language` itself.
    static func preferredVariant(of language: String) -> String {
        let code = Locale(identifier: language).language.languageCode?.identifier ?? language
        return NSSpellChecker.shared.userPreferredLanguages.first {
            (Locale(identifier: $0).language.languageCode?.identifier ?? $0) == code
        } ?? language
    }

    /// Apple's results without the misspellings of words the writer's own variant of the language
    /// spells that way. The checker identifies a sentence's language as "en" and checks it with
    /// American spelling even when the writer's spelling language is British English, so it flags
    /// "colour", "realise" and "optimise", which Flow would then "fix" ("optimise" to "optimism").
    /// Each flagged word is asked again in the writer's variant (about 0.1 ms a word).
    /// https://developer.apple.com/documentation/appkit/nsspellchecker/checkspelling(of:startingat:language:wrap:inspelldocumentwithtag:wordcount:)
    static func keepingWordsOfThePreferredVariant(
        _ results: [NSTextCheckingResult],
        in text: String,
        orthography: NSOrthography?,
        documentTag: Int
    ) -> [NSTextCheckingResult] {
        guard let language = orthography?.dominantLanguage, !language.isEmpty else { return results }
        let variant = preferredVariant(of: language)
        guard variant != language else { return results }
        let source = text as NSString
        func spellsCorrectly(_ word: String) -> Bool {
            NSSpellChecker.shared.checkSpelling(
                of: word,
                startingAt: 0,
                language: variant,
                wrap: false,
                inSpellDocumentWithTag: documentTag,
                wordCount: nil
            ).location == NSNotFound
        }
        return results.filter { result in
            guard result.resultType == .spelling || result.resultType == .correction,
                  result.range.location != NSNotFound,
                  NSMaxRange(result.range) <= source.length
            else { return true }
            let word = source.substring(with: result.range)
            guard spellsCorrectly(word) else { return true }
            // A correction of a word spelled right ("Their" to "They're") is a grammar fix; one to
            // a spelling the variant does not use ("colour" to "color") is not a fix at all.
            guard result.resultType == .correction, let replacement = result.replacementString else { return false }
            return spellsCorrectly(replacement)
        }
    }
}

enum MarkdownTextEditorCommand: Equatable {
    case paragraph
    case heading(level: Int)
    case bold
    case italic
    case quote
    case code
    case link
    case bulletList
    case numberedList
    case taskList
    case image
    case horizontalRule
}

struct MarkdownEditorSelectionSnapshot: Equatable {
    let documentID: String
    let revision: Int
    let selectedRange: NSRange
    let selectedMarkdown: String

    var caretUTF16Offset: Int {
        selectedRange.location + selectedRange.length
    }
}

struct MarkdownEditorLinkRequest: Equatable {
    let documentID: String
    let revision: Int
    let link: MarkdownWorkspaceLink
}

struct MarkdownImagePasteRequest {
    let documentID: String
    let revision: Int
    let sourceText: String
    let selectedRange: NSRange
    let image: NSImage
    private let insertion: (String) -> Bool

    init(
        documentID: String,
        revision: Int,
        sourceText: String,
        selectedRange: NSRange,
        image: NSImage,
        insertion: @escaping (String) -> Bool
    ) {
        self.documentID = documentID
        self.revision = revision
        self.sourceText = sourceText
        self.selectedRange = selectedRange
        self.image = image
        self.insertion = insertion
    }

    @MainActor
    @discardableResult
    func insertMarkdown(_ markdown: String) -> Bool {
        insertion(markdown)
    }
}

struct MarkdownFileDropRequest {
    let documentID: String
    let revision: Int
    let sourceText: String
    let insertionRange: NSRange
    let urls: [URL]
    private let insertion: (String) -> Bool

    init(
        documentID: String,
        revision: Int,
        sourceText: String,
        insertionRange: NSRange,
        urls: [URL],
        insertion: @escaping (String) -> Bool
    ) {
        self.documentID = documentID
        self.revision = revision
        self.sourceText = sourceText
        self.insertionRange = insertionRange
        self.urls = urls
        self.insertion = insertion
    }

    @MainActor
    @discardableResult
    func insertMarkdown(_ markdown: String) -> Bool {
        insertion(markdown)
    }
}

struct MarkdownTextEditor: FillingViewRepresentable {
    let documentID: String
    @Binding var text: String
    let theme: AppTheme
    let fontSize: CGFloat
    let zoomScale: Double
    let contentWidthPercent: Double
    let fontSmoothing: Bool
    let textCheckingOptions: EditorTextCheckingOptions
    let scrollPosition: DocumentScrollPosition?
    let textSelection: DocumentTextSelection?
    let syncScrollEnabled: Bool
    let syncScrollTargetLine: Int?
    /// The line to show at the top when the editor is created for a document already on screen
    /// (Source, Preview or split changed). A saved offset was measured at another pane width.
    let openingTopLine: Int?
    @Binding var sourceLocation: MarkdownSourceLocation?
    @Binding var searchState: DocumentSearchState
    let searchOptions: MonknotSearchOptions
    let onScrollPositionChange: (DocumentScrollPosition) -> Void
    let onVisibleTopLineChange: ((Int) -> Void)?
    let markdownShortcutsEnabled: Bool
    let flowSourceMode: FlowSourceMode?
    let wikilinkDocuments: [WorkspaceDocument]
    let onSelectionChange: ((MarkdownEditorSelectionSnapshot) -> Void)?
    let onOpenLink: ((MarkdownEditorLinkRequest) -> Void)?
    let onInspectLinks: (() -> Void)?
    let onImagePasteRequest: ((MarkdownImagePasteRequest) -> Void)?
    let onFileDropRequest: ((MarkdownFileDropRequest) -> Void)?
    let onWritingToolsTextCommit: ((String, String) -> Void)?
    let onWritingToolsStateChange: ((String, Bool) -> Bool)?
    /// Set when Preview asked for Writing Tools (Edit › Show Writing Tools…): the editor opens them
    /// once it has keyboard focus, then clears the request.
    @Binding var writingToolsRequested: Bool

    init(
        documentID: String,
        text: Binding<String>,
        theme: AppTheme,
        fontSize: CGFloat,
        zoomScale: Double,
        contentWidthPercent: Double,
        fontSmoothing: Bool,
        textCheckingOptions: EditorTextCheckingOptions = .defaultValue,
        scrollPosition: DocumentScrollPosition?,
        textSelection: DocumentTextSelection? = nil,
        sourceLocation: Binding<MarkdownSourceLocation?>,
        searchState: Binding<DocumentSearchState>,
        searchOptions: MonknotSearchOptions = MonknotSearchOptions(),
        onScrollPositionChange: @escaping (DocumentScrollPosition) -> Void,
        syncScrollEnabled: Bool = false,
        syncScrollTargetLine: Int? = nil,
        openingTopLine: Int? = nil,
        onVisibleTopLineChange: ((Int) -> Void)? = nil,
        markdownShortcutsEnabled: Bool = false,
        flowSourceMode: FlowSourceMode? = nil,
        wikilinkDocuments: [WorkspaceDocument] = [],
        onSelectionChange: ((MarkdownEditorSelectionSnapshot) -> Void)? = nil,
        onOpenLink: ((MarkdownEditorLinkRequest) -> Void)? = nil,
        onInspectLinks: (() -> Void)? = nil,
        onImagePasteRequest: ((MarkdownImagePasteRequest) -> Void)? = nil,
        onFileDropRequest: ((MarkdownFileDropRequest) -> Void)? = nil,
        onWritingToolsTextCommit: ((String, String) -> Void)? = nil,
        onWritingToolsStateChange: ((String, Bool) -> Bool)? = nil,
        writingToolsRequested: Binding<Bool> = .constant(false)
    ) {
        self.documentID = documentID
        self._text = text
        self.theme = theme
        self.fontSize = fontSize
        self.zoomScale = zoomScale
        self.contentWidthPercent = contentWidthPercent
        self.fontSmoothing = fontSmoothing
        self.textCheckingOptions = textCheckingOptions
        self.scrollPosition = scrollPosition
        self.textSelection = textSelection
        self.syncScrollEnabled = syncScrollEnabled
        self.syncScrollTargetLine = syncScrollTargetLine
        self.openingTopLine = openingTopLine
        self._sourceLocation = sourceLocation
        self._searchState = searchState
        self.searchOptions = searchOptions
        self.onScrollPositionChange = onScrollPositionChange
        self.onVisibleTopLineChange = onVisibleTopLineChange
        self.markdownShortcutsEnabled = markdownShortcutsEnabled
        self.flowSourceMode = flowSourceMode
        self.wikilinkDocuments = wikilinkDocuments
        self.onSelectionChange = onSelectionChange
        self.onOpenLink = onOpenLink
        self.onInspectLinks = onInspectLinks
        self.onImagePasteRequest = onImagePasteRequest
        self.onFileDropRequest = onFileDropRequest
        self.onWritingToolsTextCommit = onWritingToolsTextCommit
        self.onWritingToolsStateChange = onWritingToolsStateChange
        self._writingToolsRequested = writingToolsRequested
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        MonknotScrollbarStyle.applyDocument(to: scrollView)

        let textView = MarkdownNSTextView()
        textView.identifier = .monknotDocumentFocusTarget
        textView.fontSmoothingEnabled = fontSmoothing
        textView.delegate = context.coordinator
        textView.markdownShortcutsEnabled = markdownShortcutsEnabled
        textView.flowSourceMode = flowSourceMode
        textView.commandHandler = { [weak coordinator = context.coordinator] command in
            coordinator?.apply(command) ?? false
        }
        textView.workspaceLinkHandler = { [weak coordinator = context.coordinator] link in
            coordinator?.open(link) ?? false
        }
        textView.inspectLinksHandler = onInspectLinks
        textView.imagePasteHandler = { [weak coordinator = context.coordinator] image in
            coordinator?.requestImagePaste(image) ?? false
        }
        textView.fileDropHandler = onFileDropRequest == nil ? nil : { [weak coordinator = context.coordinator] urls, range in
            coordinator?.requestFileDrop(urls, replacing: range) ?? false
        }
        textView.flowSuggestionAcceptanceHandler = { [weak coordinator = context.coordinator] suggestion in
            coordinator?.acceptFlowSuggestion(suggestion) ?? false
        }
        textView.flowProseSuggestionAcceptanceHandler = { [weak coordinator = context.coordinator] suggestion, nextWordOnly in
            coordinator?.acceptFlowProseSuggestion(
                suggestion,
                nextWordOnly: nextWordOnly
            ) ?? false
        }
        textView.flowSuggestionDismissalHandler = { [weak coordinator = context.coordinator] in
            coordinator?.dismissFlowSuggestion()
        }
        textView.flowSuggestionCancellationHandler = { [weak coordinator = context.coordinator] in
            coordinator?.cancelFlowForFocusLoss()
        }
        textView.flowProseSuggestionCancellationHandler = { [weak coordinator = context.coordinator] in
            coordinator?.cancelProseCompletionForGeometryChange()
        }
        textView.flowSearchHighlightReapplyHandler = { [weak coordinator = context.coordinator, weak textView] in
            guard let textView else { return }
            coordinator?.reapplySearchHighlights(in: textView)
        }
        textView.writingToolsRequestHandler = { [weak coordinator = context.coordinator] in
            coordinator?.requestWritingTools() ?? false
        }
        textView.updateDragTypeRegistration()
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.applyTextChecking(textCheckingOptions)
        textView.applyWritingTools(flowSourceMode, protectedRangesReady: false)
        textView.allowsUndo = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.zoomScale = zoomScale
        textView.contentWidthPercent = contentWidthPercent
        textView.columnFontSize = fontSize
        textView.refreshContentWidthLayout()
        let resolvedFont = font(for: theme, size: fontSize)
        textView.font = resolvedFont
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: scrollView.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        textView.minSize = NSSize(width: 0, height: scrollView.contentSize.height)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)

        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.documentID = documentID
        context.coordinator.onScrollPositionChange = onScrollPositionChange
        context.coordinator.onSelectionChange = onSelectionChange
        context.coordinator.onOpenLink = onOpenLink
        context.coordinator.onImagePasteRequest = onImagePasteRequest
        context.coordinator.onFileDropRequest = onFileDropRequest
        context.coordinator.onWritingToolsTextCommit = onWritingToolsTextCommit
        context.coordinator.onWritingToolsStateChange = onWritingToolsStateChange
        context.coordinator.configureFlow(mode: flowSourceMode, options: textCheckingOptions)
        context.coordinator.attach(to: scrollView)
        context.coordinator.ignoreSyncScrollLine(syncScrollTargetLine)
        applyTheme(theme, to: textView, in: scrollView)
        context.coordinator.markFontApplied(resolvedFont)
        context.coordinator.markThemeApplied(theme)
        context.coordinator.markFontSmoothingApplied(fontSmoothing)
        context.coordinator.markMarkdownShortcutsApplied(markdownShortcutsEnabled)
        context.coordinator.applySyntaxHighlighting(
            enabled: markdownShortcutsEnabled,
            theme: theme,
            font: resolvedFont,
            in: textView
        )

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = context.coordinator.textView else { return }
        let didChangeDocument = context.coordinator.prepareForDocument(documentID, in: scrollView)
        context.coordinator.onScrollPositionChange = onScrollPositionChange
        context.coordinator.onVisibleTopLineChange = onVisibleTopLineChange
        context.coordinator.onSelectionChange = onSelectionChange
        context.coordinator.onOpenLink = onOpenLink
        context.coordinator.onImagePasteRequest = onImagePasteRequest
        context.coordinator.onFileDropRequest = onFileDropRequest
        context.coordinator.onWritingToolsTextCommit = onWritingToolsTextCommit
        context.coordinator.onWritingToolsStateChange = onWritingToolsStateChange
        textView.flowSourceMode = flowSourceMode
        context.coordinator.configureFlow(mode: flowSourceMode, options: textCheckingOptions)
        textView.inspectLinksHandler = onInspectLinks
        textView.fileDropHandler = onFileDropRequest == nil ? nil : { [weak coordinator = context.coordinator] urls, range in
            coordinator?.requestFileDrop(urls, replacing: range) ?? false
        }
        textView.updateDragTypeRegistration()
        context.coordinator.syncScrollEnabled = syncScrollEnabled
        let visibleOrigin = scrollView.contentView.bounds.origin

        if !context.coordinator.isWritingToolsActive, context.coordinator.nativeText(of: textView) != text {
            let selectedRanges = didChangeDocument ? [] : textView.selectedRanges
            textView.string = text
            if selectedRanges.isEmpty {
                textView.setSelectedRange(NSRange(location: 0, length: 0))
            } else {
                textView.selectedRanges = selectedRanges
            }
            context.coordinator.externalTextDidChange()
        }
        if context.coordinator.isWritingToolsActive {
            return
        }
        context.coordinator.restoreSelectionIfNeeded(textSelection, in: textView)

        let resolvedFont = font(for: theme, size: fontSize)
        if context.coordinator.shouldApplyFont(resolvedFont) {
            textView.font = resolvedFont
            textView.invalidateFlowPresentationForGeometryChange()
        }
        textView.zoomScale = zoomScale
        textView.contentWidthPercent = contentWidthPercent
        textView.columnFontSize = fontSize
        if context.coordinator.shouldApplyFontSmoothing(fontSmoothing) {
            textView.fontSmoothingEnabled = fontSmoothing
        }
        textView.applyTextChecking(textCheckingOptions)
        context.coordinator.refreshNativeFlowAvailability()
        if context.coordinator.shouldApplyMarkdownShortcuts(markdownShortcutsEnabled) {
            textView.markdownShortcutsEnabled = markdownShortcutsEnabled
        }
        textView.wikilinkDocuments = wikilinkDocuments
        if context.coordinator.shouldApplyTheme(theme) {
            applyTheme(theme, to: textView, in: scrollView)
        }

        context.coordinator.applySyntaxHighlighting(
            enabled: markdownShortcutsEnabled,
            theme: theme,
            font: resolvedFont,
            in: textView
        )

        if context.coordinator.needsScrollRestore(for: documentID) {
            // Also true for a freshly created editor (a mode switch or split toggle rebuilds it).
            context.coordinator.restoreDocumentScrollPosition(
                scrollPosition?.point ?? .zero,
                openingTopLine: openingTopLine,
                for: documentID
            )
        } else if scrollView.contentView.bounds.origin != visibleOrigin {
            // Undo only a shift this update caused; re-setting an unchanged origin cancels animated scrolls.
            context.coordinator.restoreScrollPosition(visibleOrigin, in: scrollView, shouldPublish: false)
        }

        if let sourceLocation {
            context.coordinator.navigate(to: sourceLocation, in: textView)
            DispatchQueue.main.async {
                self.sourceLocation = nil
            }
        }

        context.coordinator.applySyncScrollTargetLine(syncScrollTargetLine, in: textView, scrollView: scrollView)

        if writingToolsRequested {
            DispatchQueue.main.async {
                self.writingToolsRequested = false
            }
            context.coordinator.requestWritingToolsOnceFocused()
        }

        let searchResult = context.coordinator.applySearch(
            searchState,
            options: searchOptions,
            theme: theme,
            in: textView
        )
        if DocumentSearchResult(
            currentIndex: searchState.currentIndex,
            totalCount: searchState.totalCount
        ) != searchResult {
            DispatchQueue.main.async {
                self.searchState.updateResult(searchResult)
            }
        }
        context.coordinator.publishSelection()
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.publishCurrentScrollPosition()
        coordinator.publishSelection()
        coordinator.detach()
        coordinator.textView?.delegate = nil
        coordinator.textView?.commandHandler = nil
        coordinator.textView?.workspaceLinkHandler = nil
        coordinator.textView?.inspectLinksHandler = nil
        coordinator.textView?.imagePasteHandler = nil
        coordinator.textView?.fileDropHandler = nil
        coordinator.textView?.flowSuggestionAcceptanceHandler = nil
        coordinator.textView?.flowProseSuggestionAcceptanceHandler = nil
        coordinator.textView?.flowSuggestionDismissalHandler = nil
        coordinator.textView?.flowSuggestionCancellationHandler = nil
        coordinator.textView?.flowProseSuggestionCancellationHandler = nil
        coordinator.textView?.flowSearchHighlightReapplyHandler = nil
        coordinator.textView?.writingToolsRequestHandler = nil
        coordinator.cancelFlowSuggestion()
        coordinator.textView?.tearDownFlowPresentation()
        coordinator.textView = nil
    }

    private func applyTheme(_ theme: AppTheme, to textView: MarkdownNSTextView, in scrollView: NSScrollView) {
        let background = NSColor(hex: theme.background)
        textView.backgroundColor = background
        scrollView.backgroundColor = background
        textView.textColor = NSColor(hex: theme.foreground)
        textView.insertionPointColor = NSColor(hex: theme.cursor)
        // The document's thumb takes the theme's ink, like every scroll thumb (design.md §5.7).
        MonknotScrollbarStyle.applyDocument(to: scrollView, thumbColor: MonknotScrollbarStyle.thumbColor(for: theme))
        textView.flowCuePalette = .themed(theme)
        textView.selectedTextAttributes = [
            .backgroundColor: NSColor(hex: theme.selectionBackground),
            .foregroundColor: NSColor(hex: theme.selectionForeground)
        ]
    }

    private func font(for theme: AppTheme, size: CGFloat) -> NSFont {
        if let codeFontName = theme.codeFontName, let font = NSFont(name: codeFontName, size: size) {
            return font
        }

        return .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    final class Coordinator: NSObject, NSTextViewDelegate, NSLayoutManagerDelegate {
        @Binding private var text: String
        /// Writing assistance (Flow) over this text view; this coordinator is its host.
        private let flow: EditorFlowPipeline
        private let flowFocusValidator: (MarkdownNSTextView) -> Bool
        private let writingToolsAvailability: () -> Bool
        private let writingToolsPresenter: (MarkdownNSTextView) -> Void
        weak var textView: MarkdownNSTextView? {
            didSet { observeTextStorage(of: textView) }
        }
        /// Counts character edits in the text view's storage. It is fed by AppKit's own processing
        /// notification, so it also sees edits that bypass `textDidChange`, and answers "has the
        /// text changed?" without comparing whole documents.
        private(set) var storageEditCount = 0
        private weak var observedTextStorage: NSTextStorage?
        private var nativeTextCache: (editCount: Int, utf16Length: Int, text: String)?
        /// The editor's own undo history. It is emptied when the editor shows another document or
        /// its text is replaced from outside it, as by a reload from disk: undoing an earlier edit
        /// there would change text the edit was never made in.
        private let textUndoManager = UndoManager()
        var documentID: String?
        var onScrollPositionChange: (DocumentScrollPosition) -> Void = { _ in }
        var onVisibleTopLineChange: ((Int) -> Void)?
        var onSelectionChange: ((MarkdownEditorSelectionSnapshot) -> Void)?
        var onOpenLink: ((MarkdownEditorLinkRequest) -> Void)?
        var onImagePasteRequest: ((MarkdownImagePasteRequest) -> Void)?
        var onFileDropRequest: ((MarkdownFileDropRequest) -> Void)?
        var onWritingToolsTextCommit: ((String, String) -> Void)?
        var onWritingToolsStateChange: ((String, Bool) -> Bool)?
        #if DEBUG || MONKNOT_FLOW_DIAGNOSTICS
        var flowDiagnosticsHandler: ((EditorFlowDiagnosticEvent) -> Void)?
        #endif
        var syncScrollEnabled = false
        private var lastNavigatedLocation: MarkdownSourceLocation?
        private var searchMatches: [NSRange] = []
        private var lastSearchQuery = ""
        private var lastSearchOptions = MonknotSearchOptions()
        private var lastSearchedText = ""
        private var lastNavigationSerial = 0
        private var currentMatchIndex = 0
        private var lastHighlightTheme: SearchHighlightTheme?
        private weak var scrollView: NSScrollView?
        private var lastPublishedScrollPosition: DocumentScrollPosition?
        private var lastPublishedTopLine: Int?
        private var lastAppliedSyncScrollLine: Int?
        private var isRestoringScrollPosition = false
        private var lastAppliedFontName: String?
        private var lastAppliedFontSize: CGFloat?
        private var lastAppliedTheme: AppTheme?
        private var lastAppliedFontSmoothing: Bool?
        private var lastAppliedMarkdownShortcuts: Bool?
        private var lastSyntaxEditCount: Int?
        /// Range of the single character edit made since the last styling pass, if there was exactly one.
        private var pendingSyntaxEditRange: NSRange?
        private var lastSyntaxTheme: AppTheme?
        private var lastSyntaxFontName: String?
        private var lastSyntaxFontSize: CGFloat?
        private var lastSyntaxEnabled: Bool?
        private(set) var revision = 0
        private var lastPublishedSelection: MarkdownEditorSelectionSnapshot?
        private var shouldRestoreSelection = true
        private enum PendingScroll {
            case origin(CGPoint)
            case lineTop(NSRange)
        }
        /// A scroll that waits until the scroll view has a size: a freshly created editor has none
        /// until SwiftUI lays it out.
        private var pendingScroll: PendingScroll?
        /// The document whose saved scroll origin has been applied (or requested).
        private var scrollRestoreDocumentID: String?
        private(set) var flowSourceMode: FlowSourceMode?
        private var flowCheckingOptions = EditorTextCheckingOptions.defaultValue
        #if DEBUG || MONKNOT_FLOW_DIAGNOSTICS
        private struct ActiveDiagnosticAttempt {
            let token: Int
            let startedAt: Date
        }
        private var sentenceRepairDiagnosticAttempt: ActiveDiagnosticAttempt?
        private var proseDiagnosticAttempt: ActiveDiagnosticAttempt?
        #endif
        private struct InlinePredictionEditCandidate {
            let sourceRevision: Int
            let sourceUTF16Length: Int
            let insertedRange: NSRange
            let insertedText: String
            let precedingContext: String
            let followingContext: String
            let resultingSelection: NSRange
        }
        private struct InlinePredictionContinuation {
            let revision: Int
            let utf16Length: Int
            let selection: NSRange
        }
        private struct PendingFlowTrailingSpace {
            let suggestion: EditorFlowSuggestion
            let sourceRevision: Int
            let resultingSelection: NSRange
            let rebasedProtectedRanges: [NSRange]
        }
        private struct PendingWritingToolsRangeUpdate {
            let expectedUTF16Length: Int
            let ranges: [NSRange]?
        }
        private struct PendingWritingToolsRequest {
            let documentID: String
            let revision: Int
            let selectedRange: NSRange
        }
        private var pendingInlinePredictionEdit: InlinePredictionEditCandidate?
        private var inlinePredictionContinuation: InlinePredictionContinuation?
        private var pendingFlowAutocompleteIntent = false
        /// The protected ranges past a keystroke that may type what the completion shows.
        private var pendingTypedThroughRanges: [NSRange]?
        private var pendingFlowTrailingSpace: PendingFlowTrailingSpace?
        private var writingToolsDocumentID: String?
        private var writingToolsProtectedRanges: [NSRange]?
        private var pendingWritingToolsRangeUpdate: PendingWritingToolsRangeUpdate?
        private var pendingWritingToolsRequest: PendingWritingToolsRequest?
        var isWritingToolsActive: Bool { writingToolsDocumentID != nil }

        init(
            text: Binding<String>,
            flowCheckingClient: EditorFlowCheckingClient = .system,
            flowProseCompletionService: FlowProseCompletionService = .system,
            flowSentenceRepairService: FlowSentenceRepairService = .system,
            flowProseCompletionDelayNanoseconds: UInt64? = nil,
            flowSentenceRepairDelayNanoseconds: UInt64? = nil,
            flowFixDelayNanoseconds: UInt64? = nil,
            flowCheckingTimeoutNanoseconds: UInt64 = EditorFlowTiming.checkingTimeoutNanoseconds,
            flowCheckDelayNanoseconds: UInt64? = nil,
            protectedRangeProvider: @escaping @Sendable (String, FlowSourceMode) -> [NSRange] = { text, mode in
                FlowProtectedRangeService().protectedRanges(in: text, mode: mode)
            },
            flowFocusValidator: @escaping (MarkdownNSTextView) -> Bool = { textView in
                guard let window = textView.window else { return false }
                return window.isKeyWindow && window.firstResponder === textView
            },
            writingToolsAvailability: @escaping () -> Bool = {
                guard #available(macOS 15.2, *) else { return false }
                return NSWritingToolsCoordinator.isWritingToolsAvailable
            },
            writingToolsPresenter: @escaping (MarkdownNSTextView) -> Void = { textView in
                guard #available(macOS 15.2, *) else { return }
                textView.showWritingTools(nil)
            }
        ) {
            self._text = text
            self.flow = EditorFlowPipeline(configuration: EditorFlowPipeline.Configuration(
                checkingClient: flowCheckingClient,
                proseCompletionService: flowProseCompletionService,
                sentenceRepairService: flowSentenceRepairService,
                protectedRangeProvider: protectedRangeProvider,
                checkDelayNanoseconds: flowCheckDelayNanoseconds,
                proseCompletionDelayNanoseconds: flowProseCompletionDelayNanoseconds,
                sentenceRepairDelayNanoseconds: flowSentenceRepairDelayNanoseconds,
                fixDelayNanoseconds: flowFixDelayNanoseconds,
                checkingTimeoutNanoseconds: flowCheckingTimeoutNanoseconds
            ))
            self.flowFocusValidator = flowFocusValidator
            self.writingToolsAvailability = writingToolsAvailability
            self.writingToolsPresenter = writingToolsPresenter
            super.init()
            flow.host = self
        }

        func attach(to scrollView: NSScrollView) {
            self.scrollView = scrollView
            scrollView.contentView.postsBoundsChangedNotifications = true
            scrollView.contentView.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(scrollViewBoundsDidChange(_:)),
                name: NSView.boundsDidChangeNotification,
                object: scrollView.contentView
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(clipViewFrameDidChange(_:)),
                name: NSView.frameDidChangeNotification,
                object: scrollView.contentView
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowDidResignKey(_:)),
                name: NSWindow.didResignKeyNotification,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(preferredScrollerStyleDidChange(_:)),
                name: NSScroller.preferredScrollerStyleDidChangeNotification,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(applicationDidResignActive(_:)),
                name: NSApplication.didResignActiveNotification,
                object: NSApp
            )
            NSWorkspace.shared.notificationCenter.addObserver(
                self,
                selector: #selector(accessibilityDisplayOptionsDidChange(_:)),
                name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                object: nil
            )
        }

        private func observeTextStorage(of textView: NSTextView?) {
            let storage = textView?.textStorage
            guard storage !== observedTextStorage else { return }
            if let observedTextStorage {
                for name in [NSTextStorage.willProcessEditingNotification, NSTextStorage.didProcessEditingNotification] {
                    NotificationCenter.default.removeObserver(self, name: name, object: observedTextStorage)
                }
            }
            observedTextStorage = storage
            nativeTextCache = nil
            guard let storage else { return }
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(observedStorageWillProcessEditing(_:)),
                name: NSTextStorage.willProcessEditingNotification,
                object: storage
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(observedStorageDidProcessEditing(_:)),
                name: NSTextStorage.didProcessEditingNotification,
                object: storage
            )
        }

        @objc private func observedStorageDidProcessEditing(_ notification: Notification) {
            guard let storage = notification.object as? NSTextStorage,
                  storage.editedMask.contains(.editedCharacters)
            else { return }
            // One edit since the last styling pass can be restyled locally. After a second edit the
            // recorded range may have shifted, so styling falls back to a full pass.
            pendingSyntaxEditRange = lastSyntaxEditCount == storageEditCount ? storage.editedRange : nil
            storageEditCount &+= 1
        }

        /// Keeps the matches on their words from an edit until the next search, which follows it. Once
        /// the edit is processed its range covers the whole paragraph, so this comes before.
        @objc private func observedStorageWillProcessEditing(_ notification: Notification) {
            guard !searchMatches.isEmpty,
                  let storage = notification.object as? NSTextStorage,
                  storage.editedMask.contains(.editedCharacters)
            else { return }
            lastSearchedText = ""
            let edited = storage.editedRange
            let replacedEnd = NSMaxRange(edited) - storage.changeInLength
            searchMatches = searchMatches.compactMap { match in
                if NSMaxRange(match) <= edited.location { return match }
                guard match.location >= replacedEnd else { return nil }
                return NSRange(location: match.location + storage.changeInLength, length: match.length)
            }
        }

        /// The text view's text as native UTF-8, converted at most once per character edit.
        func nativeText(of textView: NSTextView) -> String {
            guard let storage = textView.textStorage, storage === observedTextStorage else {
                return NativeUTF8Text.copy(of: textView.string)
            }
            if let nativeTextCache,
               nativeTextCache.editCount == storageEditCount,
               nativeTextCache.utf16Length == storage.length {
                return nativeTextCache.text
            }
            let text = NativeUTF8Text.copy(of: storage.mutableString) ?? textView.string
            nativeTextCache = (storageEditCount, storage.length, text)
            return text
        }

        func detach() {
            flow.gate = .blocked
            pendingFlowTrailingSpace = nil
            pendingFlowAutocompleteIntent = false
            finishWritingToolsSessionIfNeeded()
            cancelFlowSuggestion()
            flow.stopProtectedRangeScan()
            pendingInlinePredictionEdit = nil
            inlinePredictionContinuation = nil
            pendingWritingToolsRequest = nil
            flow.suppression = nil
            NotificationCenter.default.removeObserver(self)
            NSWorkspace.shared.notificationCenter.removeObserver(self)
            textView?.layoutManager?.delegate = nil
            // The storage observer went with the others; stop trusting its edit count.
            observedTextStorage = nil
            nativeTextCache = nil
            scrollView = nil
            onSelectionChange = nil
            onOpenLink = nil
            onImagePasteRequest = nil
            onFileDropRequest = nil
            onWritingToolsTextCommit = nil
            onWritingToolsStateChange = nil
        }

        func configureFlow(mode: FlowSourceMode?, options: EditorTextCheckingOptions) {
            guard flowSourceMode != mode || flowCheckingOptions != options else {
                refreshNativeFlowAvailability()
                return
            }
            pendingInlinePredictionEdit = nil
            inlinePredictionContinuation = nil
            pendingWritingToolsRequest = nil
            pendingFlowTrailingSpace = nil
            pendingFlowAutocompleteIntent = false
            flow.forgetDecisions()
            flow.gate = .blocked
            flowSourceMode = mode
            flowCheckingOptions = options
            cancelFlowSuggestion()
            flow.scheduleProtectedRangesRefresh(delayNanoseconds: 0)
            refreshNativeFlowAvailability()
            if mode == nil {
                finishWritingToolsSessionIfNeeded()
            }
        }

        func markFontApplied(_ font: NSFont) {
            lastAppliedFontName = font.fontName
            lastAppliedFontSize = font.pointSize
        }

        func shouldApplyFont(_ font: NSFont) -> Bool {
            let shouldApply = lastAppliedFontName != font.fontName ||
                abs((lastAppliedFontSize ?? -1) - font.pointSize) > 0.001
            guard shouldApply else { return false }
            markFontApplied(font)
            return true
        }

        func markThemeApplied(_ theme: AppTheme) {
            lastAppliedTheme = theme
        }

        func shouldApplyTheme(_ theme: AppTheme) -> Bool {
            guard lastAppliedTheme != theme else { return false }
            markThemeApplied(theme)
            return true
        }

        func markFontSmoothingApplied(_ enabled: Bool) {
            lastAppliedFontSmoothing = enabled
        }

        func shouldApplyFontSmoothing(_ enabled: Bool) -> Bool {
            guard lastAppliedFontSmoothing != enabled else { return false }
            markFontSmoothingApplied(enabled)
            return true
        }

        func markMarkdownShortcutsApplied(_ enabled: Bool) {
            lastAppliedMarkdownShortcuts = enabled
        }

        func shouldApplyMarkdownShortcuts(_ enabled: Bool) -> Bool {
            guard lastAppliedMarkdownShortcuts != enabled else { return false }
            markMarkdownShortcutsApplied(enabled)
            return true
        }

        func prepareForDocument(_ nextDocumentID: String, in scrollView: NSScrollView) -> Bool {
            self.scrollView = scrollView
            guard documentID != nextDocumentID else { return false }

            finishWritingToolsSessionIfNeeded()
            cancelFlowSuggestion()
            publishCurrentScrollPosition()
            publishSelection()
            documentID = nextDocumentID
            textUndoManager.removeAllActions()
            revision += 1
            pendingInlinePredictionEdit = nil
            inlinePredictionContinuation = nil
            pendingFlowTrailingSpace = nil
            pendingWritingToolsRequest = nil
            flow.forgetDecisions()
            flow.gate = .blocked
            flow.scheduleProtectedRangesRefresh(delayNanoseconds: 0)
            lastPublishedSelection = nil
            shouldRestoreSelection = true
            lastPublishedScrollPosition = nil
            lastPublishedTopLine = nil
            lastSyntaxEditCount = nil
            return true
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            textUndoManager
        }

        func externalTextDidChange() {
            textUndoManager.removeAllActions()
            textView?.invalidateFlowSettlement()
            flow.gate = .blocked
            pendingFlowTrailingSpace = nil
            cancelFlowSuggestion()
            pendingWritingToolsRequest = nil
            revision += 1
            pendingInlinePredictionEdit = nil
            inlinePredictionContinuation = nil
            flow.refreshSuppression()
            flow.scheduleProtectedRangesRefresh()
            refreshNativeFlowAvailability()
        }

        func restoreSelectionIfNeeded(
            _ selection: DocumentTextSelection?,
            in textView: NSTextView
        ) {
            guard !isWritingToolsActive, shouldRestoreSelection else { return }
            shouldRestoreSelection = false
            let requestedRange = NSRange(
                location: selection?.location ?? 0,
                length: selection?.length ?? 0
            )
            let range = Self.boundedRange(requestedRange, in: textView.string)
            guard textView.selectedRange() != range else {
                publishSelection()
                return
            }
            textView.setSelectedRange(range)
            textView.scrollRangeToVisible(range)
            lastPublishedSelection = nil
            publishSelection()
        }
        func applySyntaxHighlighting(
            enabled: Bool,
            theme: AppTheme,
            font: NSFont,
            in textView: NSTextView
        ) {
            guard !isWritingToolsActive else { return }
            // Character edits are counted, not compared.
            let editCount = textView.textStorage === observedTextStorage ? storageEditCount : nil
            let styleUnchanged = lastSyntaxTheme == theme &&
                lastSyntaxFontName == font.fontName &&
                abs((lastSyntaxFontSize ?? -1) - font.pointSize) <= 0.001 &&
                lastSyntaxEnabled == enabled
            guard editCount == nil || lastSyntaxEditCount != editCount || !styleUnchanged else { return }

            // A single typed edit restyles only the lines it touched; the syntax patterns never span
            // a line break, so the result matches a full pass without invalidating the whole layout.
            var paragraphs: NSRange?
            if styleUnchanged,
               let editCount,
               let lastSyntaxEditCount,
               editCount == lastSyntaxEditCount &+ 1,
               let editedRange = pendingSyntaxEditRange,
               let storage = textView.textStorage,
               NSMaxRange(editedRange) <= storage.length {
                // A typed or pasted line break moves the rest of its line into a new paragraph
                // that starts right after the edit; reach one character further to restyle it.
                let reach = NSRange(
                    location: editedRange.location,
                    length: min(editedRange.length + 1, storage.length - editedRange.location)
                )
                paragraphs = storage.mutableString.paragraphRange(for: reach)
            }

            MarkdownSyntaxHighlighter.apply(
                textView.string,
                enabled: enabled,
                theme: theme,
                font: font,
                paragraphs: paragraphs,
                to: textView
            )
            lastSyntaxEditCount = editCount
            pendingSyntaxEditRange = nil
            lastSyntaxTheme = theme
            lastSyntaxFontName = font.fontName
            lastSyntaxFontSize = font.pointSize
            lastSyntaxEnabled = enabled
        }

        func applySyncScrollTargetLine(_ line: Int?, in textView: NSTextView, scrollView: NSScrollView) {
            guard !isWritingToolsActive,
                  syncScrollEnabled,
                  let line,
                  line > 0,
                  line != lastAppliedSyncScrollLine
            else { return }

            lastAppliedSyncScrollLine = line
            let offset = MarkdownScrollSync.characterOffset(forLine: line, in: textView.string)
            // Align the line to the top, as the preview does.
            isRestoringScrollPosition = true
            scrollLineToTop(NSRange(location: offset, length: 0))
            isRestoringScrollPosition = false
        }

        func visibleTopLine(in textView: NSTextView, scrollView: NSScrollView) -> Int {
            guard let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer else {
                return 1
            }

            // The first line below the top padding, in container coordinates: the line `.lineTop`
            // scrolls to sits exactly here, so a reported line opens a rebuilt pane where it was.
            let containerPoint = NSPoint(x: 1, y: scrollView.contentView.bounds.origin.y + 1)
            let glyphIndex = layoutManager.glyphIndex(for: containerPoint, in: textContainer)
            let charIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
            return MarkdownScrollSync.lineNumber(forCharacterIndex: charIndex, in: textView.string)
        }

        func restoreScrollPosition(_ point: CGPoint, in scrollView: NSScrollView, shouldPublish: Bool = true) {
            isRestoringScrollPosition = true
            scrollView.contentView.scroll(to: point)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            isRestoringScrollPosition = false

            if shouldPublish {
                publish(DocumentScrollPosition(point))
            }
        }

        /// A rebuilt editor opens at `openingTopLine`; the split-sync line it is handed was set
        /// for an earlier view and would otherwise override it.
        func ignoreSyncScrollLine(_ line: Int?) {
            lastAppliedSyncScrollLine = line
        }

        func needsScrollRestore(for documentID: String) -> Bool {
            scrollRestoreDocumentID != documentID
        }

        func restoreDocumentScrollPosition(_ point: CGPoint, openingTopLine: Int?, for documentID: String) {
            let isNewEditor = scrollRestoreDocumentID == nil
            scrollRestoreDocumentID = documentID
            if isNewEditor, let openingTopLine, let textView {
                let offset = MarkdownScrollSync.characterOffset(forLine: openingTopLine, in: textView.string)
                pendingScroll = .lineTop(NSRange(location: offset, length: 0))
            } else {
                pendingScroll = .origin(point)
            }
            applyPendingScrollIfSized()
        }

        /// Scrolls so the line holding `range` sits where the document's first line does, which
        /// is also the line the outline rail reads as current.
        func scrollLineToTop(_ range: NSRange) {
            pendingScroll = .lineTop(range)
            applyPendingScrollIfSized()
        }

        @objc private func clipViewFrameDidChange(_ notification: Notification) {
            applyPendingScrollIfSized()
        }

        private func applyPendingScrollIfSized() {
            guard let pending = pendingScroll,
                  let scrollView,
                  let textView,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer,
                  scrollView.contentView.bounds.width > 0
            else { return }
            pendingScroll = nil

            switch pending {
            case .origin(let point):
                // Newly assigned text is not laid out yet, so the text view still has the previous
                // height and the clip view would clamp the saved origin to it. Lay out down to the
                // origin first; the clip view then clamps only what is really out of range.
                layoutManager.ensureLayout(
                    forBoundingRect: NSRect(
                        x: 0,
                        y: 0,
                        width: textContainer.size.width,
                        height: point.y + scrollView.contentView.bounds.height
                    ),
                    in: textContainer
                )
                textView.sizeToFit()
                restoreScrollPosition(point, in: scrollView)
            case .lineTop(let range):
                let length = (textView.string as NSString).length
                guard length > 0 else {
                    scrollView.contentView.scroll(to: .zero)
                    scrollView.reflectScrolledClipView(scrollView.contentView)
                    return
                }
                let glyphIndex = layoutManager.glyphIndexForCharacter(at: min(range.location, length - 1))
                layoutManager.ensureLayout(forGlyphRange: NSRange(location: 0, length: glyphIndex + 1))
                textView.sizeToFit()
                // The container's top inset stays above the line, as it does above the first line.
                let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
                scrollView.contentView.scroll(to: NSPoint(x: scrollView.contentView.bounds.origin.x, y: lineRect.minY))
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
        }

        func publishCurrentScrollPosition() {
            guard let scrollView else { return }
            publish(DocumentScrollPosition(scrollView.contentView.bounds.origin))
        }

        @objc private func scrollViewBoundsDidChange(_ notification: Notification) {
            let shouldPublish = !isRestoringScrollPosition
            if let textView, let suggestion = textView.flowSuggestion {
                textView.invalidateRenderedFlowSuggestion()
                if !textView.isFlowSuggestionAnchorVisible(suggestion) {
                    flow.gate = .blocked
                    cancelFlowSuggestion()
                }
            }
            if let textView,
               let suggestion = textView.flowProseSuggestion,
               textView.visibleFlowProseContinuation(
                suggestion.continuation,
                atUTF16Offset: suggestion.caretUTF16Offset
               ) != suggestion.continuation {
                flow.cancelProseCompletion()
                refreshNativeFlowAvailability()
            }
            if shouldPublish {
                publishCurrentScrollPosition()
            }
        }

        @objc private func preferredScrollerStyleDidChange(_ notification: Notification) {
            guard let scrollView else { return }
            MonknotScrollbarStyle.applyDocument(to: scrollView)
        }

        @objc private func windowDidResignKey(_ notification: Notification) {
            guard let window = notification.object as? NSWindow,
                  window === textView?.window
            else { return }
            cancelFlowForFocusLoss()
        }

        @objc private func applicationDidResignActive(_ notification: Notification) {
            cancelFlowForFocusLoss()
        }

        @objc private func accessibilityDisplayOptionsDidChange(_ notification: Notification) {
            textView?.refreshFlowPresentationForAccessibilityOptionsChange()
        }

        func cancelFlowForFocusLoss() {
            flow.gate = .blocked
            pendingFlowTrailingSpace = nil
            pendingFlowAutocompleteIntent = false
            pendingWritingToolsRequest = nil
            pendingInlinePredictionEdit = nil
            inlinePredictionContinuation = nil
            cancelFlowSuggestion(terminalReason: .focusLost)
            refreshNativeFlowAvailability()
        }

        func cancelProseCompletionForGeometryChange() {
            flow.cancelProseCompletion()
            refreshNativeFlowAvailability()
        }

        private func publishVisibleTopLineIfNeeded(in textView: NSTextView, scrollView: NSScrollView) {
            guard !isRestoringScrollPosition else { return }
            let line = visibleTopLine(in: textView, scrollView: scrollView)
            guard line > 0, line != lastPublishedTopLine else { return }
            lastPublishedTopLine = line
            onVisibleTopLineChange?(line)
        }

        private func publish(_ position: DocumentScrollPosition) {
            guard !isWritingToolsActive,
                  documentID != nil,
                  position.isMeaningfullyDifferent(from: lastPublishedScrollPosition)
            else {
                if let textView, let scrollView {
                    publishVisibleTopLineIfNeeded(in: textView, scrollView: scrollView)
                }
                return
            }

            lastPublishedScrollPosition = position
            onScrollPositionChange(position)

            if let textView, let scrollView {
                publishVisibleTopLineIfNeeded(in: textView, scrollView: scrollView)
            }
        }

        func textView(
            _ nativeTextView: NSTextView,
            shouldChangeTextIn affectedCharRange: NSRange,
            replacementString: String?
        ) -> Bool {
            guard let textView = nativeTextView as? MarkdownNSTextView else { return true }
            guard let replacementString else { return true }
            if isWritingToolsActive {
                return prepareWritingToolsRangeUpdate(
                    replacing: affectedCharRange,
                    with: replacementString,
                    in: textView
                )
            }
            pendingFlowTrailingSpace = nil
            pendingInlinePredictionEdit = nil
            pendingFlowAutocompleteIntent = EditorFlowRepairPolicy.isFlowAutocompleteTrigger(replacementString)
            // Typing what a completion shows keeps it on screen; its protected ranges move past
            // the typed text, so taking the rest needs no new scan.
            pendingTypedThroughRanges = affectedCharRange.length == 0
                && textView.flowProseSuggestion != nil
                ? currentProtectedRanges.map {
                    EditorFlowRepairPolicy.rebasedProtectedRanges(
                        $0,
                        insertingAt: affectedCharRange.location,
                        length: (replacementString as NSString).length
                    )
                }
                : nil
            let source = textView.string as NSString
            if replacementString == " ",
               affectedCharRange.length == 0,
               let suggestion = textView.flowSuggestion,
               let protectedRanges = currentProtectedRanges,
               suggestion.matches(
                   documentID: documentID,
                   revision: revision,
                    text: textView.string,
                    selectedRange: affectedCharRange
               ),
               EditorFlowRepairPolicy.editRangeIsOutsideProtectedRanges(
                   affectedCharRange,
                   protectedRanges: protectedRanges
               ),
               affectedCharRange.location == NSMaxRange(suggestion.sentenceRange) {
                pendingFlowTrailingSpace = PendingFlowTrailingSpace(
                    suggestion: suggestion,
                    sourceRevision: revision,
                    resultingSelection: NSRange(
                        location: affectedCharRange.location + 1,
                        length: 0
                    ),
                    rebasedProtectedRanges: EditorFlowRepairPolicy.rebasedProtectedRanges(
                        protectedRanges,
                        insertingAt: affectedCharRange.location,
                        length: 1
                    )
                )
                return true
            }
            guard let mode = flowSourceMode,
                  affectedCharRange.location != NSNotFound,
                  affectedCharRange.length == 0,
                  NSMaxRange(affectedCharRange) <= source.length,
                  Self.isOrdinaryProseInsertion(
                      replacementString,
                      in: source,
                      at: affectedCharRange.location,
                      mode: mode
                  ),
                  textView.selectedRange() == affectedCharRange,
                  !textView.hasMarkedText(),
                  (
                    textView.inlinePredictionType != .no
                        || flowCheckingOptions.inlinePredictions
                        && flowCheckingOptions.onDeviceProseCompletions
                  ),
                  hasTrustedInlinePredictionEligibility(in: textView)
            else {
                inlinePredictionContinuation = nil
                textView.applyInlinePredictionEligibility(false)
                return true
            }

            let replacementLength = (replacementString as NSString).length
            let resultingSelection = NSRange(
                location: affectedCharRange.location + replacementLength,
                length: 0
            )
            guard EditorFlowRepairPolicy.insertionRemainsOutsideProtectedSyntax(
                in: source,
                insertionLocation: affectedCharRange.location,
                replacement: replacementString,
                mode: mode
            ) else {
                inlinePredictionContinuation = nil
                textView.applyInlinePredictionEligibility(false)
                return true
            }
            let contextLength = 32
            let precedingContextRange = NSRange(
                location: max(0, affectedCharRange.location - contextLength),
                length: min(contextLength, affectedCharRange.location)
            )
            let followingContextRange = NSRange(
                location: affectedCharRange.location,
                length: min(contextLength, source.length - affectedCharRange.location)
            )
            pendingInlinePredictionEdit = InlinePredictionEditCandidate(
                sourceRevision: revision,
                sourceUTF16Length: source.length,
                insertedRange: NSRange(
                    location: affectedCharRange.location,
                    length: replacementLength
                ),
                insertedText: replacementString,
                precedingContext: source.substring(with: precedingContextRange),
                followingContext: source.substring(with: followingContextRange),
                resultingSelection: resultingSelection
            )
            return true
        }

        private func prepareWritingToolsRangeUpdate(
            replacing affectedRange: NSRange,
            with replacement: String,
            in textView: NSTextView
        ) -> Bool {
            let sourceLength = (textView.string as NSString).length
            guard affectedRange.location != NSNotFound,
                  affectedRange.location >= 0,
                  affectedRange.length >= 0,
                  NSMaxRange(affectedRange) <= sourceLength
            else {
                pendingWritingToolsRangeUpdate = nil
                writingToolsProtectedRanges = nil
                return false
            }

            let replacementLength = (replacement as NSString).length
            let expectedLength = sourceLength - affectedRange.length + replacementLength
            guard let protectedRanges = writingToolsProtectedRanges else {
                pendingWritingToolsRangeUpdate = nil
                return false
            }

            let affectedUpperBound = NSMaxRange(affectedRange)
            let delta = replacementLength - affectedRange.length
            var rebasedRanges: [NSRange] = []
            rebasedRanges.reserveCapacity(protectedRanges.count)
            for protectedRange in protectedRanges {
                let protectedUpperBound = NSMaxRange(protectedRange)
                if affectedRange.length == 0 {
                    if affectedRange.location <= protectedRange.location {
                        rebasedRanges.append(NSRange(
                            location: protectedRange.location + delta,
                            length: protectedRange.length
                        ))
                    } else if affectedRange.location < protectedUpperBound {
                        pendingWritingToolsRangeUpdate = nil
                        return false
                    } else {
                        rebasedRanges.append(protectedRange)
                    }
                } else if affectedUpperBound <= protectedRange.location {
                    rebasedRanges.append(NSRange(
                        location: protectedRange.location + delta,
                        length: protectedRange.length
                    ))
                } else if affectedRange.location >= protectedUpperBound {
                    rebasedRanges.append(protectedRange)
                } else {
                    pendingWritingToolsRangeUpdate = nil
                    return false
                }
            }
            pendingWritingToolsRangeUpdate = PendingWritingToolsRangeUpdate(
                expectedUTF16Length: expectedLength,
                ranges: rebasedRanges
            )
            return true
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? MarkdownNSTextView else { return }
            let matchingProseRemainder = textView.consumeMatchingFlowProsePrefix(
                documentID: documentID,
                sourceRevision: revision
            )
            if textView.flowSuggestion == nil {
                textView.invalidateFlowSettlement()
            }
            let requestsAutocompleteAfterClear = pendingFlowAutocompleteIntent
            pendingFlowAutocompleteIntent = false
            let typedThroughRanges = pendingTypedThroughRanges
            pendingTypedThroughRanges = nil
            let trailingSpace = pendingFlowTrailingSpace
            pendingFlowTrailingSpace = nil
            let preservesRepair = trailingSpace.map {
                $0.sourceRevision == revision
                    && textView.selectedRange() == $0.resultingSelection
                    && NSMaxRange($0.suggestion.sentenceRange) < (textView.string as NSString).length
                    && (textView.string as NSString).substring(with: $0.suggestion.sentenceRange)
                        == $0.suggestion.originalSentence
            } == true
            if preservesRepair {
                flow.cancelChecks()
                flow.cancelProseCompletion()
            } else if matchingProseRemainder != nil {
                cancelFlowSuggestion()
                flow.gate = .clear
            } else {
                flow.gate = .blocked
                cancelFlowSuggestion()
            }
            pendingWritingToolsRequest = nil
            revision += 1
            if isWritingToolsActive {
                let currentLength = (textView.string as NSString).length
                if let pendingWritingToolsRangeUpdate,
                   pendingWritingToolsRangeUpdate.expectedUTF16Length == currentLength {
                    writingToolsProtectedRanges = pendingWritingToolsRangeUpdate.ranges
                } else {
                    // An edit bypassed the delegate seam or did not match its announced
                    // replacement. Ignore the full enclosing range for the rest of the
                    // session instead of returning stale Markdown offsets.
                    writingToolsProtectedRanges = nil
                }
                pendingWritingToolsRangeUpdate = nil
            }
            let completedOrdinaryProseEdit: Bool
            if let candidate = pendingInlinePredictionEdit,
               candidate.sourceRevision == revision - 1,
               inlinePredictionEditCandidateMatchesCurrentState(candidate, in: textView),
               !textView.hasMarkedText(),
               !isWritingToolsActive {
                inlinePredictionContinuation = InlinePredictionContinuation(
                    revision: revision,
                    utf16Length: (textView.string as NSString).length,
                    selection: textView.selectedRange()
                )
                completedOrdinaryProseEdit = true
            } else {
                inlinePredictionContinuation = nil
                completedOrdinaryProseEdit = false
            }
            pendingInlinePredictionEdit = nil
            flow.refreshSuppression()
            if !isWritingToolsActive {
                flow.scheduleProtectedRangesRefresh()
            }
            if preservesRepair, let trailingSpace {
                flow.adoptProtectedRanges(trailingSpace.rebasedProtectedRanges)
                textView.flowSuggestion = trailingSpace.suggestion.rebased(
                    revision: revision,
                    selectedRange: trailingSpace.resultingSelection
                )
                flow.gate = .blocked
            } else if let matchingProseRemainder {
                if let typedThroughRanges {
                    flow.adoptProtectedRanges(typedThroughRanges)
                }
                textView.flowProseSuggestion = matchingProseRemainder
                flow.gate = .clear
            } else if completedOrdinaryProseEdit, flow.gate.allowsAutocomplete {
                flow.scheduleProseCompletion()
            }
            refreshNativeFlowAvailability()
            guard !isWritingToolsActive else { return }
            text = nativeText(of: textView)
            publishSelection()
            if preservesRepair || matchingProseRemainder != nil { return }
            flow.scheduleCheck(
                requestsAutocompleteAfterClear: requestsAutocompleteAfterClear
            )
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? MarkdownNSTextView else { return }
            textView.invalidateFlowSettlement()
            if let trailingSpace = pendingFlowTrailingSpace,
               trailingSpace.sourceRevision == revision,
               textView.selectedRange() == trailingSpace.resultingSelection {
                // AppKit may publish the post-insertion selection before
                // textDidChange. Let that callback rebase the visible repair;
                // treating this notification as a caret move would discard a
                // repair the user explicitly kept by typing one Space.
                return
            }
            cancelFlowSuggestion()
            pendingWritingToolsRequest = nil
            if pendingInlinePredictionEdit.map({
                !inlinePredictionEditCandidateMatchesCurrentState($0, in: textView)
            }) == true {
                pendingInlinePredictionEdit = nil
            }
            if !inlinePredictionContinuationMatchesCurrentState(in: textView) {
                inlinePredictionContinuation = nil
            }
            flow.refreshSuppression()
            refreshNativeFlowAvailability()
            guard !isWritingToolsActive else { return }
            publishSelection()
            flow.scheduleCheck()
        }

        func publishSelection() {
            guard !isWritingToolsActive,
                  let textView,
                  let documentID,
                  let onSelectionChange
            else { return }
            let selectedRange = Self.boundedRange(textView.selectedRange(), in: textView.string)
            let selectedMarkdown = (textView.string as NSString).substring(with: selectedRange)
            let snapshot = MarkdownEditorSelectionSnapshot(
                documentID: documentID,
                revision: revision,
                selectedRange: selectedRange,
                selectedMarkdown: selectedMarkdown
            )
            guard snapshot != lastPublishedSelection else { return }
            lastPublishedSelection = snapshot
            onSelectionChange(snapshot)
        }

        func cancelFlowSuggestion(
            terminalReason: EditorFlowTerminalReason = .stale
        ) {
            let hadProseCompletion = flow.cancel(reason: terminalReason)
            let hadSuggestion = textView?.flowSuggestion != nil || hadProseCompletion
            pendingFlowTrailingSpace = nil
            textView?.flowSuggestion = nil
            if hadSuggestion {
                refreshNativeFlowAvailability()
            }
        }

        func dismissFlowSuggestion() {
            if let suggestion = textView?.flowSuggestion {
                flow.suppression = EditorFlowSuggestionSuppression(
                    suggestion,
                    accepted: false
                )
                flow.gate = .blocked
            } else if textView?.flowProseSuggestion != nil {
                // Escape dismisses the entire autocomplete lane for this
                // revision; do not immediately replace Monknot's candidate
                // with an AppKit candidate at the same caret.
                flow.gate = .blocked
            }
            cancelFlowSuggestion(terminalReason: .userCancelled)
        }

        private var currentProtectedRanges: [NSRange]? {
            flow.currentProtectedRanges
        }

        func refreshNativeFlowAvailability() {
            guard let textView else { return }
            let ranges = currentProtectedRanges
            let authoritativeEligibility = ranges.map {
                caretIsOutsideProtectedRanges($0, in: textView)
            } == true
            let continuedEligibility = ranges == nil
                && (
                    inlinePredictionContinuationMatchesCurrentState(in: textView)
                        || pendingInlinePredictionEditMatchesCurrentState(in: textView)
                )
            let inlinePredictionsAllowed = !isWritingToolsActive
                && pendingWritingToolsRequest == nil
                && flow.gate.allowsNativePrediction
                && textView.flowSuggestion == nil
                && textView.flowProseSuggestion == nil
                && !flow.isRequestingProseCompletion
                && !textView.hasMarkedText()
                && (authoritativeEligibility || continuedEligibility)
            textView.applyInlinePredictionEligibility(inlinePredictionsAllowed)
            textView.applyWritingTools(
                flowSourceMode,
                protectedRangesReady: isWritingToolsActive || ranges != nil,
                invocationEligible: isWritingToolsActive || ranges.map {
                    selectionContainsEditableText(outside: $0, in: textView)
                } == true
            )
        }

        private func selectionContainsEditableText(
            outside protectedRanges: [NSRange],
            in textView: NSTextView
        ) -> Bool {
            let selection = textView.selectedRange()
            if selection.length == 0 {
                return caretIsOutsideProtectedRanges(protectedRanges, in: textView)
            }
            let protectedLength = protectedRanges.reduce(0) { length, range in
                length + NSIntersectionRange(range, selection).length
            }
            return protectedLength < selection.length
        }

        func nativeTextCheckingAllows(_ range: NSRange) -> Bool {
            guard flowSourceMode != nil,
                  range.location != NSNotFound,
                  range.length > 0,
                  let protectedRanges = currentProtectedRanges
            else { return false }
            return !protectedRanges.contains {
                NSIntersectionRange($0, range).length > 0
            }
        }

        private func caretIsOutsideProtectedRanges(
            _ ranges: [NSRange],
            in textView: NSTextView
        ) -> Bool {
            EditorFlowRepairPolicy.caretIsOutsideProtectedRanges(
                ranges,
                selection: textView.selectedRange(),
                sourceUTF16Length: (textView.string as NSString).length
            )
        }

        /// Whether one typed character is ordinary prose that keeps AppKit's inline predictions
        /// eligible: a letter or digit, or a space after text on its line.
        private static func isOrdinaryProseInsertion(
            _ replacement: String,
            in source: NSString,
            at insertionLocation: Int,
            mode: FlowSourceMode
        ) -> Bool {
            guard replacement.count == 1 else { return false }
            if replacement == " " {
                guard mode == .markdown else { return true }
                let precedingRange = NSRange(location: 0, length: insertionLocation)
                let newlineRange = source.range(
                    of: "\n",
                    options: .backwards,
                    range: precedingRange
                )
                let lineStart = newlineRange.location == NSNotFound ? 0 : NSMaxRange(newlineRange)
                let linePrefix = source.substring(with: NSRange(
                    location: lineStart,
                    length: insertionLocation - lineStart
                ))
                return linePrefix.unicodeScalars.contains {
                    !CharacterSet.whitespacesAndNewlines.contains($0)
                }
            }
            let scalars = replacement.unicodeScalars
            let isProseScalar: (Unicode.Scalar) -> Bool = {
                CharacterSet.letters.contains($0) || CharacterSet.decimalDigits.contains($0)
            }
            return scalars.contains(where: isProseScalar)
                && scalars.allSatisfy {
                    isProseScalar($0) || CharacterSet.nonBaseCharacters.contains($0)
                }
        }

        private func hasTrustedInlinePredictionEligibility(in textView: NSTextView) -> Bool {
            if let ranges = currentProtectedRanges {
                return caretIsOutsideProtectedRanges(ranges, in: textView)
            }
            return inlinePredictionContinuationMatchesCurrentState(in: textView)
        }

        private func inlinePredictionContinuationMatchesCurrentState(
            in textView: NSTextView
        ) -> Bool {
            guard let continuation = inlinePredictionContinuation else { return false }
            return continuation.revision == revision
                && continuation.utf16Length == (textView.string as NSString).length
                && continuation.selection == textView.selectedRange()
                && continuation.selection.length == 0
                && !textView.hasMarkedText()
        }

        private func pendingInlinePredictionEditMatchesCurrentState(
            in textView: NSTextView
        ) -> Bool {
            guard let candidate = pendingInlinePredictionEdit else { return false }
            return candidate.sourceRevision == revision
                && inlinePredictionEditCandidateMatchesCurrentState(candidate, in: textView)
                && !textView.hasMarkedText()
        }

        private func inlinePredictionEditCandidateMatchesCurrentState(
            _ candidate: InlinePredictionEditCandidate,
            in textView: NSTextView
        ) -> Bool {
            let current = textView.string as NSString
            let precedingLength = (candidate.precedingContext as NSString).length
            let followingLength = (candidate.followingContext as NSString).length
            guard candidate.resultingSelection == textView.selectedRange(),
                  candidate.resultingSelection.length == 0,
                  current.length == candidate.sourceUTF16Length + candidate.insertedRange.length,
                  candidate.insertedRange.location >= precedingLength,
                  NSMaxRange(candidate.insertedRange) + followingLength <= current.length,
                  current.substring(with: candidate.insertedRange) == candidate.insertedText
            else { return false }
            let precedingRange = NSRange(
                location: candidate.insertedRange.location - precedingLength,
                length: precedingLength
            )
            let followingRange = NSRange(
                location: NSMaxRange(candidate.insertedRange),
                length: followingLength
            )
            return current.substring(with: precedingRange) == candidate.precedingContext
                && current.substring(with: followingRange) == candidate.followingContext
        }

        private func beginDiagnosticAttempt(
            owner: EditorFlowDiagnosticOwner,
            token: Int
        ) {
            #if DEBUG || MONKNOT_FLOW_DIAGNOSTICS
            finishDiagnosticAttempt(owner: owner, reason: .stale)
            let attempt = ActiveDiagnosticAttempt(token: token, startedAt: Date())
            switch owner {
            case .sentenceRepair:
                sentenceRepairDiagnosticAttempt = attempt
            case .autocomplete:
                proseDiagnosticAttempt = attempt
            }
            #endif
        }

        private func diagnosticAttemptMatches(
            owner: EditorFlowDiagnosticOwner,
            token: Int
        ) -> Bool {
            #if DEBUG || MONKNOT_FLOW_DIAGNOSTICS
            switch owner {
            case .sentenceRepair:
                return sentenceRepairDiagnosticAttempt?.token == token
            case .autocomplete:
                return proseDiagnosticAttempt?.token == token
            }
            #else
            return false
            #endif
        }

        private func finishDiagnosticAttempt(
            owner: EditorFlowDiagnosticOwner,
            reason: EditorFlowTerminalReason,
            token requiredToken: Int? = nil,
            nativeFallbackRestored: Bool = false
        ) {
            #if DEBUG || MONKNOT_FLOW_DIAGNOSTICS
            let attempt: ActiveDiagnosticAttempt?
            switch owner {
            case .sentenceRepair:
                attempt = sentenceRepairDiagnosticAttempt
            case .autocomplete:
                attempt = proseDiagnosticAttempt
            }
            guard let attempt,
                  requiredToken == nil || requiredToken == attempt.token
            else { return }
            switch owner {
            case .sentenceRepair:
                sentenceRepairDiagnosticAttempt = nil
            case .autocomplete:
                proseDiagnosticAttempt = nil
            }
            let event = EditorFlowDiagnosticEvent(
                owner: owner,
                token: attempt.token,
                reason: reason,
                elapsedMilliseconds: max(
                    0,
                    Int(Date().timeIntervalSince(attempt.startedAt) * 1_000)
                ),
                nativeFallbackRestored: nativeFallbackRestored
            )
            flowDiagnosticsHandler?(event)
            NSLog(
                "Monknot Flow owner=%@ token=%d reason=%@ elapsed_ms=%d native_fallback=%@",
                event.owner.rawValue,
                event.token,
                event.reason.rawValue,
                event.elapsedMilliseconds,
                event.nativeFallbackRestored ? "true" : "false"
            )
            #endif
        }

        private func finishDiagnosticAfterNativeRefresh(
            owner: EditorFlowDiagnosticOwner,
            reason: EditorFlowTerminalReason,
            token: Int? = nil
        ) {
            refreshNativeFlowAvailability()
            finishDiagnosticAttempt(
                owner: owner,
                reason: reason,
                token: token,
                nativeFallbackRestored: textView?.inlinePredictionType == .default
            )
        }

        func scheduleCompletedSentenceFlowCheck(endingAt endOffset: Int) {
            flow.scheduleCompletedSentenceCheck(endingAt: endOffset)
        }

        @discardableResult
        func acceptFlowSuggestion(_ suggestion: EditorFlowSuggestion) -> Bool {
            guard let textView, let textStorage = textView.textStorage else {
                cancelFlowSuggestion()
                return false
            }
            let presentedSuggestion = textView.flowSuggestion
            let explicitConfirmation = textView.isFlowExplicitConfirmationInProgress
            let directAcceptance = flowFocusValidator(textView)
                && textView.canApplyRenderedFlowSuggestion(suggestion)
            guard !isWritingToolsActive,
                  pendingWritingToolsRequest == nil,
                  directAcceptance || explicitConfirmation,
                  let presentedSuggestion,
                  let acceptedSuggestion = presentedSuggestion.approvedReviewVariant(suggestion),
                  let protectedRanges = currentProtectedRanges,
                  acceptedSuggestion.edits.allSatisfy({ edit in
                      EditorFlowRepairPolicy.editRangeIsOutsideProtectedRanges(
                          edit.range,
                          protectedRanges: protectedRanges
                      )
                  }),
                  acceptedSuggestion.matches(
                    documentID: documentID,
                    revision: revision,
                    text: textView.string,
                    selectedRange: textView.selectedRange()
                  ),
                  let firstEdit = acceptedSuggestion.edits.first,
                  let lastEdit = acceptedSuggestion.edits.last
            else {
                if textView.flowSuggestion != nil {
                    flow.gate = .blocked
                }
                cancelFlowSuggestion()
                return false
            }

            let replacementRange = NSRange(
                location: firstEdit.range.location,
                length: NSMaxRange(lastEdit.range) - firstEdit.range.location
            )
            let replacement = NSMutableAttributedString(
                attributedString: textStorage.attributedSubstring(from: replacementRange)
            )
            for edit in acceptedSuggestion.edits.reversed() {
                replacement.replaceCharacters(
                    in: NSRange(
                        location: edit.range.location - replacementRange.location,
                        length: edit.range.length
                    ),
                    with: edit.replacementText
                )
            }
            let replacementText = replacement.string
            guard textView.shouldChangeText(
                in: replacementRange,
                replacementString: replacementText
            ) else {
                flow.gate = .blocked
                cancelFlowSuggestion()
                return false
            }

            let nextRange = acceptedSuggestion.acceptedSelection
            flow.suppression = EditorFlowSuggestionSuppression(acceptedSuggestion, accepted: true)
            cancelFlowSuggestion()
            textView.breakUndoCoalescing()
            textView.undoManager?.beginUndoGrouping()
            textStorage.replaceCharacters(in: replacementRange, with: replacement)
            textView.didChangeText()
            textView.setSelectedRange(nextRange)
            textView.registerFlowSelectionTransition(
                undoSelection: acceptedSuggestion.selectedRange,
                redoSelection: nextRange
            )
            textView.scrollRangeToVisible(nextRange)
            textView.undoManager?.endUndoGrouping()
            textView.undoManager?.setActionName(acceptedSuggestion.acceptanceActionName)
            textView.breakUndoCoalescing()
            return true
        }

        @discardableResult
        func acceptFlowProseSuggestion(
            _ suggestion: EditorFlowProseSuggestion,
            nextWordOnly: Bool
        ) -> Bool {
            let explicitConfirmation = textView?.isFlowExplicitConfirmationInProgress == true
            let wasRendered = textView?.canDirectlyAcceptFlowProseSuggestion(suggestion) == true
            guard !isWritingToolsActive,
                  pendingWritingToolsRequest == nil,
                  flow.gate.allowsAutocomplete,
                  let textView,
                  let textStorage = textView.textStorage,
                  textView.flowSuggestion == nil,
                  textView.flowProseSuggestion == suggestion,
                  suggestion.matches(
                    documentID: documentID,
                    revision: revision,
                    text: textView.string,
                    selectedRange: textView.selectedRange()
                  ),
                  !textView.hasMarkedText(),
                  explicitConfirmation
                    || flowFocusValidator(textView)
                        && wasRendered,
                  let mode = flowSourceMode,
                  let protectedRanges = currentProtectedRanges,
                  caretIsOutsideProtectedRanges(protectedRanges, in: textView)
            else {
                cancelFlowSuggestion()
                return false
            }

            let insertionRange = suggestion.selectedRange
            let source = textView.string as NSString
            guard insertionRange.location >= 0,
                  insertionRange.length == 0,
                  insertionRange.location <= source.length,
                  let normalizedContinuation = suggestion.continuesTypedText
                    ? suggestion.continuation
                    : FlowProseCompletionSanitizer.insertionReadyContinuation(
                        suggestion.continuation,
                        after: source.substring(to: insertionRange.location)
                    )
            else {
                cancelFlowSuggestion()
                return false
            }

            let acceptedText: String
            let remainingText: String
            if nextWordOnly {
                guard let split = FlowProseCompletionSanitizer.splitNextWord(
                    from: normalizedContinuation
                ) else {
                    cancelFlowSuggestion()
                    return false
                }
                acceptedText = split.acceptedPrefix
                remainingText = split.remainingSuffix
            } else {
                acceptedText = normalizedContinuation
                remainingText = ""
            }
            guard EditorFlowRepairPolicy.insertionRemainsOutsideProtectedSyntax(
                in: textView.string as NSString,
                insertionLocation: insertionRange.location,
                replacement: acceptedText,
                mode: mode
            ) else {
                cancelFlowSuggestion()
                return false
            }
            let insertionLength = (acceptedText as NSString).length
            let rebasedProtectedRanges = EditorFlowRepairPolicy.rebasedProtectedRanges(
                protectedRanges,
                insertingAt: insertionRange.location,
                length: insertionLength
            )
            guard textView.shouldChangeText(
                in: insertionRange,
                replacementString: acceptedText
            ) else {
                cancelFlowSuggestion()
                return false
            }

            cancelFlowSuggestion()
            pendingInlinePredictionEdit = nil
            inlinePredictionContinuation = nil
            textView.breakUndoCoalescing()
            textView.undoManager?.beginUndoGrouping()
            let attributedText = NSAttributedString(
                string: acceptedText,
                attributes: textView.typingAttributes
            )
            textStorage.replaceCharacters(in: insertionRange, with: attributedText)
            textView.didChangeText()
            let nextSelection = NSRange(
                location: insertionRange.location + insertionLength,
                length: 0
            )
            textView.setSelectedRange(nextSelection)
            textView.scrollRangeToVisible(nextSelection)
            textView.undoManager?.endUndoGrouping()
            textView.undoManager?.setActionName(
                nextWordOnly ? "Accept Flow Word" : "Accept Flow Completion"
            )
            textView.breakUndoCoalescing()
            textView.flashAcceptedFlowProse(in: NSRange(
                location: insertionRange.location,
                length: insertionLength
            ))
            flow.adoptProtectedRanges(rebasedProtectedRanges)

            if !remainingText.isEmpty, let documentID {
                flow.showProseRemainder(EditorFlowPendingProseRemainder(
                    documentID: documentID,
                    revision: revision,
                    sourceUTF16Length: (textView.string as NSString).length,
                    selectedRange: nextSelection,
                    continuation: remainingText,
                    wasShown: wasRendered
                ))
            } else if remainingText.isEmpty {
                // Taking all of it: the sentence is checked at once and the next completion
                // asked for as soon as it is clean, once the caret has settled after the text.
                flow.cancelChecks()
                flow.noteCompletionTaken()
                flow.scheduleCheck()
            }
            refreshNativeFlowAvailability()
            return true
        }

        @discardableResult
        func requestWritingTools() -> Bool {
            guard writingToolsAvailability(),
                  !isWritingToolsActive,
                  flowSourceMode != nil,
                  let documentID,
                  let textView,
                  flowFocusValidator(textView)
            else { return false }

            cancelFlowSuggestion()
            pendingInlinePredictionEdit = nil
            inlinePredictionContinuation = nil
            pendingWritingToolsRequest = PendingWritingToolsRequest(
                documentID: documentID,
                revision: revision,
                selectedRange: textView.selectedRange()
            )
            refreshNativeFlowAvailability()
            if currentProtectedRanges != nil {
                return presentPendingWritingToolsRequestIfReady()
            }
            flow.scheduleProtectedRangesRefresh(delayNanoseconds: 0)
            return true
        }

        /// Preview asked for Writing Tools and switched to this editor: focus it once it is in its
        /// window, then open them as the Edit menu would.
        func requestWritingToolsOnceFocused(remainingAttempts: Int = 10) {
            DispatchQueue.main.async { [weak self] in
                guard let self, let textView = self.textView else { return }
                guard let window = textView.window else {
                    if remainingAttempts > 0 {
                        self.requestWritingToolsOnceFocused(remainingAttempts: remainingAttempts - 1)
                    }
                    return
                }
                if window.firstResponder !== textView {
                    window.makeFirstResponder(textView)
                }
                if !self.requestWritingTools() {
                    NSSound.beep()
                }
            }
        }

        @discardableResult
        private func presentPendingWritingToolsRequestIfReady() -> Bool {
            guard let request = pendingWritingToolsRequest,
                  request.documentID == documentID,
                  request.revision == revision,
                  let textView,
                  request.selectedRange == textView.selectedRange(),
                  flowFocusValidator(textView),
                  let ranges = currentProtectedRanges,
                  selectionContainsEditableText(outside: ranges, in: textView)
            else {
                pendingWritingToolsRequest = nil
                refreshNativeFlowAvailability()
                return false
            }
            pendingWritingToolsRequest = nil
            guard writingToolsAvailability() else {
                refreshNativeFlowAvailability()
                return false
            }
            writingToolsPresenter(textView)
            // showWritingTools only opens Apple's chooser. The active-session
            // callback takes ownership if the user starts an operation.
            refreshNativeFlowAvailability()
            return true
        }

        @available(macOS 15.0, *)
        func textViewWritingToolsWillBegin(_ textView: NSTextView) {
            guard flowSourceMode != nil,
                  !isWritingToolsActive,
                  let documentID
            else { return }
            pendingWritingToolsRequest = nil
            flow.gate = .blocked
            cancelFlowSuggestion()
            guard let protectedRanges = currentProtectedRanges else {
                rejectWritingToolsStart(in: textView)
                return
            }
            guard onWritingToolsStateChange?(documentID, true) ?? true else {
                rejectWritingToolsStart(in: textView)
                return
            }
            writingToolsDocumentID = documentID
            writingToolsProtectedRanges = protectedRanges
            pendingWritingToolsRangeUpdate = nil
            refreshNativeFlowAvailability()
        }

        @available(macOS 15.0, *)
        private func rejectWritingToolsStart(in textView: NSTextView) {
            if #available(macOS 15.2, *) {
                textView.writingToolsCoordinator?.stopWritingTools()
            } else {
                textView.writingToolsBehavior = .none
            }
            flow.gate = .nativeFallback
            if currentProtectedRanges == nil {
                flow.scheduleProtectedRangesRefresh(delayNanoseconds: 0)
            }
            refreshNativeFlowAvailability()
        }

        @available(macOS 15.0, *)
        func textViewWritingToolsDidEnd(_ textView: NSTextView) {
            finishWritingToolsSessionIfNeeded()
        }

        @available(macOS 15.0, *)
        func textView(
            _ textView: NSTextView,
            writingToolsIgnoredRangesInEnclosingRange enclosingRange: NSRange
        ) -> [NSValue] {
            guard flowSourceMode != nil else { return [] }
            let ranges = currentProtectedRanges ?? (isWritingToolsActive ? writingToolsProtectedRanges : nil)
            guard let ranges else {
                guard enclosingRange.location != NSNotFound, enclosingRange.length > 0 else { return [] }
                return [NSValue(range: NSRange(location: 0, length: enclosingRange.length))]
            }
            return ranges.compactMap { absoluteRange in
                let intersection = NSIntersectionRange(absoluteRange, enclosingRange)
                guard intersection.length > 0 else { return nil }
                return NSValue(range: NSRange(
                    location: intersection.location - enclosingRange.location,
                    length: intersection.length
                ))
            }
        }

        func textView(
            _ textView: NSTextView,
            shouldSetSpellingState value: Int,
            range affectedCharRange: NSRange
        ) -> Int {
            guard value != 0 else { return value }
            guard flowSourceMode != nil else { return 0 }
            guard affectedCharRange.location != NSNotFound,
                  affectedCharRange.length > 0,
                  let ranges = currentProtectedRanges
            else { return 0 }
            return ranges.contains {
                NSIntersectionRange($0, affectedCharRange).length > 0
            } ? 0 : value
        }

        func textView(
            _ textView: NSTextView,
            willCheckTextIn range: NSRange,
            options: [NSSpellChecker.OptionKey: Any],
            types checkingTypes: UnsafeMutablePointer<NSTextCheckingTypes>
        ) -> [NSSpellChecker.OptionKey: Any] {
            let excludedTypes = NSTextCheckingResult.CheckingType.spelling.rawValue
                | NSTextCheckingResult.CheckingType.grammar.rawValue
                | NSTextCheckingResult.CheckingType.correction.rawValue
            guard flowSourceMode != nil,
                  range.location != NSNotFound,
                  range.length > 0,
                  let ranges = currentProtectedRanges
            else {
                checkingTypes.pointee &= ~excludedTypes
                return options
            }
            if ranges.contains(where: {
                NSIntersectionRange($0, range).length == range.length
            }) {
                checkingTypes.pointee &= ~excludedTypes
            }
            return options
        }

        func textView(
            _ textView: NSTextView,
            didCheckTextIn checkedRange: NSRange,
            types checkingTypes: NSTextCheckingTypes,
            options: [NSSpellChecker.OptionKey: Any],
            results: [NSTextCheckingResult],
            orthography: NSOrthography,
            wordCount: Int
        ) -> [NSTextCheckingResult] {
            guard flowSourceMode != nil,
                  checkedRange.location != NSNotFound,
                  checkedRange.length > 0,
                  let protectedRanges = currentProtectedRanges
            else { return [] }
            return results.filter { result in
                switch result.resultType {
                case .correction:
                    // AppKit writes a correction it is given into the text at once, whatever
                    // isAutomaticSpellingCorrectionEnabled says ("i" became "I" while typing "is").
                    // The misspelled word's underline comes with its spelling result.
                    return false
                case .spelling:
                    guard flowCheckingOptions.checksSpelling else { return false }
                case .grammar:
                    guard flowCheckingOptions.checksGrammar else { return false }
                default:
                    return true
                }
                let resultRange = result.range
                guard resultRange.location != NSNotFound,
                      resultRange.location >= 0,
                      resultRange.length > 0,
                      NSMaxRange(resultRange) <= (textView.string as NSString).length
                else { return false }
                return !protectedRanges.contains {
                    NSIntersectionRange($0, resultRange).length > 0
                }
            }
        }

        private func refreshNativeTextCheckingIndicators(in textView: NSTextView) {
            var types: NSTextCheckingTypes = 0
            if flowCheckingOptions.checksSpelling {
                types |= NSTextCheckingResult.CheckingType.spelling.rawValue
            }
            if flowCheckingOptions.checksGrammar {
                // macOS can omit grammar results unless spelling participates
                // in the unified request. didCheckTextIn drops the corrections, and
                // the spelling results when the user has spelling disabled.
                types |= NSTextCheckingResult.CheckingType.spelling.rawValue
                types |= NSTextCheckingResult.CheckingType.correction.rawValue
                types |= NSTextCheckingResult.CheckingType.grammar.rawValue
            }
            guard types != 0,
                  let plan = EditorFlowCheckPlanner.plan(
                      in: textView.string,
                      selectedRange: textView.selectedRange()
                  )
            else { return }
            textView.checkText(in: plan.range, types: types, options: [:])
        }

        private func finishWritingToolsSessionIfNeeded() {
            guard isWritingToolsActive, let activeDocumentID = writingToolsDocumentID else { return }
            let finalText = textView?.string
            writingToolsDocumentID = nil
            writingToolsProtectedRanges = nil
            pendingWritingToolsRangeUpdate = nil
            pendingWritingToolsRequest = nil
            pendingInlinePredictionEdit = nil
            inlinePredictionContinuation = nil
            flow.gate = .blocked
            cancelFlowSuggestion()
            lastSyntaxEditCount = nil
            lastPublishedSelection = nil
            flow.scheduleProtectedRangesRefresh(delayNanoseconds: 0)

            if let finalText {
                if let onWritingToolsTextCommit {
                    onWritingToolsTextCommit(activeDocumentID, finalText)
                } else if documentID == activeDocumentID {
                    text = finalText
                }
            }
            publishSelection()
            _ = onWritingToolsStateChange?(activeDocumentID, false)
            flow.scheduleCheck()
        }

        func open(_ link: MarkdownWorkspaceLink) -> Bool {
            guard let documentID, let onOpenLink else { return false }
            onOpenLink(MarkdownEditorLinkRequest(
                documentID: documentID,
                revision: revision,
                link: link
            ))
            return true
        }

        func requestImagePaste(_ image: NSImage) -> Bool {
            guard !isWritingToolsActive,
                  let textView,
                  let documentID,
                  let onImagePasteRequest
            else { return false }

            let capturedRevision = revision
            let capturedText = textView.string
            let capturedRange = Self.boundedRange(textView.selectedRange(), in: capturedText)
            let request = MarkdownImagePasteRequest(
                documentID: documentID,
                revision: capturedRevision,
                sourceText: capturedText,
                selectedRange: capturedRange,
                image: image
            ) { [weak self] markdown in
                self?.insertMarkdown(
                    markdown,
                    documentID: documentID,
                    expectedRevision: capturedRevision,
                    expectedText: capturedText,
                    expectedRange: capturedRange
                ) ?? false
            }
            onImagePasteRequest(request)
            return true
        }

        func requestFileDrop(_ urls: [URL], replacing range: NSRange) -> Bool {
            guard !isWritingToolsActive,
                  !urls.isEmpty,
                  let textView,
                  let documentID,
                  let onFileDropRequest
            else { return false }

            let capturedRevision = revision
            let capturedText = textView.string
            let capturedRange = Self.boundedRange(range, in: capturedText)
            let request = MarkdownFileDropRequest(
                documentID: documentID,
                revision: capturedRevision,
                sourceText: capturedText,
                insertionRange: capturedRange,
                urls: urls
            ) { [weak self] markdown in
                self?.insertMarkdown(
                    markdown,
                    documentID: documentID,
                    expectedRevision: capturedRevision,
                    expectedText: capturedText,
                    expectedRange: capturedRange,
                    requiresSelectionMatch: false
                ) ?? false
            }
            onFileDropRequest(request)
            return true
        }

        private func insertMarkdown(
            _ markdown: String,
            documentID: String,
            expectedRevision: Int,
            expectedText: String,
            expectedRange: NSRange,
            requiresSelectionMatch: Bool = true
        ) -> Bool {
            guard !isWritingToolsActive,
                  !markdown.isEmpty,
                  self.documentID == documentID,
                  revision == expectedRevision,
                  let textView,
                  let textStorage = textView.textStorage,
                  textView.string == expectedText,
                  (!requiresSelectionMatch || textView.selectedRange() == expectedRange),
                  NSMaxRange(expectedRange) <= (expectedText as NSString).length,
                  textView.shouldChangeText(in: expectedRange, replacementString: markdown)
            else { return false }

            textView.breakUndoCoalescing()
            textView.undoManager?.beginUndoGrouping()
            textStorage.replaceCharacters(in: expectedRange, with: markdown)
            textView.didChangeText()
            let caret = expectedRange.location + (markdown as NSString).length
            let nextRange = NSRange(location: caret, length: 0)
            textView.setSelectedRange(nextRange)
            textView.scrollRangeToVisible(nextRange)
            textView.undoManager?.endUndoGrouping()
            textView.breakUndoCoalescing()
            return true
        }

        func apply(_ command: MarkdownTextEditorCommand) -> Bool {
            guard !isWritingToolsActive,
                  let textView,
                  let textStorage = textView.textStorage
            else { return false }
            let selectedRange = textView.selectedRange()
            let result = MarkdownTextCommandApplier.apply(
                command,
                to: textView.string,
                selectedRange: selectedRange
            )
            let currentReplacementText = (textView.string as NSString).substring(with: result.replacementRange)
            guard result.replacementText != currentReplacementText || result.selectedRange != selectedRange else {
                return false
            }

            guard textView.shouldChangeText(in: result.replacementRange, replacementString: result.replacementText) else {
                return false
            }

            textStorage.replaceCharacters(in: result.replacementRange, with: result.replacementText)
            textView.didChangeText()
            textView.setSelectedRange(result.selectedRange)
            textView.scrollRangeToVisible(result.selectedRange)
            textView.window?.makeFirstResponder(textView)
            text = textView.string
            return true
        }

        func navigate(to location: MarkdownSourceLocation, in textView: NSTextView) {
            guard !isWritingToolsActive,
                  lastNavigatedLocation != location || textView.window?.firstResponder !== textView
            else { return }

            let offset = characterOffset(for: location, in: textView.string)
            let range = NSRange(location: offset, length: 0)
            textView.setSelectedRange(range)
            // A jump shows its target line at the top, superseding a saved-origin restore still
            // waiting for the view's size.
            scrollLineToTop(range)
            textView.window?.makeFirstResponder(textView)
            lastNavigatedLocation = location

            DispatchQueue.main.async {
                textView.setSelectedRange(range)
                textView.scrollRangeToVisible(range)
                textView.window?.makeFirstResponder(textView)
            }
        }

        private func characterOffset(for location: MarkdownSourceLocation, in text: String) -> Int {
            let nsText = text as NSString
            let targetLine = max(1, location.line)
            var currentLine = 1
            var lineStart = 0

            while currentLine < targetLine, lineStart < nsText.length {
                let lineRange = nsText.lineRange(for: NSRange(location: lineStart, length: 0))
                let nextLocation = NSMaxRange(lineRange)
                guard nextLocation > lineStart else { break }
                lineStart = nextLocation
                currentLine += 1
            }

            let lineRange = nsText.lineRange(for: NSRange(location: min(lineStart, nsText.length), length: 0))
            let lineEnd = min(NSMaxRange(lineRange), nsText.length)
            return min(lineStart + max(0, location.offset), lineEnd)
        }

        func applySearch(
            _ state: DocumentSearchState,
            options: MonknotSearchOptions = MonknotSearchOptions(),
            theme: AppTheme,
            in textView: NSTextView
        ) -> DocumentSearchResult {
            guard !isWritingToolsActive else {
                return DocumentSearchResult(
                    currentIndex: state.currentIndex,
                    totalCount: state.totalCount
                )
            }
            let request = DocumentSearchRequest(state, options: options)
            let query = request.query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard state.isPresented, !query.isEmpty else {
                clearSearchHighlights(in: textView)
                lastSearchQuery = ""
                lastSearchOptions = options
                lastSearchedText = ""
                currentMatchIndex = 0
                lastNavigationSerial = request.navigationSerial
                return .init()
            }

            // The same text between edits, so comparing it with the last one searched costs nothing.
            let text = nativeText(of: textView)
            let queryChanged = query != lastSearchQuery || options != lastSearchOptions
            let textChanged = text != lastSearchedText
            let navigationChanged = request.navigationSerial != lastNavigationSerial
            let highlightTheme = SearchHighlightTheme(theme: theme)

            if queryChanged || textChanged {
                searchMatches = matchRanges(for: query, options: options, in: text)
            }

            let matches = searchMatches
            guard !matches.isEmpty else {
                clearSearchHighlights(in: textView)
                lastSearchQuery = query
                lastSearchOptions = options
                lastSearchedText = text
                currentMatchIndex = 0
                lastNavigationSerial = request.navigationSerial
                return .init()
            }

            let previousMatchIndex = currentMatchIndex

            if queryChanged {
                currentMatchIndex = firstMatchIndex(atOrAfter: textView.selectedRange().location, in: matches)
            } else if textChanged, currentMatchIndex >= matches.count {
                currentMatchIndex = max(0, matches.count - 1)
            } else if navigationChanged {
                switch request.navigationDirection {
                case .next:
                    currentMatchIndex = (currentMatchIndex + 1) % matches.count
                case .previous:
                    currentMatchIndex = (currentMatchIndex - 1 + matches.count) % matches.count
                }
            } else if currentMatchIndex >= matches.count {
                currentMatchIndex = 0
            }

            if queryChanged || textChanged || lastHighlightTheme != highlightTheme || previousMatchIndex != currentMatchIndex {
                lastHighlightTheme = highlightTheme
                applySearchHighlights(in: textView)
            }

            if queryChanged || navigationChanged {
                let range = matches[currentMatchIndex]
                textView.setSelectedRange(range)
                textView.scrollRangeToVisible(range)
            }

            lastSearchQuery = query
            lastSearchOptions = options
            lastSearchedText = text
            lastNavigationSerial = request.navigationSerial

            return DocumentSearchResult(
                currentIndex: currentMatchIndex + 1,
                totalCount: matches.count
            )
        }

        private func matchRanges(
            for query: String,
            options: MonknotSearchOptions,
            in text: String
        ) -> [NSRange] {
            MonknotTextSearch.matchingRanges(of: query, in: text, options: options)
        }

        private func firstMatchIndex(atOrAfter location: Int, in matches: [NSRange]) -> Int {
            matches.firstIndex { $0.location >= location } ?? 0
        }

        /// The layout manager asks this coordinator for the fill of each match it draws, so a note
        /// with thousands of matches costs what it shows. Only the current match is marked in the text.
        private func applySearchHighlights(in textView: NSTextView) {
            guard let layoutManager = textView.layoutManager, let theme = lastHighlightTheme else { return }
            removeCurrentMatchMark(in: textView)
            layoutManager.delegate = self
            if searchMatches.indices.contains(currentMatchIndex),
               NSMaxRange(searchMatches[currentMatchIndex]) <= (textView.string as NSString).length {
                // The current match is also selected, and while the find field has focus its inactive
                // (grey) selection covers the stronger fill; the thick accent underline stays visible.
                layoutManager.addTemporaryAttributes(
                    [
                        .backgroundColor: theme.fill(isCurrent: true),
                        .underlineStyle: NSUnderlineStyle.thick.rawValue,
                        .underlineColor: NSColor(hex: theme.accent),
                    ],
                    forCharacterRange: searchMatches[currentMatchIndex]
                )
            }
            textView.needsDisplay = true
        }

        func layoutManager(
            _ layoutManager: NSLayoutManager,
            shouldUseTemporaryAttributes attributes: [NSAttributedString.Key: Any] = [:],
            forDrawingToScreen toScreen: Bool,
            atCharacterIndex characterIndex: Int,
            effectiveRange: NSRangePointer?
        ) -> [NSAttributedString.Key: Any]? {
            guard toScreen else { return nil }
            guard let effectiveRange, let theme = lastHighlightTheme, attributes[.backgroundColor] == nil else {
                return attributes
            }
            // The first match that ends after this character.
            var low = 0
            var high = searchMatches.count
            while low < high {
                let middle = (low + high) / 2
                if NSMaxRange(searchMatches[middle]) > characterIndex {
                    high = middle
                } else {
                    low = middle + 1
                }
            }
            guard low < searchMatches.count else { return attributes }
            let match = searchMatches[low]
            guard match.location <= characterIndex else {
                let gap = NSRange(location: characterIndex, length: match.location - characterIndex)
                effectiveRange.pointee = NSIntersectionRange(effectiveRange.pointee, gap)
                return attributes
            }
            effectiveRange.pointee = NSIntersectionRange(effectiveRange.pointee, match)
            return attributes.merging([.backgroundColor: theme.fill(isCurrent: false)]) { current, _ in current }
        }

        fileprivate func reapplySearchHighlights(in textView: MarkdownNSTextView) {
            applySearchHighlights(in: textView)
        }

        private func clearSearchHighlights(in textView: NSTextView) {
            searchMatches = []
            guard lastHighlightTheme != nil else { return }
            lastHighlightTheme = nil
            removeCurrentMatchMark(in: textView)
            textView.layoutManager?.delegate = nil
            textView.needsDisplay = true
            (textView as? MarkdownNSTextView)?.applyFlowSourceHighlightsIfNeeded()
        }

        /// The mark moves with edits, so it may no longer be where the match was. Only search draws
        /// fills and underlines here.
        private func removeCurrentMatchMark(in textView: NSTextView) {
            let wholeText = NSRange(location: 0, length: (textView.string as NSString).length)
            for attribute in [NSAttributedString.Key.backgroundColor, .underlineStyle, .underlineColor] {
                textView.layoutManager?.removeTemporaryAttribute(attribute, forCharacterRange: wholeText)
            }
        }

        private static func boundedRange(_ range: NSRange, in text: String) -> NSRange {
            let length = (text as NSString).length
            let location = max(0, min(range.location, length))
            let requestedUpperBound = range.location > Int.max - range.length
                ? Int.max
                : range.location + range.length
            let upperBound = max(location, min(requestedUpperBound, length))
            return NSRange(location: location, length: upperBound - location)
        }

        private struct SearchHighlightTheme: Equatable {
            let accent: String
            let isDark: Bool

            init(theme: AppTheme) {
                self.accent = theme.accent
                self.isDark = theme.isDark
            }

            func fill(isCurrent: Bool) -> NSColor {
                let alpha: CGFloat = isCurrent ? (isDark ? 0.44 : 0.30) : (isDark ? 0.24 : 0.18)
                return NSColor(hex: accent).withAlphaComponent(alpha)
            }
        }
    }
}

/// Source runs writing assistance over its text view: the pipeline's answers show in the view's own
/// overlays, and every attempt's end goes to the diagnostics and to AppKit's inline predictions.
extension MarkdownTextEditor.Coordinator: EditorFlowPipelineHost {
    var flowDocumentID: String? { documentID }
    var flowOptions: EditorTextCheckingOptions { flowCheckingOptions }
    var flowText: String { textView?.string ?? "" }
    var flowRevision: Int { revision }
    var flowSelection: NSRange? { textView?.selectedRange() }
    var flowSpellDocumentTag: Int { textView?.spellCheckerDocumentTag ?? 0 }

    var flowTextStamp: EditorFlowTextStamp? {
        guard let flowSourceMode,
              let storage = textView?.textStorage,
              storage === observedTextStorage
        else { return nil }
        return EditorFlowTextStamp(
            revision: revision,
            editCount: storageEditCount,
            mode: flowSourceMode,
            storage: ObjectIdentifier(storage)
        )
    }

    var flowHold: EditorFlowHold {
        var hold: EditorFlowHold = []
        if isWritingToolsActive {
            hold.insert(.suspended)
        }
        if textView.map(flowFocusValidator) != true {
            hold.insert(.unfocused)
        }
        if textView?.hasMarkedText() == true {
            hold.insert(.composing)
        }
        if pendingWritingToolsRequest != nil {
            hold.insert(.completionsDeferred)
        }
        if textView?.flowSuggestion != nil {
            hold.insert(.repairShown)
        }
        return hold
    }

    func flowRepairIsVisible(_ suggestion: EditorFlowSuggestion) -> Bool {
        textView?.isFlowSuggestionAnchorVisible(suggestion) == true
    }

    func flowPresentRepair(_ suggestion: EditorFlowSuggestion) -> Bool {
        textView?.presentFlowSuggestion(suggestion) == true
    }

    func flowVisibleCompletion(_ continuation: String, at location: Int) -> String? {
        textView?.visibleFlowProseContinuation(continuation, atUTF16Offset: location)
    }

    func flowPresentCompletion(_ suggestion: EditorFlowProseSuggestion, alreadyShown: Bool) {
        textView?.flowProseSuggestion = suggestion
        if alreadyShown {
            textView?.markFlowProseSuggestionAsRendered(suggestion)
        }
    }

    func flowWithdrawCompletion() -> Bool {
        let hadCompletion = textView?.flowProseSuggestion != nil
        textView?.flowProseSuggestion = nil
        return hadCompletion
    }

    func flowDidScanProtectedRanges(_ ranges: [NSRange]) {
        guard let textView else { return }
        let textLength = (textView.string as NSString).length
        for range in ranges where range.location >= 0
            && range.length > 0
            && NSMaxRange(range) <= textLength {
            textView.setSpellingState(0, range: range)
        }
        refreshNativeTextCheckingIndicators(in: textView)
        inlinePredictionContinuation = nil
        refreshNativeFlowAvailability()
        presentPendingWritingToolsRequestIfReady()
    }

    func flowAvailabilityDidChange() {
        refreshNativeFlowAvailability()
    }

    func flowAttemptDidStart(_ owner: EditorFlowDiagnosticOwner, token: Int) {
        if !diagnosticAttemptMatches(owner: owner, token: token) {
            beginDiagnosticAttempt(owner: owner, token: token)
        }
    }

    func flowAttemptDidEnd(
        _ owner: EditorFlowDiagnosticOwner,
        reason: EditorFlowTerminalReason,
        token: Int?,
        refreshingAvailability: Bool
    ) {
        if refreshingAvailability {
            finishDiagnosticAfterNativeRefresh(owner: owner, reason: reason, token: token)
        } else {
            finishDiagnosticAttempt(owner: owner, reason: reason, token: token)
        }
    }
}

enum MarkdownSyntaxStyle: Equatable {
    case heading
    case strong
    case wikilink
    case link
    case code
    /// Block syntax (`#`, `>`, list bullets and numbers, task boxes), drawn quieter than the text.
    case marker
}

struct MarkdownSyntaxToken: Equatable {
    let range: NSRange
    let style: MarkdownSyntaxStyle
}

enum MarkdownSyntaxTokenizer {
    private struct Pattern {
        let expression: NSRegularExpression
        let style: MarkdownSyntaxStyle
        var captureGroup = 0
    }

    private static let patterns: [Pattern] = [
        Pattern(
            expression: try! NSRegularExpression(pattern: #"(?m)^ {0,3}#{1,6}[\t ]+.*$"#),
            style: .heading
        ),
        Pattern(
            expression: try! NSRegularExpression(pattern: #"(?:\*\*[^*\r\n]+\*\*|__[^_\r\n]+__)"#),
            style: .strong
        ),
        Pattern(
            expression: try! NSRegularExpression(pattern: #"\[\[[^\]\r\n]+\]\]"#),
            style: .wikilink
        ),
        Pattern(
            expression: try! NSRegularExpression(pattern: #"\[[^\]\r\n]+\]\([^\)\r\n]+\)"#),
            style: .link
        ),
        Pattern(
            expression: try! NSRegularExpression(pattern: #"`[^`\r\n]+`"#),
            style: .code
        ),
        // Markers come last so they override the heading colour of their line.
        Pattern(
            expression: try! NSRegularExpression(pattern: #"(?m)^ {0,3}(#{1,6})(?=[\t ]+)"#),
            style: .marker,
            captureGroup: 1
        ),
        Pattern(
            expression: try! NSRegularExpression(pattern: #"(?m)^ {0,3}((?:>[\t ]?)+)"#),
            style: .marker,
            captureGroup: 1
        ),
        Pattern(
            expression: try! NSRegularExpression(
                pattern: #"(?m)^[\t ]*((?:[-*+]|\d{1,9}[.)])(?:[\t ]+\[[ xX]\])?)(?=[\t ])"#
            ),
            style: .marker,
            captureGroup: 1
        )
    ]

    /// Every pattern is confined to one line (CR, LF or CRLF, as `paragraphRange` splits), so tokens
    /// never cross a line break and any range
    /// that starts and ends on line boundaries can be tokenized on its own.
    static func tokens(in source: String, range: NSRange? = nil) -> [MarkdownSyntaxToken] {
        let range = range ?? NSRange(location: 0, length: (source as NSString).length)
        return patterns.flatMap { pattern in
            pattern.expression.matches(in: source, range: range).map {
                MarkdownSyntaxToken(range: $0.range(at: pattern.captureGroup), style: pattern.style)
            }
        }
    }
}

enum MarkdownEditorLayout {
    static func lineHeight(forFontSize fontSize: CGFloat) -> CGFloat {
        max(22, ceil(fontSize * 1.45))
    }

    /// How far the text rises to sit in the middle of its line. AppKit puts a line's extra height
    /// above the letters, which leaves them low in the caret, a selection and a highlight.
    static func baselineOffset(for font: NSFont) -> CGFloat {
        let natural = font.ascender - font.descender + font.leading
        return max(0, ((lineHeight(forFontSize: font.pointSize) - natural) / 2).rounded())
    }
}

private enum MarkdownSyntaxHighlighter {
    /// Styles `paragraphs` (whole lines; the entire text when nil). Restyling only the lines an edit
    /// touched keeps the rest of the document's layout valid.
    static func apply(
        _ source: String,
        enabled: Bool,
        theme: AppTheme,
        font: NSFont,
        paragraphs: NSRange? = nil,
        to textView: NSTextView
    ) {
        guard let storage = textView.textStorage else { return }
        let fullRange = paragraphs ?? NSRange(location: 0, length: (source as NSString).length)
        let paragraphStyle = NSMutableParagraphStyle()
        let lineHeight = MarkdownEditorLayout.lineHeight(forFontSize: font.pointSize)
        paragraphStyle.minimumLineHeight = lineHeight
        paragraphStyle.maximumLineHeight = lineHeight

        // The words the user writes are `ink`, as in the preview (quotes included); Markdown
        // block syntax steps down to `ink3`, so structure stays visible without dimming text.
        let primary = NSColor(hex: theme.foreground)
        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: primary,
            .paragraphStyle: paragraphStyle,
            .baselineOffset: MarkdownEditorLayout.baselineOffset(for: font)
        ]

        storage.beginEditing()
        storage.setAttributes(baseAttributes, range: fullRange)

        if enabled {
            let boldFont = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
            for token in MarkdownSyntaxTokenizer.tokens(in: source, range: fullRange) {
                let attributes: [NSAttributedString.Key: Any]
                switch token.style {
                case .heading:
                    attributes = [
                        .font: boldFont,
                        .foregroundColor: NSColor(hex: theme.accent)
                    ]
                case .strong:
                    attributes = [
                        .font: boldFont,
                        .foregroundColor: primary
                    ]
                case .wikilink:
                    attributes = [.foregroundColor: NSColor(hex: theme.semanticColors.skill)]
                case .link:
                    attributes = [.foregroundColor: NSColor(hex: theme.accent)]
                case .code:
                    attributes = [.foregroundColor: NSColor(hex: theme.accent).withAlphaComponent(0.88)]
                case .marker:
                    attributes = [.foregroundColor: primary.withAlphaComponent(0.40)] // ink3
                }
                storage.addAttributes(attributes, range: token.range)
            }
        }
        storage.endEditing()
        textView.typingAttributes = baseAttributes
        (textView as? MarkdownNSTextView)?.sourceFont = font
    }
}

private struct MarkdownTextCommandResult {
    let replacementRange: NSRange
    let replacementText: String
    let selectedRange: NSRange
}

private enum MarkdownTextCommandApplier {
    static func apply(
        _ command: MarkdownTextEditorCommand,
        to text: String,
        selectedRange: NSRange
    ) -> MarkdownTextCommandResult {
        let range = boundedRange(selectedRange, in: text)

        switch command {
        case .paragraph:
            return replaceSelectedLines(in: text, selectedRange: range) { lines in
                lines.map(removeBlockPrefix(_:))
            }
        case .heading(let level):
            return replaceSelectedLines(in: text, selectedRange: range) { lines in
                let prefix = String(repeating: "#", count: max(1, min(level, 6))) + " "
                return lines.map { prefix + removeBlockPrefix($0) }
            }
        case .bold:
            return wrapSelection(in: text, range: range, prefix: "**", suffix: "**", placeholder: "bold")
        case .italic:
            return wrapSelection(in: text, range: range, prefix: "*", suffix: "*", placeholder: "italic")
        case .quote:
            return replaceSelectedLines(in: text, selectedRange: range) { lines in
                lines.map {
                    let line = removeBlockPrefix($0)
                    return line.isEmpty ? "> " : "> \(line)"
                }
            }
        case .code:
            return range.length == 0 || !selectedText(in: text, range: range).containsNewline
                ? wrapSelection(in: text, range: range, prefix: "`", suffix: "`", placeholder: "code")
                : insertBlock("```\n\(selectedText(in: text, range: range))\n```", in: text, range: range)
        case .link:
            let label = range.length > 0 ? selectedText(in: text, range: range) : "link text"
            let replacement = "[\(label)](https://)"
            let urlLocation = range.location + label.utf16.count + 3
            return MarkdownTextCommandResult(
                replacementRange: range,
                replacementText: replacement,
                selectedRange: NSRange(location: urlLocation, length: "https://".utf16.count)
            )
        case .bulletList:
            return replaceSelectedLines(in: text, selectedRange: range) { lines in
                lines.map {
                    let line = removeBlockPrefix($0)
                    return line.isEmpty ? "- " : "- \(line)"
                }
            }
        case .numberedList:
            return replaceSelectedLines(in: text, selectedRange: range) { lines in
                lines.enumerated().map { index, line in
                    let line = removeBlockPrefix(line)
                    return line.isEmpty ? "\(index + 1). " : "\(index + 1). \(line)"
                }
            }
        case .taskList:
            return replaceSelectedLines(in: text, selectedRange: range) { lines in
                lines.map {
                    let line = removeBlockPrefix($0)
                    return line.isEmpty ? "- [ ] " : "- [ ] \(line)"
                }
            }
        case .image:
            let replacement = "![alt text](url)"
            return MarkdownTextCommandResult(
                replacementRange: range,
                replacementText: replacement,
                selectedRange: NSRange(location: range.location + 2, length: "alt text".utf16.count)
            )
        case .horizontalRule:
            return insertBlock("---", in: text, range: range)
        }
    }

    private static func wrapSelection(
        in text: String,
        range: NSRange,
        prefix: String,
        suffix: String,
        placeholder: String
    ) -> MarkdownTextCommandResult {
        if range.length > 0,
           let result = unwrapSelectionIfNeeded(in: text, range: range, prefix: prefix, suffix: suffix) {
            return result
        }

        let body = range.length > 0 ? selectedText(in: text, range: range) : placeholder
        let replacement = prefix + body + suffix
        return MarkdownTextCommandResult(
            replacementRange: range,
            replacementText: replacement,
            selectedRange: NSRange(location: range.location + prefix.utf16.count, length: body.utf16.count)
        )
    }

    private static func unwrapSelectionIfNeeded(
        in text: String,
        range: NSRange,
        prefix: String,
        suffix: String
    ) -> MarkdownTextCommandResult? {
        let nsText = text as NSString
        let prefixLength = (prefix as NSString).length
        let suffixLength = (suffix as NSString).length
        let selected = nsText.substring(with: range)

        if selected.hasPrefix(prefix),
           selected.hasSuffix(suffix),
           (selected as NSString).length >= prefixLength + suffixLength {
            let bodyRange = NSRange(
                location: prefixLength,
                length: (selected as NSString).length - prefixLength - suffixLength
            )
            let body = (selected as NSString).substring(with: bodyRange)
            return MarkdownTextCommandResult(
                replacementRange: range,
                replacementText: body,
                selectedRange: NSRange(location: range.location, length: (body as NSString).length)
            )
        }

        let prefixRange = NSRange(location: range.location - prefixLength, length: prefixLength)
        let suffixRange = NSRange(location: NSMaxRange(range), length: suffixLength)
        guard range.location >= prefixLength,
              NSMaxRange(suffixRange) <= nsText.length,
              nsText.substring(with: prefixRange) == prefix,
              nsText.substring(with: suffixRange) == suffix else {
            return nil
        }

        return MarkdownTextCommandResult(
            replacementRange: NSRange(location: prefixRange.location, length: prefixLength + range.length + suffixLength),
            replacementText: selected,
            selectedRange: NSRange(location: prefixRange.location, length: range.length)
        )
    }

    private static func insertBlock(_ block: String, in text: String, range: NSRange) -> MarkdownTextCommandResult {
        let nsText = text as NSString
        let leading = range.location > 0 && !nsText.substring(to: range.location).hasSuffix("\n\n")
            ? (nsText.substring(to: range.location).hasSuffix("\n") ? "\n" : "\n\n")
            : ""
        let trailingLocation = min(nsText.length, NSMaxRange(range))
        let trailing = trailingLocation < nsText.length && !nsText.substring(from: trailingLocation).hasPrefix("\n\n")
            ? (nsText.substring(from: trailingLocation).hasPrefix("\n") ? "\n" : "\n\n")
            : ""
        let replacement = leading + block + trailing
        let selectionLocation = range.location + leading.utf16.count + block.utf16.count
        return MarkdownTextCommandResult(
            replacementRange: range,
            replacementText: replacement,
            selectedRange: NSRange(location: selectionLocation, length: 0)
        )
    }

    private static func replaceSelectedLines(
        in text: String,
        selectedRange: NSRange,
        transform: ([String]) -> [String]
    ) -> MarkdownTextCommandResult {
        let nsText = text as NSString
        let sourceRange = lineRange(for: selectedRange, in: nsText)
        let source = nsText.substring(with: sourceRange)
        let hasTrailingNewline = source.hasSuffix("\n")
        var lines = source.components(separatedBy: "\n")
        if hasTrailingNewline {
            lines.removeLast()
        }

        let replacement = transform(lines).joined(separator: "\n") + (hasTrailingNewline ? "\n" : "")
        return MarkdownTextCommandResult(
            replacementRange: sourceRange,
            replacementText: replacement,
            selectedRange: NSRange(location: sourceRange.location, length: replacement.utf16.count)
        )
    }

    private static func removeBlockPrefix(_ line: String) -> String {
        let pattern = #"^\s{0,3}(#{1,6}[ \t]+|>[ \t]?|[-*+][ \t]+\[[ xX]\][ \t]+|[-*+][ \t]+|\d+[.)][ \t]+)"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else {
            return line
        }

        let range = NSRange(location: 0, length: (line as NSString).length)
        return expression.stringByReplacingMatches(in: line, range: range, withTemplate: "")
    }

    private static func lineRange(for range: NSRange, in text: NSString) -> NSRange {
        guard text.length > 0 else { return NSRange(location: 0, length: 0) }
        let location = max(0, min(range.location, text.length))
        let length = max(0, min(range.length, text.length - location))
        return text.lineRange(for: NSRange(location: location, length: length))
    }

    private static func selectedText(in text: String, range: NSRange) -> String {
        (text as NSString).substring(with: boundedRange(range, in: text))
    }

    private static func boundedRange(_ range: NSRange, in text: String) -> NSRange {
        let length = (text as NSString).length
        let location = max(0, min(range.location, length))
        let upperBound = max(location, min(range.location + range.length, length))
        return NSRange(location: location, length: upperBound - location)
    }
}

extension String {
    var containsNewline: Bool {
        contains("\n") || contains("\r")
    }
}


class MarkdownNSTextView: NSTextView {
    var markdownShortcutsEnabled = false
    var flowSourceMode: FlowSourceMode?
    private var inlinePredictionsPreferenceEnabled = false
    private(set) var flowWritingToolsReady = false
    private(set) var flowWritingToolsInvocationEligible = false
    var wikilinkDocuments: [WorkspaceDocument] = []
    var commandHandler: ((MarkdownTextEditorCommand) -> Bool)?
    var workspaceLinkHandler: ((MarkdownWorkspaceLink) -> Bool)?
    var inspectLinksHandler: (() -> Void)?
    var imagePasteHandler: ((NSImage) -> Bool)?
    /// Files dragged in (at the drop point) or pasted (over the selection) replace this range.
    var fileDropHandler: (([URL], NSRange) -> Bool)?
    var flowSuggestionAcceptanceHandler: ((EditorFlowSuggestion) -> Bool)?
    var flowProseSuggestionAcceptanceHandler: ((EditorFlowProseSuggestion, Bool) -> Bool)?
    var flowSuggestionDismissalHandler: (() -> Void)?
    var flowSuggestionCancellationHandler: (() -> Void)?
    var flowProseSuggestionCancellationHandler: (() -> Void)?
    var flowSearchHighlightReapplyHandler: (() -> Void)?
    var writingToolsRequestHandler: (() -> Bool)?
    var flowSuggestion: EditorFlowSuggestion? {
        didSet {
            guard flowSuggestion != oldValue else { return }
            flowSuggestionPresentedAt = flowSuggestion == nil ? nil : Date()
            animateFlowRevealIfNeeded()
            removeFlowSourceHighlights()
            lastRenderedFlowSuggestion = nil
            applyFlowSourceHighlightsIfNeeded()
            needsDisplay = true
            refreshFlowAccessibilityPresentation()
            let announcesNewRepair = flowSuggestion.map { suggestion in
                oldValue?.source != suggestion.source
                    || oldValue?.originalSentence != suggestion.originalSentence
                    || oldValue?.correctedSentence != suggestion.correctedSentence
            } == true
            if let flowSuggestion, announcesNewRepair, !isSettlingFlowSuggestionAutomatically {
                NSAccessibility.post(
                    element: self,
                    notification: .announcementRequested,
                    userInfo: [
                        .announcement: flowSuggestion.accessibilityAnnouncementText,
                        .priority: NSAccessibilityPriorityLevel.medium.rawValue,
                    ]
                )
            }
        }
    }
    var flowProseSuggestion: EditorFlowProseSuggestion? {
        didSet {
            guard flowProseSuggestion != oldValue else { return }
            flowProsePresentedAt = flowProseSuggestion == nil ? nil : Date()
            animateFlowRevealIfNeeded()
            if case let .armed(armedSuggestion) = flowTabInteraction,
               flowProseSuggestion != armedSuggestion {
                flowTabHoldTimer?.invalidate()
                flowTabHoldTimer = nil
                flowTabInteraction = .swallowingUntilRelease
            }
            lastRenderedFlowProseSuggestion = nil
            needsDisplay = true
            refreshFlowAccessibilityPresentation()
            if let flowProseSuggestion {
                NSAccessibility.post(
                    element: self,
                    notification: .announcementRequested,
                    userInfo: [
                        .announcement: flowProseSuggestion.accessibilityText,
                        .priority: NSAccessibilityPriorityLevel.low.rawValue,
                    ]
                )
            }
        }
    }
    fileprivate var flowCuePalette = EditorFlowCuePalette.native {
        didSet {
            removeFlowSourceHighlights()
            lastRenderedFlowSuggestion = nil
            lastRenderedFlowProseSuggestion = nil
            needsDisplay = true
            applyFlowSourceHighlightsIfNeeded()
        }
    }
    private(set) var isFlowExplicitConfirmationInProgress = false
    private var isSettlingFlowSuggestionAutomatically = false
    private var lastRenderedFlowSuggestion: EditorFlowSuggestion?
    private var lastRenderedFlowProseSuggestion: EditorFlowProseSuggestion?
    private var flowSuggestionPresentedAt: Date?
    private var flowProsePresentedAt: Date?
    private var highlightedFlowSuggestion: EditorFlowSuggestion?
    private var flowSettlement: EditorFlowSettlement?
    private var flowSettlementMouseMonitor: Any?
    private var flowAcceptanceFlash: EditorFlowAcceptanceFlash?
    private var flowDisplayTimer: Timer?
    private var flowTabHoldTimer: Timer?
    private var flowTabInteraction: EditorFlowTabInteraction?
    private struct PendingFlowProseTypedPrefix {
        let suggestion: EditorFlowProseSuggestion
        let insertedText: String
        let remainingText: String
    }
    private var pendingFlowProseTypedPrefix: PendingFlowProseTypedPrefix?
    var isFlowReviewPreviewShown: Bool {
        flowSuggestion?.acceptance == .reviewOnly
    }

    @discardableResult
    func presentFlowSuggestion(_ suggestion: EditorFlowSuggestion) -> Bool {
        guard suggestion.acceptance == .direct else {
            flowSuggestion = suggestion
            return true
        }
        isSettlingFlowSuggestionAutomatically = true
        defer { isSettlingFlowSuggestionAutomatically = false }
        flowSuggestion = suggestion
        isFlowExplicitConfirmationInProgress = true
        defer { isFlowExplicitConfirmationInProgress = false }
        return applyFlowSuggestion(suggestion)
    }

    @discardableResult
    private func applyFlowSuggestion(_ suggestion: EditorFlowSuggestion) -> Bool {
        guard flowSuggestion == suggestion,
              flowSuggestionAcceptanceHandler?(suggestion) == true
        else { return false }
        beginFlowSettlement(for: suggestion)
        return true
    }

    private func beginFlowSettlement(for suggestion: EditorFlowSuggestion) {
        let highlights = suggestion.correctionHighlights(
            correctedDocumentUTF16Length: (string as NSString).length
        )
        let ranges = highlights.map(\.range)
        let deletionCollapses = highlights.compactMap(\.deletionCollapse)
        let announcement = suggestion.settlementAnnouncement
        flowSettlement = EditorFlowSettlement(
            resultingText: string,
            selectedRange: selectedRange(),
            revertCaretUTF16Offset: suggestion.caretUTF16Offset,
            correctedRanges: ranges,
            deletionCollapses: deletionCollapses,
            accessibilityAnnouncement: announcement,
            startedAt: Date()
        )
        installFlowSettlementMouseMonitor()
        NSAccessibility.post(
            element: self,
            notification: .announcementRequested,
            userInfo: [
                .announcement: announcement,
                .priority: NSAccessibilityPriorityLevel.medium.rawValue,
            ]
        )
        ensureFlowDisplayTimer()
        refreshFlowAccessibilityPresentation()
        needsDisplay = true
    }

    private func clearFlowSettlement() {
        flowSettlement = nil
        removeFlowSettlementMouseMonitor()
        needsDisplay = true
        refreshFlowAccessibilityPresentation()
    }

    private func installFlowSettlementMouseMonitor() {
        guard flowSettlementMouseMonitor == nil else { return }
        flowSettlementMouseMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            guard let self,
                  self.flowSettlement != nil,
                  event.window === self.window
            else { return event }
            self.clearFlowSettlement()
            return event
        }
    }

    private func removeFlowSettlementMouseMonitor() {
        guard let monitor = flowSettlementMouseMonitor else { return }
        NSEvent.removeMonitor(monitor)
        flowSettlementMouseMonitor = nil
    }

    private func animateFlowRevealIfNeeded() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              flowSuggestion != nil || flowProseSuggestion != nil
        else { return }
        ensureFlowDisplayTimer()
    }

    private func prepareMatchingFlowProsePrefix(_ insertedText: String) -> Bool {
        guard let suggestion = flowProseSuggestion,
              !insertedText.isEmpty,
              suggestion.continuation.hasPrefix(insertedText)
        else {
            pendingFlowProseTypedPrefix = nil
            return false
        }
        pendingFlowProseTypedPrefix = PendingFlowProseTypedPrefix(
            suggestion: suggestion,
            insertedText: insertedText,
            remainingText: String(suggestion.continuation.dropFirst(insertedText.count))
        )
        return true
    }

    fileprivate func consumeMatchingFlowProsePrefix(
        documentID: String?,
        sourceRevision: Int
    ) -> EditorFlowProseSuggestion? {
        defer { pendingFlowProseTypedPrefix = nil }
        guard let pending = pendingFlowProseTypedPrefix,
              pending.suggestion.documentID == documentID,
              pending.suggestion.revision == sourceRevision,
              pending.suggestion.selectedRange.length == 0,
              !pending.remainingText.isEmpty
        else { return nil }
        let insertedLength = (pending.insertedText as NSString).length
        let currentSource = string as NSString
        let insertionRange = NSRange(
            location: pending.suggestion.selectedRange.location,
            length: insertedLength
        )
        let resultingSelection = NSRange(location: NSMaxRange(insertionRange), length: 0)
        guard currentSource.length == pending.suggestion.sourceUTF16Length + insertedLength,
              NSMaxRange(insertionRange) <= currentSource.length,
              currentSource.substring(with: insertionRange) == pending.insertedText,
              selectedRange() == resultingSelection
        else { return nil }
        return EditorFlowProseSuggestion(
            documentID: pending.suggestion.documentID,
            revision: sourceRevision + 1,
            sourceUTF16Length: currentSource.length,
            selectedRange: resultingSelection,
            continuation: pending.remainingText,
            continuesTypedText: true
        )
    }

    fileprivate func invalidateFlowSettlement() {
        guard flowSettlement != nil else { return }
        clearFlowSettlement()
    }

    fileprivate func flashAcceptedFlowProse(in range: NSRange) {
        guard range.length > 0, NSMaxRange(range) <= (string as NSString).length else { return }
        flowAcceptanceFlash = EditorFlowAcceptanceFlash(range: range, startedAt: Date())
        ensureFlowDisplayTimer()
        needsDisplay = true
    }

    private func ensureFlowDisplayTimer() {
        guard flowDisplayTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            let now = Date()
            if self.flowAcceptanceFlash.map({ now.timeIntervalSince($0.startedAt) >= 0.52 }) == true {
                self.flowAcceptanceFlash = nil
            }
            let isRevealing = self.flowSuggestionPresentedAt.map {
                self.flowSuggestion != nil && now.timeIntervalSince($0) < 0.20
            } == true || self.flowProsePresentedAt.map {
                self.flowProseSuggestion != nil && now.timeIntervalSince($0) < 0.20
            } == true
            let isShimmering = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                && self.flowSettlement?.isShimmering(at: now) == true
            self.needsDisplay = true
            guard isRevealing || isShimmering || self.flowAcceptanceFlash != nil else {
                timer.invalidate()
                self.flowDisplayTimer = nil
                return
            }
        }
        flowDisplayTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    fileprivate func tearDownFlowPresentation() {
        flowDisplayTimer?.invalidate()
        flowDisplayTimer = nil
        flowTabHoldTimer?.invalidate()
        flowTabHoldTimer = nil
        flowTabInteraction = nil
        removeFlowSettlementMouseMonitor()
        flowSettlement = nil
        flowAcceptanceFlash = nil
        pendingFlowProseTypedPrefix = nil
        removeFlowSourceHighlights()
    }

    @discardableResult
    private func revertFlowSettlementIfPossible() -> Bool {
        guard let settlement = flowSettlement,
              settlement.matches(text: string, selectedRange: selectedRange()),
              let undoManager,
              undoManager.canUndo
        else {
            clearFlowSettlement()
            return false
        }
        clearFlowSettlement()
        undoManager.undo()
        let caret = min(
            max(0, settlement.revertCaretUTF16Offset),
            (string as NSString).length
        )
        let restoredSelection = NSRange(location: caret, length: 0)
        setSelectedRange(restoredSelection)
        scrollRangeToVisible(restoredSelection)
        return true
    }

    // AppKit's text dragging contract uses acceptableDragTypes and the NSDraggingDestination
    // lifecycle. See https://developer.apple.com/documentation/appkit/nstextview/acceptabledragtypes
    // and https://developer.apple.com/documentation/appkit/nsdraggingdestination.
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        let inherited = super.acceptableDragTypes
        guard fileDropHandler != nil else { return inherited }
        return inherited.contains(.fileURL) ? inherited : inherited + [.fileURL]
    }
    var zoomScale = WorkspaceZoomPolicy.defaultValue {
        didSet {
            guard zoomScale != oldValue else { return }
            refreshContentWidthLayout()
            invalidateFlowPresentationForGeometryChange()
        }
    }
    var contentWidthPercent = ContentWidthPreference.defaultValue {
        didSet {
            guard contentWidthPercent != oldValue else { return }
            refreshContentWidthLayout()
            invalidateFlowPresentationForGeometryChange()
        }
    }
    /// The text size the column's measure follows (zoom included): a larger font keeps the same
    /// number of characters per line.
    /// The editor's own font. `font` is the first character's, which is bold in a note that starts
    /// with a heading.
    var sourceFont: NSFont?
    var columnFontSize = ContentWidthPreference.measureReferenceFontSize {
        didSet {
            guard columnFontSize != oldValue else { return }
            refreshContentWidthLayout()
            invalidateFlowPresentationForGeometryChange()
        }
    }
    private var wikilinkSuggestionIndex = 0
    private var lastWikilinkPartial = ""
    var fontSmoothingEnabled = true {
        didSet {
            guard fontSmoothingEnabled != oldValue else { return }
            needsDisplay = true
        }
    }

    func applyTextChecking(_ options: EditorTextCheckingOptions) {
        // NSTextView owns native spelling and grammar state. These are the only enabled
        // text-checking behaviors; Monknot never rewrites Markdown automatically.
        // https://developer.apple.com/documentation/appkit/nstextview/iscontinuousspellcheckingenabled
        // https://developer.apple.com/documentation/appkit/nstextview/isgrammarcheckingenabled
        let nativeCheckingEnabled = flowSourceMode != nil
        isContinuousSpellCheckingEnabled = nativeCheckingEnabled && options.checksSpelling
        isGrammarCheckingEnabled = nativeCheckingEnabled && options.checksGrammar
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        inlinePredictionsPreferenceEnabled = options.inlinePredictions
        if flowSourceMode == nil || !options.inlinePredictions {
            inlinePredictionType = .no
        }
    }

    override func checkSpelling(_ sender: Any?) {
        if #available(macOS 15.0, *), isWritingToolsActive { return }
        guard flowSourceMode != nil else { return }
        // The legacy spelling-panel action searches the receiver without a
        // result-filtering callback. Route it through AppKit's modern checking
        // pipeline so the delegate can remove code/link results.
        checkTextInDocument(sender)
    }

    func applyInlinePredictionEligibility(_ isEligible: Bool) {
        inlinePredictionType = flowSourceMode != nil
            && inlinePredictionsPreferenceEnabled
            && isEligible
            ? .default
            : .no
    }

    func applyWritingTools(
        _ mode: FlowSourceMode?,
        protectedRangesReady: Bool,
        invocationEligible: Bool = true
    ) {
        flowWritingToolsReady = mode != nil && protectedRangesReady
        flowWritingToolsInvocationEligible = flowWritingToolsReady && invocationEligible
        if #available(macOS 15.0, *) {
            writingToolsBehavior = flowWritingToolsInvocationEligible ? .limited : .none
            allowedWritingToolsResultOptions = [.plainText]
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        // A change of width rewraps the text: the line at the top of the window stays where it was,
        // as Preview's does (design.md §11). AppKit would instead scroll to keep the insertion point
        // in view, nudging the text a line or so whenever a side pane opens or closes.
        let anchor = abs(newSize.width - frame.width) > 0.5 ? readingAnchor() : nil
        super.setFrameSize(newSize)
        refreshContentWidthLayout()
        if let anchor {
            restoreReadingAnchor(anchor)
        }
        invalidateFlowPresentationForGeometryChange()
    }

    /// A pane transition is a live resize; at its end AppKit scrolls to the insertion point again.
    override func viewDidEndLiveResize() {
        let anchor = readingAnchor()
        super.viewDidEndLiveResize()
        if let anchor {
            restoreReadingAnchor(anchor)
        }
    }

    private enum ReadingAnchor {
        case top
        /// The character starting the line at the top of the visible text, and how far that line's
        /// top sits from the visible top.
        case line(index: Int, offset: CGFloat)
    }

    private func readingAnchor() -> ReadingAnchor? {
        guard let layoutManager, let textContainer, let clip = enclosingScrollView?.contentView else { return nil }
        let top = clip.bounds.minY
        guard top > 0.5, layoutManager.numberOfGlyphs > 0 else { return .top }
        let origin = textContainerOrigin
        let glyph = layoutManager.glyphIndex(for: NSPoint(x: 0, y: max(0, top - origin.y + 1)), in: textContainer)
        let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        return .line(index: layoutManager.characterIndexForGlyph(at: glyph), offset: line.minY + origin.y - top)
    }

    private func restoreReadingAnchor(_ anchor: ReadingAnchor) {
        guard let clip = enclosingScrollView?.contentView else { return }
        var top: CGFloat = 0
        if case let .line(index, offset) = anchor {
            guard let layoutManager, index < (textStorage?.length ?? 0) else { return }
            let glyph = layoutManager.glyphIndexForCharacter(at: index)
            layoutManager.ensureLayout(forGlyphRange: NSRange(location: glyph, length: 1))
            let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            top = max(0, line.minY + textContainerOrigin.y - offset)
        }
        guard abs(top - clip.bounds.minY) > 0.5 else { return }
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: top))
        enclosingScrollView?.reflectScrolledClipView(clip)
    }

    func invalidateFlowPresentationForGeometryChange() {
        lastRenderedFlowSuggestion = nil
        lastRenderedFlowProseSuggestion = nil
        removeFlowSourceHighlights()
        applyFlowSourceHighlightsIfNeeded()
        needsDisplay = true
        refreshFlowAccessibilityPresentation()
        scheduleFlowProseGeometryValidation()
    }

    override func mouseDown(with event: NSEvent) {
        clearFlowSettlement()
        if flowSuggestion != nil || flowProseSuggestion != nil {
            flowSuggestionCancellationHandler?()
        }
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.clickCount == 1,
           modifiers.contains(.command),
           let offset = utf16Offset(at: event.locationInWindow),
           activateMarkdownLink(atUTF16Offset: offset) {
            return
        }
        super.mouseDown(with: event)
    }

    @discardableResult
    func activateMarkdownLink(atUTF16Offset offset: Int) -> Bool {
        guard let workspaceLinkHandler,
              let link = MarkdownWorkspaceLinkParser().link(atUTF16Offset: offset, in: string),
              link.kind == .markdown || link.kind == .wikilink || link.kind == .referenceUsage
        else { return false }
        return workspaceLinkHandler(link)
    }

    /// Files copied in Finder take the same path as files dragged in: a copied PDF is linked
    /// instead of pasted as a picture of its first page.
    @discardableResult
    func requestFilePaste(from pasteboard: NSPasteboard) -> Bool {
        let urls = Self.fileURLs(on: pasteboard)
        guard !urls.isEmpty, let fileDropHandler else { return false }
        return fileDropHandler(urls, selectedRange())
    }

    @discardableResult
    func requestImagePaste(from pasteboard: NSPasteboard) -> Bool {
        guard let imagePasteHandler, let image = Self.image(from: pasteboard) else { return false }
        return imagePasteHandler(image)
    }

    private static func image(from pasteboard: NSPasteboard) -> NSImage? {
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = pasteboard.data(forType: type), let image = NSImage(data: data) {
                return image
            }
        }
        return NSImage(pasteboard: pasteboard)
    }

    override func paste(_ sender: Any?) {
        if pasteFilesOrImage(from: .general) {
            return
        }
        super.paste(sender)
    }

    /// Copied files first: Finder's pasteboard also yields an image for some files (a PDF's first
    /// page), which must not win over the file itself.
    func pasteFilesOrImage(from pasteboard: NSPasteboard) -> Bool {
        requestFilePaste(from: pasteboard) || requestImagePaste(from: pasteboard)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFileURLs(from: sender).isEmpty == false && fileDropHandler != nil
            ? .copy
            : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedFileURLs(from: sender).isEmpty == false && fileDropHandler != nil
            ? .copy
            : super.draggingUpdated(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        droppedFileURLs(from: sender).isEmpty == false && fileDropHandler != nil
            ? true
            : super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = droppedFileURLs(from: sender)
        guard !urls.isEmpty, let fileDropHandler else {
            return super.performDragOperation(sender)
        }
        let point = convert(sender.draggingLocation, from: nil)
        // NSTextView defines this API as the insertion position for a point in view coordinates.
        // https://developer.apple.com/documentation/appkit/nstextview/characterindexforinsertion(at:)
        let offset = characterIndexForInsertion(at: point)
        return fileDropHandler(urls, NSRange(location: offset, length: 0))
    }

    private func droppedFileURLs(from sender: NSDraggingInfo) -> [URL] {
        Self.fileURLs(on: sender.draggingPasteboard)
    }

    /// A file copied in Monknot's sidebar yields its workspace URL, so it is linked rather than
    /// imported from the pasteboard snapshot.
    private static func fileURLs(on pasteboard: NSPasteboard) -> [URL] {
        if let workspaceFileURLs = WorkspacePasteboardExportService.workspaceFileURLs(on: pasteboard) {
            return workspaceFileURLs
        }
        let objects = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) ?? []
        return objects.compactMap { ($0 as? NSURL).map { $0 as URL } }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = super.menu(for: event) else { return nil }
        let sourceLength = (string as NSString).length
        if sourceLength > 0 {
            let localPoint = convert(event.locationInWindow, from: nil)
            let offset = min(characterIndexForInsertion(at: localPoint), sourceLength - 1)
            let clickedRange = NSRange(location: max(0, offset), length: 1)
            let allowsNativeChecking = (delegate as? MarkdownTextEditor.Coordinator)?
                .nativeTextCheckingAllows(clickedRange) == true
            if !allowsNativeChecking {
                Self.removeNativeSpellingItems(from: menu)
            }
        } else {
            Self.removeNativeSpellingItems(from: menu)
        }
        if #available(macOS 15.2, *) {
            menu.automaticallyInsertsWritingToolsItems = flowWritingToolsInvocationEligible
        }
        var addedCustomItem = false

        func addSeparatorIfNeeded() {
            guard !addedCustomItem else { return }
            menu.addItem(.separator())
            addedCustomItem = true
        }

        if inspectLinksHandler != nil,
           menu.items.contains(where: { $0.action == #selector(inspectLinks(_:)) }) == false {
            addSeparatorIfNeeded()
            let item = NSMenuItem(
                title: "Inspect Links",
                action: #selector(inspectLinks(_:)),
                keyEquivalent: ""
            )
            item.target = self
            menu.addItem(item)
        }

        if selectedRange().length > 0,
           menu.items.contains(where: { $0.action == #selector(copyRenderedMarkdown(_:)) }) == false {
            addSeparatorIfNeeded()
            let item = NSMenuItem(
                title: "Copy Rendered Markdown",
                action: #selector(copyRenderedMarkdown(_:)),
                keyEquivalent: ""
            )
            item.target = self
            menu.addItem(item)
        }
        return menu
    }

    static func removeNativeSpellingItems(from menu: NSMenu) {
        let spellingActions: Set<String> = [
            "changeSpelling:",
            "ignoreSpelling:",
            "learnWord:",
            "unlearnWord:",
            "checkSpelling:",
            "checkTextInDocument:",
            "showGuessPanel:",
        ]
        for item in menu.items.reversed() {
            if let submenu = item.submenu {
                removeNativeSpellingItems(from: submenu)
                if submenu.items.isEmpty {
                    menu.removeItem(item)
                    continue
                }
            }
            guard let action = item.action,
                  spellingActions.contains(NSStringFromSelector(action))
            else { continue }
            menu.removeItem(item)
        }
        while menu.items.first?.isSeparatorItem == true {
            menu.removeItem(at: 0)
        }
        while menu.items.last?.isSeparatorItem == true {
            menu.removeItem(at: menu.items.count - 1)
        }
        var index = menu.items.count - 1
        while index > 0 {
            if menu.items[index].isSeparatorItem,
               menu.items[index - 1].isSeparatorItem {
                menu.removeItem(at: index)
            }
            index -= 1
        }
    }

    @objc func inspectLinks(_ sender: Any?) {
        inspectLinksHandler?()
    }

    @objc func copyRenderedMarkdown(_ sender: Any?) {
        do {
            _ = try copyRenderedMarkdown(to: .general)
        } catch {
            NSSound.beep()
        }
    }

    @MainActor
    @discardableResult
    func copyRenderedMarkdown(to pasteboard: NSPasteboard) throws -> Bool {
        guard let markdown = selectedMarkdownForRenderedCopy() else { return false }
        return try MarkdownSemanticPasteboardExportService.copy(markdown, to: pasteboard)
    }

    func selectedMarkdownForRenderedCopy() -> String? {
        let range = selectedRange()
        guard range.length > 0, NSMaxRange(range) <= (string as NSString).length else { return nil }
        return (string as NSString).substring(with: range)
    }

    private func utf16Offset(at windowPoint: NSPoint) -> Int? {
        guard let layoutManager,
              let textContainer,
              layoutManager.numberOfGlyphs > 0
        else { return nil }

        let localPoint = convert(windowPoint, from: nil)
        let containerOrigin = textContainerOrigin
        let containerPoint = NSPoint(
            x: localPoint.x - containerOrigin.x,
            y: localPoint.y - containerOrigin.y
        )
        var fraction: CGFloat = 0
        let glyphIndex = layoutManager.glyphIndex(
            for: containerPoint,
            in: textContainer,
            fractionOfDistanceThroughGlyph: &fraction
        )
        guard glyphIndex < layoutManager.numberOfGlyphs else { return nil }
        let glyphRect = layoutManager.boundingRect(
            forGlyphRange: NSRange(location: glyphIndex, length: 1),
            in: textContainer
        ).insetBy(dx: -2, dy: -2)
        guard glyphRect.contains(containerPoint) else { return nil }
        return layoutManager.characterIndexForGlyph(at: glyphIndex)
    }

    func refreshContentWidthLayout() {
        textContainer?.lineFragmentPadding = ContentWidthPreference.editorLineFragmentPadding(
            zoomScale: zoomScale
        )
        textContainerInset = NSSize(
            width: ContentWidthPreference.editorHorizontalInset(
                viewportWidth: bounds.width,
                contentWidthPercent: contentWidthPercent,
                zoomScale: zoomScale,
                fontSize: columnFontSize
            ),
            height: ContentWidthPreference.editorVerticalInset(fontSize: columnFontSize)
        )
    }

    func registerFlowSelectionTransition(
        undoSelection: NSRange,
        redoSelection: NSRange
    ) {
        registerFlowSelectionTransition(
            undoSelection: undoSelection,
            redoSelection: redoSelection,
            restoresUndoSelection: true
        )
    }

    private func registerFlowSelectionTransition(
        undoSelection: NSRange,
        redoSelection: NSRange,
        restoresUndoSelection: Bool
    ) {
        let selection = restoresUndoSelection ? undoSelection : redoSelection
        undoManager?.registerUndo(withTarget: self) { textView in
            textView.registerFlowSelectionTransition(
                undoSelection: undoSelection,
                redoSelection: redoSelection,
                restoresUndoSelection: !restoresUndoSelection
            )
            let sourceLength = (textView.string as NSString).length
            guard selection.location >= 0,
                  selection.length >= 0,
                  NSMaxRange(selection) <= sourceLength
            else { return }
            textView.setSelectedRange(selection)
            textView.scrollRangeToVisible(selection)
        }
    }

    override func keyDown(with event: NSEvent) {
        if #available(macOS 15.0, *), isWritingToolsActive {
            super.keyDown(with: event)
            return
        }
        let modifiers = event.modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        let typedCharacters = event.characters ?? ""
        let preservesProsePrefix = (modifiers.isEmpty || modifiers == [.shift])
            && !typedCharacters.isEmpty
            && typedCharacters.unicodeScalars.allSatisfy {
                !CharacterSet.controlCharacters.contains($0)
            }
            && prepareMatchingFlowProsePrefix(typedCharacters)
        if event.keyCode == 48,
           modifiers.isEmpty,
           flowTabInteraction != nil {
            return
        }
        if event.keyCode == 51, modifiers.isEmpty, flowSettlement != nil {
            if revertFlowSettlementIfPossible() { return }
        } else if flowSettlement != nil {
            clearFlowSettlement()
        }
        if event.keyCode == 124,
           modifiers.isEmpty,
           cycleFlowReviewAlternative() {
            return
        }
        if event.keyCode == 48, modifiers.isEmpty {
            if let flowSuggestion {
                if hasRenderedFlowSuggestion(flowSuggestion) {
                    flowTabInteraction = .swallowingUntilRelease
                    if applyFlowSuggestion(flowSuggestion) {
                        return
                    }
                    NSSound.beep()
                    return
                }
                flowSuggestionCancellationHandler?()
            }
            if let flowProseSuggestion {
                if event.isARepeat {
                    return
                }
                if canDirectlyAcceptFlowProseSuggestion(flowProseSuggestion) {
                    armFlowTabHold(for: flowProseSuggestion)
                    return
                }
                flowProseSuggestionCancellationHandler?()
            }
            if completeActiveWikilink() {
                return
            }
            if markdownShortcutsEnabled,
               let listCommand = markdownListCommand(for: event),
               performMarkdownListEdit(listCommand) {
                return
            }
        } else if event.keyCode == 53,
                  modifiers.isEmpty,
                  flowSuggestion != nil || flowProseSuggestion != nil {
            flowSuggestionDismissalHandler?()
            return
        } else if event.charactersIgnoringModifiers == " ",
                  modifiers.isEmpty,
                  flowSuggestion != nil {
            super.keyDown(with: event)
            return
        } else {
            if !preservesProsePrefix {
                flowSuggestionCancellationHandler?()
            }
        }

        if markdownShortcutsEnabled,
           let listCommand = markdownListCommand(for: event),
           performMarkdownListEdit(listCommand) {
            return
        }

        guard markdownShortcutsEnabled,
              let command = markdownCommand(for: event),
              commandHandler?(command) == true
        else {
            let completedSentenceEnd: Int? = (event.keyCode == 36 || event.keyCode == 76)
                && modifiers.isEmpty
                && selectedRange().length == 0
                ? selectedRange().location
                : nil
            let sourceLengthBeforeReturn = (string as NSString).length
            super.keyDown(with: event)
            let sourceAfterReturn = string as NSString
            if let completedSentenceEnd,
               completedSentenceEnd > 0,
               sourceAfterReturn.length > sourceLengthBeforeReturn,
               completedSentenceEnd < sourceAfterReturn.length,
               sourceAfterReturn.substring(with: NSRange(
                   location: completedSentenceEnd,
                   length: 1
               )).rangeOfCharacter(from: .newlines) != nil,
               selectedRange().location > completedSentenceEnd {
                (delegate as? MarkdownTextEditor.Coordinator)?
                    .scheduleCompletedSentenceFlowCheck(endingAt: completedSentenceEnd)
            }
            return
        }
    }

    override func keyUp(with event: NSEvent) {
        let modifiers = event.modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        guard event.keyCode == 48,
              modifiers.isEmpty,
              let interaction = flowTabInteraction
        else {
            super.keyUp(with: event)
            return
        }
        flowTabHoldTimer?.invalidate()
        flowTabHoldTimer = nil
        flowTabInteraction = nil
        guard case let .armed(suggestion) = interaction else {
            return
        }
        if flowProseSuggestion == suggestion,
           flowProseSuggestionAcceptanceHandler?(suggestion, true) == true {
            return
        }
        NSSound.beep()
    }

    private func armFlowTabHold(for suggestion: EditorFlowProseSuggestion) {
        guard flowTabInteraction == nil else { return }
        flowTabInteraction = .armed(suggestion)
        let timer = Timer(timeInterval: 0.35, repeats: false) { [weak self] _ in
            guard let self,
                  self.flowTabInteraction == .armed(suggestion)
            else { return }
            self.flowTabHoldTimer = nil
            self.flowTabInteraction = .swallowingUntilRelease
            guard self.flowProseSuggestion == suggestion else { return }
            if self.flowProseSuggestionAcceptanceHandler?(suggestion, false) != true {
                NSSound.beep()
            }
        }
        flowTabHoldTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    @discardableResult
    private func cycleFlowReviewAlternative() -> Bool {
        guard let suggestion = flowSuggestion,
              let alternatives = suggestion.reviewAlternatives,
              alternatives.replacementTexts.count > 1,
              let current = suggestion.edits.first(where: {
                  $0.range == alternatives.absoluteRange && $0.kind == alternatives.kind
              })?.replacementText,
              let currentIndex = alternatives.replacementTexts.firstIndex(of: current),
              let next = suggestion.selectingReviewAlternative(
                  alternatives.replacementTexts[(currentIndex + 1) % alternatives.replacementTexts.count]
              )
        else { return false }
        let wasRendered = lastRenderedFlowSuggestion == suggestion
        flowSuggestion = next
        if wasRendered {
            lastRenderedFlowSuggestion = next
        }
        return true
    }

    #if DEBUG
    @discardableResult
    func selectFlowReviewAlternativeForTesting(at index: Int) -> Bool {
        guard let suggestion = flowSuggestion,
              let alternatives = suggestion.reviewAlternatives,
              alternatives.replacementTexts.indices.contains(index),
              let selected = suggestion.selectingReviewAlternative(
                  alternatives.replacementTexts[index]
              )
        else { return false }
        flowSuggestion = selected
        return true
    }

    var selectedFlowReviewSuggestionForTesting: EditorFlowSuggestion? {
        flowSuggestion
    }

    var flowSettlementRangesForTesting: [NSRange]? {
        flowSettlement?.correctedRanges
    }

    var flowSettlementDeletionCollapseRangesForTesting: [NSRange]? {
        flowSettlement?.deletionCollapses.map(\.range)
    }

    func applyFlowThemeForTesting(_ theme: AppTheme) {
        flowCuePalette = .themed(theme)
    }

    func flowSettlementHighlightColorForTesting(
        elapsed: TimeInterval,
        increaseContrast: Bool = false,
        reduceMotion: Bool = false
    ) -> NSColor? {
        guard flowSettlement != nil else { return nil }
        return EditorFlowSettlementHighlight.color(
            background: flowCuePalette.editorBackground,
            accent: flowCuePalette.accent,
            elapsed: elapsed,
            isDark: flowCuePalette.isDark,
            increaseContrast: increaseContrast,
            reduceMotion: reduceMotion
        )
    }

    var flowGhostTextColorForTesting: NSColor {
        flowCuePalette.ghostText
    }

    var flowReviewTextColorForTesting: NSColor {
        flowCuePalette.primaryText
    }

    var flowReviewHighlightRangesForTesting: [NSRange]? {
        guard let suggestion = flowSuggestion else { return nil }
        let sourceLength = (string as NSString).length
        let correctedSentenceLength = (suggestion.correctedSentence as NSString).length
        guard sourceLength >= suggestion.sentenceRange.length else { return nil }
        return suggestion.correctionHighlights(
            correctedDocumentUTF16Length: sourceLength
                - suggestion.sentenceRange.length
                + correctedSentenceLength
        ).map(\.range)
    }

    func flowReviewHighlightColorForTesting(
        increaseContrast: Bool = false,
        reduceMotion: Bool = false
    ) -> NSColor? {
        guard flowSuggestion != nil else { return nil }
        return flowCorrectionHighlightColor(
            increaseContrast: increaseContrast,
            reduceMotion: reduceMotion
        )
    }

    @discardableResult
    func confirmFlowReviewSuggestionForTesting() -> Bool {
        guard let suggestion = flowSuggestion else { return false }
        isFlowExplicitConfirmationInProgress = true
        defer { isFlowExplicitConfirmationInProgress = false }
        return applyFlowSuggestion(suggestion)
    }
    #endif

    @discardableResult
    func performMarkdownListEdit(_ command: MarkdownListEditCommand) -> Bool {
        guard isEditable,
              let textStorage,
              let plan = MarkdownListEditPlanner.plan(
                command,
                in: string,
                selectedRange: selectedRange()
              ),
              shouldChangeText(in: plan.replacementRange, replacementString: plan.replacementText)
        else { return false }

        let completedSentenceEnd = command == .newline && plan.replacementRange.length == 0
            ? plan.replacementRange.location
            : nil
        breakUndoCoalescing()
        undoManager?.beginUndoGrouping()
        textStorage.replaceCharacters(in: plan.replacementRange, with: plan.replacementText)
        didChangeText()
        setSelectedRange(plan.selectedRange)
        scrollRangeToVisible(plan.selectedRange)
        undoManager?.endUndoGrouping()
        undoManager?.setActionName(listActionName(command))
        breakUndoCoalescing()
        if let completedSentenceEnd {
            (delegate as? MarkdownTextEditor.Coordinator)?
                .scheduleCompletedSentenceFlowCheck(endingAt: completedSentenceEnd)
        }
        return true
    }

    @discardableResult
    private func completeActiveWikilink() -> Bool {
        let cursor = selectedRange().location + selectedRange().length
        guard let context = WikilinkAutocompleteService.activeCompletion(in: string, cursorUTF16Offset: cursor) else {
            resetWikilinkSuggestionCycle()
            return false
        }

        let suggestions = WikilinkAutocompleteService.suggestions(
            partial: context.partialText,
            documents: wikilinkDocuments
        )
        guard !suggestions.isEmpty else {
            resetWikilinkSuggestionCycle()
            return false
        }

        if context.partialText != lastWikilinkPartial {
            wikilinkSuggestionIndex = 0
            lastWikilinkPartial = context.partialText
        } else {
            wikilinkSuggestionIndex = (wikilinkSuggestionIndex + 1) % suggestions.count
        }

        let suggestion = suggestions[wikilinkSuggestionIndex]
        let replacement = suggestion + "]]"
        let replaceRange = NSRange(location: context.replaceRangeLocation, length: context.replaceRangeLength)
        guard let textStorage = textStorage else { return false }

        if shouldChangeText(in: replaceRange, replacementString: replacement) {
            textStorage.replaceCharacters(in: replaceRange, with: replacement)
            didChangeText()
            setSelectedRange(NSRange(location: replaceRange.location + (replacement as NSString).length, length: 0))
        }

        return true
    }

    private func resetWikilinkSuggestionCycle() {
        wikilinkSuggestionIndex = 0
        lastWikilinkPartial = ""
    }

    private func markdownListCommand(for event: NSEvent) -> MarkdownListEditCommand? {
        let modifiers = event.modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock])
        if (event.keyCode == 36 || event.keyCode == 76), modifiers.isEmpty {
            return .newline
        }
        guard event.keyCode == 48 else { return nil }
        if modifiers.isEmpty { return .indent }
        if modifiers == [.shift] { return .outdent }
        return nil
    }

    private func listActionName(_ command: MarkdownListEditCommand) -> String {
        switch command {
        case .newline: return "Continue List"
        case .indent: return "Indent List"
        case .outdent: return "Outdent List"
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current else {
            super.draw(dirtyRect)
            return
        }

        let previousAntialiasing = context.shouldAntialias
        context.shouldAntialias = fontSmoothingEnabled
        super.draw(dirtyRect)
        drawFlowAcceptanceFlashIfNeeded(in: dirtyRect)
        drawFlowSettlementIfNeeded(in: dirtyRect)
        drawFlowSuggestionIfNeeded(in: dirtyRect)
        drawFlowProseSuggestionIfNeeded(in: dirtyRect)
        context.shouldAntialias = previousAntialiasing
    }

    private func drawFlowAcceptanceFlashIfNeeded(in dirtyRect: NSRect) {
        guard let flash = flowAcceptanceFlash,
              Date().timeIntervalSince(flash.startedAt) < 0.52,
              let layoutManager,
              let textContainer,
              NSMaxRange(flash.range) <= (string as NSString).length
        else { return }
        let elapsed = Date().timeIntervalSince(flash.startedAt)
        let alpha = max(0, 0.16 * CGFloat(1 - elapsed / 0.52))
        let glyphRange = layoutManager.glyphRange(
            forCharacterRange: flash.range,
            actualCharacterRange: nil
        )
        let rect = layoutManager.boundingRect(
            forGlyphRange: glyphRange,
            in: textContainer
        ).offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y).insetBy(dx: -2, dy: -1)
        guard rect.intersects(dirtyRect) else { return }
        flowCuePalette.ghostText.withAlphaComponent(alpha).setFill()
        NSBezierPath(
            roundedRect: rect,
            xRadius: max(2, (3 * max(0.1, zoomScale)).rounded()),
            yRadius: max(2, (3 * max(0.1, zoomScale)).rounded())
        ).fill()
    }

    private func drawFlowSettlementIfNeeded(in dirtyRect: NSRect) {
        guard let settlement = flowSettlement,
              settlement.matches(text: string, selectedRange: selectedRange()),
              let layoutManager,
              let textContainer
        else { return }
        let elapsed = max(0, Date().timeIntervalSince(settlement.startedAt))
        let workspace = NSWorkspace.shared
        let reduceMotion = workspace.accessibilityDisplayShouldReduceMotion
        let origin = textContainerOrigin
        let highlightColor = flowCorrectionHighlightColor(
            elapsed: elapsed,
            increaseContrast: workspace.accessibilityDisplayShouldIncreaseContrast,
            reduceMotion: reduceMotion
        )
        for range in settlement.correctedRanges where range.length > 0 {
            let glyphRange = layoutManager.glyphRange(
                forCharacterRange: range,
                actualCharacterRange: nil
            )
            var rect = layoutManager.boundingRect(
                forGlyphRange: glyphRange,
                in: textContainer
            ).offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -2, dy: -1)
            if !reduceMotion,
               elapsed < EditorFlowDeletionCollapse.duration,
               let collapse = settlement.deletionCollapses.first(where: { $0.range == range }) {
                let rawProgress = CGFloat(elapsed / EditorFlowDeletionCollapse.duration)
                let progress = rawProgress * rawProgress * (3 - 2 * rawProgress)
                let removedRatio = min(
                    2.5,
                    max(0.65, CGFloat(collapse.removedUTF16Length) / CGFloat(range.length))
                )
                let collapsingWidth = rect.width * removedRatio * (1 - progress)
                if collapse.edge == .leading {
                    rect.origin.x -= collapsingWidth
                }
                rect.size.width += collapsingWidth
            }
            guard rect.intersects(dirtyRect) else { continue }
            highlightColor.setFill()
            NSBezierPath(
                roundedRect: rect,
                xRadius: max(2, (3 * max(0.1, zoomScale)).rounded()),
                yRadius: max(2, (3 * max(0.1, zoomScale)).rounded())
            ).fill()
            layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: origin)
        }
        let hintRange: NSRange? = if settlement.selectedRange.location > 0,
                                    settlement.selectedRange.location <= (string as NSString).length {
            NSRange(location: settlement.selectedRange.location - 1, length: 1)
        } else {
            settlement.correctedRanges.last
        }
        if let hintRange,
           hintRange.length > 0,
           let lastRect = flowLastGlyphRect(
               layoutManager: layoutManager,
               textContainer: textContainer,
               characterRange: hintRange
           ) {
            drawFlowHint(
                groups: [("⌫", "undo")],
                trailingText: nil,
                after: lastRect.offsetBy(dx: origin.x, dy: origin.y),
                revealDate: settlement.startedAt
            )
        }
    }

    private func flowCorrectionHighlightColor(
        elapsed: TimeInterval = EditorFlowSettlementHighlight.duration,
        increaseContrast: Bool,
        reduceMotion: Bool
    ) -> NSColor {
        EditorFlowSettlementHighlight.color(
            background: flowCuePalette.editorBackground,
            accent: flowCuePalette.accent,
            elapsed: elapsed,
            isDark: flowCuePalette.isDark,
            increaseContrast: increaseContrast,
            reduceMotion: reduceMotion
        )
    }

    override func becomeFirstResponder() -> Bool {
        let becameFirstResponder = super.becomeFirstResponder()
        if becameFirstResponder {
            applyFlowSourceHighlightsIfNeeded()
            needsDisplay = true
        }
        return becameFirstResponder
    }

    override func resignFirstResponder() -> Bool {
        removeFlowSourceHighlights()
        clearFlowSettlement()
        flowSuggestionCancellationHandler?()
        return super.resignFirstResponder()
    }

    func refreshFlowPresentationForAccessibilityOptionsChange() {
        removeFlowSourceHighlights()
        applyFlowSourceHighlightsIfNeeded()
        lastRenderedFlowSuggestion = nil
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
           flowSettlement?.isShimmering(at: Date()) == true {
            ensureFlowDisplayTimer()
        }
        needsDisplay = true
        refreshFlowAccessibilityPresentation()
    }

    fileprivate func applyFlowSourceHighlightsIfNeeded() {
        guard window?.firstResponder === self,
              let suggestion = flowSuggestion,
              suggestion.acceptance == .reviewOnly,
              isFlowSuggestionExact(suggestion),
              selectedRange() == suggestion.selectedRange,
              let layoutManager
        else { return }
        if highlightedFlowSuggestion == suggestion { return }
        removeFlowSourceHighlights()
        for range in flowSourceHighlightRanges(for: suggestion) {
            layoutManager.addTemporaryAttribute(
                .foregroundColor,
                value: NSColor.clear,
                forCharacterRange: range
            )
            layoutManager.addTemporaryAttribute(
                .spellingState,
                value: 0,
                forCharacterRange: range
            )
            layoutManager.invalidateDisplay(forCharacterRange: range)
        }
        highlightedFlowSuggestion = suggestion
    }

    private func removeFlowSourceHighlights() {
        guard let suggestion = highlightedFlowSuggestion, let layoutManager else { return }
        highlightedFlowSuggestion = nil
        for range in flowSourceHighlightRanges(for: suggestion) {
            layoutManager.removeTemporaryAttribute(
                .foregroundColor,
                forCharacterRange: range
            )
            layoutManager.removeTemporaryAttribute(
                .spellingState,
                forCharacterRange: range
            )
            layoutManager.invalidateDisplay(forCharacterRange: range)
        }
        flowSearchHighlightReapplyHandler?()
    }

    private func flowSourceHighlightRanges(for suggestion: EditorFlowSuggestion) -> [NSRange] {
        let source = string as NSString
        guard suggestion.sentenceRange.location >= 0,
              NSMaxRange(suggestion.sentenceRange) <= source.length
        else { return [] }
        return [source.paragraphRange(for: suggestion.sentenceRange)]
    }

    private func isFlowSuggestionExact(_ suggestion: EditorFlowSuggestion) -> Bool {
        flowSuggestion == suggestion
            && !hasMarkedText()
            && suggestion.matches(
                documentID: suggestion.documentID,
                revision: suggestion.revision,
                text: string,
                selectedRange: selectedRange()
            )
    }

    private func refreshFlowAccessibilityPresentation() {
        let repairHelp = flowSuggestion?.accessibilityText
        setAccessibilityHelp(
            repairHelp
                ?? flowProseSuggestion?.accessibilityText
                ?? flowSettlement?.accessibilityAnnouncement
        )
        refreshFlowAccessibilityActions()
    }

    private func refreshFlowAccessibilityActions() {
        if let suggestion = flowSuggestion {
            let changes = suggestion.exactChangeDescription
            let proposal = suggestion.correctedSentence
            let primary = NSAccessibilityCustomAction(
                name: "Apply correction: \(proposal). Changes: \(changes)",
                handler: { [weak self] in
                    guard let self, self.flowSuggestion == suggestion else { return false }
                    guard NSApp.isActive else { return false }
                    self.isFlowExplicitConfirmationInProgress = true
                    defer { self.isFlowExplicitConfirmationInProgress = false }
                    return self.applyFlowSuggestion(suggestion)
                }
            )
            let dismiss = NSAccessibilityCustomAction(
                name: "Dismiss correction: \(proposal). Changes: \(changes)",
                handler: { [weak self] in
                    guard let self, self.flowSuggestion == suggestion else { return false }
                    self.flowSuggestionDismissalHandler?()
                    return true
                }
            )
            var actions = [primary]
            if suggestion.reviewAlternatives != nil {
                actions.append(NSAccessibilityCustomAction(
                    name: "Show next correction alternative",
                    handler: { [weak self] in
                        self?.cycleFlowReviewAlternative() == true
                    }
                ))
            }
            actions.append(dismiss)
            setAccessibilityCustomActions(actions)
            return
        }
        if let suggestion = flowProseSuggestion {
            let accept = NSAccessibilityCustomAction(
                name: "Accept completion: \(suggestion.continuation)",
                handler: { [weak self] in
                    guard let self, self.flowProseSuggestion == suggestion else { return false }
                    guard NSApp.isActive else { return false }
                    self.isFlowExplicitConfirmationInProgress = true
                    defer { self.isFlowExplicitConfirmationInProgress = false }
                    return self.flowProseSuggestionAcceptanceHandler?(suggestion, false) == true
                }
            )
            let acceptWord = NSAccessibilityCustomAction(
                name: "Accept next completion word",
                handler: { [weak self] in
                    guard let self, self.flowProseSuggestion == suggestion else { return false }
                    guard NSApp.isActive else { return false }
                    self.isFlowExplicitConfirmationInProgress = true
                    defer { self.isFlowExplicitConfirmationInProgress = false }
                    return self.flowProseSuggestionAcceptanceHandler?(suggestion, true) == true
                }
            )
            let dismiss = NSAccessibilityCustomAction(
                name: "Dismiss completion",
                handler: { [weak self] in
                    guard let self, self.flowProseSuggestion == suggestion else { return false }
                    self.flowSuggestionDismissalHandler?()
                    return true
                }
            )
            setAccessibilityCustomActions([accept, acceptWord, dismiss])
            return
        }
        if flowSettlement != nil {
            setAccessibilityCustomActions([
                NSAccessibilityCustomAction(
                    name: "Undo settled correction",
                    handler: { [weak self] in
                        self?.revertFlowSettlementIfPossible() == true
                    }
                ),
            ])
            return
        }
        setAccessibilityCustomActions(nil)
    }

    private func drawFlowProseSuggestionIfNeeded(in dirtyRect: NSRect) {
        guard flowSuggestion == nil,
              let suggestion = flowProseSuggestion,
              window?.firstResponder === self,
              selectedRange() == suggestion.selectedRange,
              suggestion.caretUTF16Offset <= (string as NSString).length,
              let overlay = makeFlowOverlay(
                covering: NSRange(location: suggestion.caretUTF16Offset, length: 0)
              )
        else { return }
        let fade = flowRevealProgress(since: flowProsePresentedAt, duration: 0.18)
        var attributes = flowInsertionAttributes(at: suggestion.caretUTF16Offset)
        attributes[.foregroundColor] = flowCuePalette.ghostText.withAlphaComponent(
            0.20 + 0.48 * fade
        )
        let inserted = NSAttributedString(
            string: suggestion.continuation,
            attributes: attributes
        )
        let characterRange = NSRange(
            location: suggestion.caretUTF16Offset - overlay.start,
            length: inserted.length
        )
        overlay.storage.insert(inserted, at: characterRange.location)
        overlay.layoutManager.ensureLayout(for: overlay.textContainer)
        let glyphRange = overlay.layoutManager.glyphRange(
            forCharacterRange: characterRange,
            actualCharacterRange: nil
        )
        let origin = overlay.origin
        let bounds = overlay.layoutManager.boundingRect(
            forGlyphRange: glyphRange,
            in: overlay.textContainer
        ).offsetBy(dx: origin.x, dy: origin.y)
        guard visibleRect.insetBy(dx: -1, dy: -1).contains(bounds),
              bounds.insetBy(dx: -4, dy: -4).intersects(dirtyRect)
        else { return }
        overlay.layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: origin)
        if let lastRect = flowLastGlyphRect(
            layoutManager: overlay.layoutManager,
            textContainer: overlay.textContainer,
            characterRange: characterRange
        ) {
            drawFlowHint(
                groups: [("⇥", "word")],
                trailingText: "· hold for all",
                after: lastRect.offsetBy(dx: origin.x, dy: origin.y),
                revealDate: flowProsePresentedAt
            )
        }
        lastRenderedFlowProseSuggestion = suggestion
    }

    func canDirectlyAcceptFlowProseSuggestion(
        _ suggestion: EditorFlowProseSuggestion
    ) -> Bool {
        lastRenderedFlowProseSuggestion == suggestion
            && window?.firstResponder === self
            && selectedRange() == suggestion.selectedRange
            && flowProseSuggestionIsFullyVisible(suggestion)
    }

    func markFlowProseSuggestionAsRendered(_ suggestion: EditorFlowProseSuggestion) {
        guard flowProseSuggestion == suggestion,
              window?.firstResponder === self,
              selectedRange() == suggestion.selectedRange,
              flowProseSuggestionIsFullyVisible(suggestion)
        else { return }
        lastRenderedFlowProseSuggestion = suggestion
    }

    private func scheduleFlowProseGeometryValidation() {
        lastRenderedFlowProseSuggestion = nil
        guard let suggestion = flowProseSuggestion else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.flowProseSuggestion == suggestion
            else { return }
            if let layoutManager = self.layoutManager,
               let textContainer = self.textContainer {
                layoutManager.ensureLayout(for: textContainer)
            }
            self.cancelFlowProseSuggestionIfNotFullyVisible()
        }
    }

    private func cancelFlowProseSuggestionIfNotFullyVisible() {
        guard let suggestion = flowProseSuggestion,
              !flowProseSuggestionIsFullyVisible(suggestion)
        else { return }
        lastRenderedFlowProseSuggestion = nil
        if let flowProseSuggestionCancellationHandler {
            flowProseSuggestionCancellationHandler()
        } else {
            flowProseSuggestion = nil
        }
    }

    func visibleFlowProseContinuation(
        _ continuation: String,
        atUTF16Offset offset: Int
    ) -> String? {
        let probe = EditorFlowProseSuggestion(
            documentID: flowProseSuggestion?.documentID ?? "",
            revision: flowProseSuggestion?.revision ?? 0,
            sourceUTF16Length: (string as NSString).length,
            selectedRange: NSRange(location: offset, length: 0),
            continuation: continuation
        )
        return flowProseSuggestionIsFullyVisible(probe) ? continuation : nil
    }

    private func drawFlowSuggestionIfNeeded(in dirtyRect: NSRect) {
        guard let suggestion = flowSuggestion,
              window?.firstResponder === self,
              suggestion.acceptance == .reviewOnly,
              selectedRange() == suggestion.selectedRange,
              suggestion.caretUTF16Offset <= (string as NSString).length,
              NSMaxRange(suggestion.sentenceRange) <= (string as NSString).length,
              let overlay = makeFlowOverlay(covering: suggestion.sentenceRange),
              let sourceStorage = textStorage
        else { return }
        applyFlowSourceHighlightsIfNeeded()
        let documentLength = (string as NSString).length
        let sourceParagraphLength = overlay.storage.length
        var attributes = flowInsertionAttributes(at: suggestion.sentenceRange.location)
        attributes[.foregroundColor] = flowCuePalette.primaryText
        let replacement = NSAttributedString(
            string: suggestion.correctedSentence,
            attributes: attributes
        )
        let localSentence = NSRange(
            location: suggestion.sentenceRange.location - overlay.start,
            length: suggestion.sentenceRange.length
        )
        overlay.storage.replaceCharacters(in: localSentence, with: replacement)
        let delta = replacement.length - suggestion.sentenceRange.length
        let correctedParagraph = NSRange(
            location: 0,
            length: max(0, sourceParagraphLength + delta)
        )
        guard NSMaxRange(correctedParagraph) <= overlay.storage.length else { return }
        overlay.storage.removeAttribute(.backgroundColor, range: correctedParagraph)
        overlay.layoutManager.ensureLayout(for: overlay.textContainer)
        let glyphRange = overlay.layoutManager.glyphRange(
            forCharacterRange: correctedParagraph,
            actualCharacterRange: nil
        )
        let origin = overlay.origin
        let bounds = overlay.layoutManager.boundingRect(
            forGlyphRange: glyphRange,
            in: overlay.textContainer
        ).offsetBy(dx: origin.x, dy: origin.y)
        guard bounds.intersects(visibleRect),
              bounds.insetBy(dx: -4, dy: -34).intersects(dirtyRect),
              sourceStorage.length == (string as NSString).length
        else { return }
        let workspace = NSWorkspace.shared
        let highlightColor = flowCorrectionHighlightColor(
            increaseContrast: workspace.accessibilityDisplayShouldIncreaseContrast,
            reduceMotion: workspace.accessibilityDisplayShouldReduceMotion
        )
        for highlight in suggestion.correctionHighlights(
            correctedDocumentUTF16Length: documentLength + delta
        ) where highlight.range.length > 0 {
            let localHighlight = NSRange(
                location: highlight.range.location - overlay.start,
                length: highlight.range.length
            )
            guard localHighlight.location >= 0,
                  NSMaxRange(localHighlight) <= overlay.storage.length
            else { continue }
            let highlightGlyphRange = overlay.layoutManager.glyphRange(
                forCharacterRange: localHighlight,
                actualCharacterRange: nil
            )
            let highlightRect = overlay.layoutManager.boundingRect(
                forGlyphRange: highlightGlyphRange,
                in: overlay.textContainer
            ).offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -2, dy: -1)
            guard highlightRect.intersects(dirtyRect) else { continue }
            highlightColor.setFill()
            NSBezierPath(
                roundedRect: highlightRect,
                xRadius: max(2, (3 * max(0.1, zoomScale)).rounded()),
                yRadius: max(2, (3 * max(0.1, zoomScale)).rounded())
            ).fill()
        }
        overlay.layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: origin)
        let correctedSentenceRange = NSRange(
            location: localSentence.location,
            length: replacement.length
        )
        if let lastRect = flowLastGlyphRect(
            layoutManager: overlay.layoutManager,
            textContainer: overlay.textContainer,
            characterRange: correctedSentenceRange
        ) {
            var groups = [("⇥", "apply")]
            if suggestion.reviewAlternatives != nil {
                groups.append(("→", "next"))
            }
            groups.append(("Esc", "dismiss"))
            drawFlowHint(
                groups: groups,
                trailingText: nil,
                after: lastRect.offsetBy(dx: origin.x, dy: origin.y),
                revealDate: flowSuggestionPresentedAt
            )
        }
        lastRenderedFlowSuggestion = suggestion
    }

    /// Where a suggestion is measured and drawn: a copy of the paragraphs it touches, laid out on
    /// their own at the editor's width, and the container origin that puts their glyphs exactly
    /// over the editor's. Only those paragraphs are laid out, so drawing a completion or a review
    /// costs the same in a long note as in a short one.
    private struct FlowOverlay {
        let storage: NSTextStorage
        let layoutManager: NSLayoutManager
        let textContainer: NSTextContainer
        /// The document offset of the copy's first character.
        let start: Int
        /// The copy's container origin in the text view.
        let origin: NSPoint
    }

    private func makeFlowOverlay(covering range: NSRange) -> FlowOverlay? {
        guard let sourceStorage = textStorage,
              let sourceContainer = textContainer,
              let sourceLayoutManager = layoutManager,
              range.location >= 0,
              NSMaxRange(range) <= sourceStorage.length
        else { return nil }
        let source = sourceStorage.string as NSString
        var paragraphs = source.paragraphRange(for: range)
        if paragraphs.length == 0, range.location > 0 {
            // The empty last line: the copy ends with the line break before it.
            paragraphs = source.paragraphRange(for: NSRange(location: range.location - 1, length: 0))
        }
        guard paragraphs.length > 0, NSMaxRange(paragraphs) >= NSMaxRange(range) else { return nil }
        let storage = NSTextStorage(attributedString: sourceStorage.attributedSubstring(from: paragraphs))
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer(containerSize: sourceContainer.containerSize)
        container.lineFragmentPadding = sourceContainer.lineFragmentPadding
        container.widthTracksTextView = sourceContainer.widthTracksTextView
        container.heightTracksTextView = sourceContainer.heightTracksTextView
        container.lineBreakMode = sourceContainer.lineBreakMode
        container.maximumNumberOfLines = sourceContainer.maximumNumberOfLines
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)

        // The copy's first glyph goes where the editor draws the paragraph's first glyph. Lines
        // after it keep their spacing, since both lay the paragraph out the same way.
        sourceLayoutManager.ensureLayout(forCharacterRange: paragraphs)
        layoutManager.ensureLayout(for: container)
        guard let sourceGlyph = Self.flowGlyphOrigin(
                  ofCharacterAt: paragraphs.location,
                  in: sourceLayoutManager
              ),
              let copyGlyph = Self.flowGlyphOrigin(ofCharacterAt: 0, in: layoutManager)
        else { return nil }
        return FlowOverlay(
            storage: storage,
            layoutManager: layoutManager,
            textContainer: container,
            start: paragraphs.location,
            origin: NSPoint(
                x: textContainerOrigin.x + sourceGlyph.x - copyGlyph.x,
                y: textContainerOrigin.y + sourceGlyph.y - copyGlyph.y
            )
        )
    }

    /// Where the glyph of the character at `index` sits in its text container: its line
    /// fragment's origin plus its place on that line.
    private static func flowGlyphOrigin(
        ofCharacterAt index: Int,
        in layoutManager: NSLayoutManager
    ) -> NSPoint? {
        guard index < (layoutManager.textStorage?.length ?? 0) else { return nil }
        let glyph = layoutManager.glyphIndexForCharacter(at: index)
        guard glyph < layoutManager.numberOfGlyphs else { return nil }
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let location = layoutManager.location(forGlyphAt: glyph)
        return NSPoint(x: fragment.minX + location.x, y: fragment.minY + location.y)
    }

    func flowInsertionAttributes(at offset: Int) -> [NSAttributedString.Key: Any] {
        guard let textStorage, textStorage.length > 0 else { return typingAttributes }
        let index = min(max(0, offset == textStorage.length ? offset - 1 : offset), textStorage.length - 1)
        var attributes = textStorage.attributes(at: index, effectiveRange: nil)
        attributes[.font] = sourceFont ?? font ?? attributes[.font]
        attributes.removeValue(forKey: .backgroundColor)
        return attributes
    }

    private func flowProseSuggestionIsFullyVisible(_ suggestion: EditorFlowProseSuggestion) -> Bool {
        guard let bounds = flowProseSuggestionBounds(suggestion) else { return false }
        return !bounds.isEmpty && visibleRect.insetBy(dx: -1, dy: -1).contains(bounds)
    }

    /// Where a completion's text would be drawn, in the view's coordinates.
    func flowProseSuggestionBounds(_ suggestion: EditorFlowProseSuggestion) -> NSRect? {
        guard !suggestion.continuation.isEmpty,
              !suggestion.continuation.containsNewline,
              suggestion.caretUTF16Offset <= (string as NSString).length,
              let overlay = makeFlowOverlay(
                covering: NSRange(location: suggestion.caretUTF16Offset, length: 0)
              )
        else { return nil }
        let localCaret = suggestion.caretUTF16Offset - overlay.start
        overlay.storage.insert(
            NSAttributedString(
                string: suggestion.continuation,
                attributes: flowInsertionAttributes(at: suggestion.caretUTF16Offset)
            ),
            at: localCaret
        )
        overlay.layoutManager.ensureLayout(for: overlay.textContainer)
        let glyphRange = overlay.layoutManager.glyphRange(
            forCharacterRange: NSRange(
                location: localCaret,
                length: (suggestion.continuation as NSString).length
            ),
            actualCharacterRange: nil
        )
        return overlay.layoutManager.boundingRect(
            forGlyphRange: glyphRange,
            in: overlay.textContainer
        ).offsetBy(dx: overlay.origin.x, dy: overlay.origin.y)
    }

    private func flowLastGlyphRect(
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        characterRange: NSRange
    ) -> NSRect? {
        guard characterRange.length > 0 else { return nil }
        let lastCharacter = NSRange(location: NSMaxRange(characterRange) - 1, length: 1)
        let glyphRange = layoutManager.glyphRange(
            forCharacterRange: lastCharacter,
            actualCharacterRange: nil
        )
        let rect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
        return rect.isEmpty ? nil : rect
    }

    private func flowRevealProgress(since date: Date?, duration: TimeInterval) -> CGFloat {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let date,
              duration > 0
        else { return 1 }
        return min(1, max(0, Date().timeIntervalSince(date) / duration))
    }

    private func drawFlowHint(
        groups: [(String, String)],
        trailingText: String?,
        after anchor: NSRect,
        revealDate: Date?
    ) {
        // The shared shortcut label (design.md §4.4): keys in 12 rounded on a radius-6 `surf3` cap, the
        // action beside it in plain 12. Inline in a text line, the cap keeps a slimmer padding.
        let scale = max(0.1, zoomScale)
        let fontSize = max(9, (12 * scale * 2).rounded() / 2)
        let font = NSFont.systemFont(ofSize: fontSize, weight: .regular)
        let keyFont = font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: fontSize) } ?? font
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: flowCuePalette.secondaryText,
        ]
        let keyAttributes: [NSAttributedString.Key: Any] = [
            .font: keyFont,
            .foregroundColor: flowCuePalette.primaryText,
        ]
        let horizontalPadding = max(4, (6 * scale).rounded())
        let verticalPadding = max(1, (2 * scale).rounded())
        let keyActionGap = max(4, (6 * scale).rounded())
        let groupGap = max(7, (11 * scale).rounded())
        let textHeight = ceil(keyFont.ascender - keyFont.descender + keyFont.leading)
        let keyHeight = textHeight + verticalPadding * 2
        let glyphSide = MonknotGlyphSize.mark.rawValue * scale
        let widths = groups.map { key, action -> (CGFloat, CGFloat) in
            (
                (Self.flowKeyIcon(key) == nil ? ceil((key as NSString).size(withAttributes: keyAttributes).width) : glyphSide)
                    + horizontalPadding * 2,
                ceil((action as NSString).size(withAttributes: attributes).width)
            )
        }
        let trailingWidth = trailingText.map {
            ceil(($0 as NSString).size(withAttributes: attributes).width)
        } ?? 0
        let contentWidth = widths.enumerated().reduce(CGFloat.zero) { width, item in
            width + item.element.0 + keyActionGap + item.element.1
                + (item.offset == widths.count - 1 ? 0 : groupGap)
        } + (trailingText == nil ? 0 : groupGap + trailingWidth)
        let reveal = flowRevealProgress(since: revealDate, duration: 0.20)
        let translation = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            ? 0
            : -4 * (1 - reveal)
        let edgeInset = max(4, (8 * scale).rounded())
        var origin = NSPoint(
            x: anchor.maxX + max(6, (10 * scale).rounded()) + translation,
            y: anchor.midY - keyHeight / 2
        )
        // The text view draws only inside its text container (the centred column), so a hint that
        // would pass the column's edge goes below the line instead.
        let lineEnd = min(visibleRect.maxX, textContainerOrigin.x + (textContainer?.size.width ?? bounds.width))
        if origin.x + contentWidth > lineEnd - edgeInset {
            origin.x = lineFragmentOriginX(atUTF16Offset: selectedRange().location)
                ?? visibleRect.minX + edgeInset
            origin.x += translation
            origin.y = anchor.maxY + max(1, (2 * scale).rounded())
        }
        var x = origin.x
        for (index, group) in groups.enumerated() {
            let keyRect = NSRect(x: x, y: origin.y, width: widths[index].0, height: keyHeight)
            let keyRadius = max(3, (6 * scale).rounded())
            flowCuePalette.surface.setFill()
            NSBezierPath(roundedRect: keyRect, xRadius: keyRadius, yRadius: keyRadius).fill()
            if let icon = Self.flowKeyIcon(group.0) {
                drawFlowKey(icon, in: NSRect(
                    x: keyRect.midX - glyphSide / 2,
                    y: keyRect.midY - glyphSide / 2,
                    width: glyphSide,
                    height: glyphSide
                ))
            } else {
                let keyText = NSAttributedString(string: group.0, attributes: keyAttributes)
                let keySize = keyText.size()
                keyText.draw(at: NSPoint(
                    x: keyRect.midX - keySize.width / 2,
                    y: keyRect.midY - keySize.height / 2
                ))
            }
            x = keyRect.maxX + keyActionGap
            let action = NSAttributedString(string: group.1, attributes: attributes)
            let actionSize = action.size()
            action.draw(at: NSPoint(x: x, y: keyRect.midY - actionSize.height / 2))
            x += actionSize.width
            if index < groups.count - 1 { x += groupGap }
        }
        if let trailingText {
            x += groupGap
            let trailing = NSAttributedString(string: trailingText, attributes: attributes)
            let size = trailing.size()
            trailing.draw(at: NSPoint(x: x, y: origin.y + keyHeight / 2 - size.height / 2))
        }
    }

    /// The glyph a key's cap shows; nil for a key written out ("Esc").
    private static func flowKeyIcon(_ key: String) -> MonknotIcon? {
        switch key {
        case "⇥": return .tabKey
        case "→": return .forward
        case "⌫": return .deleteKey
        default: return nil
        }
    }

    private func drawFlowKey(_ icon: MonknotIcon, in rect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        var color = NSColor.labelColor.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { color = flowCuePalette.primaryText.cgColor }
        context.saveGState()
        MonknotIconRenderer.draw(
            icon,
            in: rect,
            lineWidth: MonknotGlyphSize.lineWidthBase * max(0.1, zoomScale),
            color: color,
            context: context
        )
        context.restoreGState()
    }

    func invalidateRenderedFlowSuggestion() {
        lastRenderedFlowSuggestion = nil
        needsDisplay = true
    }

    func hasRenderedFlowSuggestion(_ suggestion: EditorFlowSuggestion) -> Bool {
        lastRenderedFlowSuggestion == suggestion
            && window?.firstResponder === self
    }

    func canApplyRenderedFlowSuggestion(_ suggestion: EditorFlowSuggestion) -> Bool {
        guard lastRenderedFlowSuggestion == suggestion,
              window?.firstResponder === self,
              suggestion.acceptance == .reviewOnly,
              isFlowSuggestionExact(suggestion)
        else { return false }
        return true
    }

    func isFlowSuggestionAnchorVisible(_ suggestion: EditorFlowSuggestion) -> Bool {
        guard let anchor = caretRect(atUTF16Offset: NSMaxRange(suggestion.sentenceRange)) else {
            return false
        }
        return anchor.intersects(visibleRect)
    }

    private func lineFragmentOriginX(atUTF16Offset offset: Int) -> CGFloat? {
        let textLength = (string as NSString).length
        guard textLength > 0,
              let layoutManager,
              let textContainer
        else { return nil }
        layoutManager.ensureLayout(for: textContainer)
        let characterIndex = max(0, min(offset > 0 ? offset - 1 : offset, textLength - 1))
        let glyphIndex = layoutManager.glyphIndexForCharacter(at: characterIndex)
        let fragment = layoutManager.lineFragmentUsedRect(
            forGlyphAt: glyphIndex,
            effectiveRange: nil
        )
        return textContainerOrigin.x + fragment.minX
    }

    private func caretRect(atUTF16Offset offset: Int) -> NSRect? {
        guard let window,
              offset >= 0,
              offset <= (string as NSString).length
        else { return nil }
        var actualRange = NSRange(location: NSNotFound, length: 0)
        let screenRect = firstRect(
            forCharacterRange: NSRange(location: offset, length: 0),
            actualRange: &actualRange
        )
        guard screenRect.height > 0 else { return nil }
        let windowRect = window.convertFromScreen(screenRect)
        return convert(windowRect, from: nil)
    }

    private func markdownCommand(for event: NSEvent) -> MarkdownTextEditorCommand? {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock])
        let isCommandOnly = modifiers.isSubset(of: [.command]) && modifiers.contains(.command)
        let isCommandShift = modifiers.isSubset(of: [.command, .shift])
            && modifiers.contains(.command)
            && modifiers.contains(.shift)
        guard let key = event.charactersIgnoringModifiers?.lowercased() else { return nil }

        if isCommandOnly {
            switch key {
            case "b": return .bold
            case "i": return .italic
            case "e": return .code
            case "k": return .link
            default: return nil
            }
        }

        if isCommandShift, key == "7" {
            return .numberedList
        }

        if isCommandShift, key == "8" {
            return .bulletList
        }

        return nil
    }
}
