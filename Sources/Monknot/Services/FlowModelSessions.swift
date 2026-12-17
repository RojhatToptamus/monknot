import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

/// Completions the on-device model already gave, so the same text before the caret gets its
/// completion back at once instead of asking the model again: after Backspace, after the caret
/// comes back, or after the user typed the first characters of a completion no longer on screen.
/// A context the model answered with nothing usable is remembered too, so it is not asked again.
final class FlowProseCompletionCache: @unchecked Sendable {
    enum Lookup: Equatable {
        /// What the model gave for this context, or the rest of it after what the user typed.
        case completion(continuation: String, continuesTypedText: Bool)
        /// The model was asked for this exact context and gave nothing that could be shown.
        case nothing
    }

    static let defaultCapacity = 64

    private struct Entry {
        let localeIdentifier: String
        /// The rest of the note the model read: a completion belongs to its note.
        let document: FlowCompletionDocument
        let context: String
        /// nil when the model gave nothing usable for the context.
        let continuation: String?
    }

    private let lock = NSLock()
    private let capacity: Int
    /// Least recently used first.
    private var entries: [Entry] = []

    init(capacity: Int = FlowProseCompletionCache.defaultCapacity) {
        self.capacity = max(1, capacity)
    }

    /// Remembers the model's answer for `request`: the continuation shown, or nil for none.
    func store(_ continuation: String?, for request: FlowProseCompletionRequest) {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll {
            $0.localeIdentifier == request.localeIdentifier
                && $0.document == request.document
                && $0.context == request.context
        }
        entries.append(Entry(
            localeIdentifier: request.localeIdentifier,
            document: request.document,
            context: request.context,
            continuation: continuation.flatMap { $0.isEmpty ? nil : $0 }
        ))
        if entries.count > capacity {
            entries.removeFirst(entries.count - capacity)
        }
    }

    /// The remembered answer for `request`'s context, or for a context it extends by the start of
    /// that context's completion; nil when there is none.
    func lookup(_ request: FlowProseCompletionRequest) -> Lookup? {
        lock.lock()
        defer { lock.unlock() }
        let context = request.context as NSString
        for index in entries.indices.reversed() {
            let entry = entries[index]
            guard entry.localeIdentifier == request.localeIdentifier,
                  entry.document == request.document
            else { continue }
            if entry.context == request.context {
                touch(index)
                return entry.continuation.map {
                    .completion(continuation: $0, continuesTypedText: false)
                } ?? .nothing
            }
            guard let continuation = entry.continuation,
                  let rest = Self.rest(
                    of: continuation as NSString,
                    afterTyping: context,
                    beyond: entry.context as NSString
                  )
            else { continue }
            touch(index)
            return .completion(continuation: rest, continuesTypedText: true)
        }
        return nil
    }

    func removeAll() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }

    private func touch(_ index: Int) {
        let entry = entries.remove(at: index)
        entries.append(entry)
    }

    /// What is left of `continuation` once `context` is `cachedContext` followed by its start: the
    /// user typed the first characters of the completion. nil when the text after `cachedContext`
    /// is not the completion's start, or nothing worth showing is left.
    private static func rest(
        of continuation: NSString,
        afterTyping context: NSString,
        beyond cachedContext: NSString
    ) -> String? {
        // Literal comparisons: canonically equivalent text of another length must not match.
        guard context.length > cachedContext.length,
              context.range(of: cachedContext as String, options: [.anchored, .literal]).location == 0
        else { return nil }
        let typed = context.substring(from: cachedContext.length)
        let typedLength = (typed as NSString).length
        guard typedLength < continuation.length,
              continuation.range(of: typed, options: [.anchored, .literal]).location == 0,
              continuation.rangeOfComposedCharacterSequence(at: typedLength).location == typedLength
        else { return nil }
        let rest = continuation.substring(from: typedLength)
        guard rest.unicodeScalars.contains(where: {
            CharacterSet.alphanumerics.contains($0)
        }) else { return nil }
        return rest
    }
}

/// The model's answers for sentences it repaired, by locale and exact text, so a sentence the
/// writer comes back to gets the same answer at once. Only answers are kept: a call that failed or
/// ran out of time is asked again.
final class FlowSentenceRepairAnswers: @unchecked Sendable {
    static let defaultCapacity = 64

    private struct Key: Hashable {
        let localeIdentifier: String
        let sentence: String
    }

    private let lock = NSLock()
    private let capacity: Int
    private var answers: [Key: FlowModelOutcome] = [:]
    /// Least recently used first.
    private var order: [Key] = []

    init(capacity: Int = FlowSentenceRepairAnswers.defaultCapacity) {
        self.capacity = max(1, capacity)
    }

    func answer(for request: FlowSentenceRepairRequest) -> FlowModelOutcome? {
        let key = Key(localeIdentifier: request.localeIdentifier, sentence: request.sentence)
        lock.lock()
        defer { lock.unlock() }
        guard let answer = answers[key] else { return nil }
        order.removeAll { $0 == key }
        order.append(key)
        return answer
    }

    func store(_ outcome: FlowModelOutcome, for request: FlowSentenceRepairRequest) {
        let key = Key(localeIdentifier: request.localeIdentifier, sentence: request.sentence)
        lock.lock()
        defer { lock.unlock() }
        answers[key] = outcome
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > capacity {
            answers[order.removeFirst()] = nil
        }
    }

    func removeAll() {
        lock.lock()
        answers.removeAll()
        order.removeAll()
        lock.unlock()
    }
}

/// Where a streamed completion has said all Flow can show: one line of at most
/// `FlowProseCompletionSanitizer.maximumVisibleWordCount` words. The model is not left to write
/// what would be cut off anyway, nor a second line, which would make the whole answer unusable.
enum FlowProseCompletionStream {
    /// The part of `partial` worth keeping, and whether the model can stop there.
    static func cut(_ partial: String) -> (text: String, isFinal: Bool) {
        guard let start = partial.firstIndex(where: { !$0.isWhitespace }) else {
            return (partial, false)
        }
        // A line break after the first words ends the completion; one before them is leading
        // space the sanitizer trims.
        if let lineBreak = partial[start...].firstIndex(where: \.isNewline) {
            return (String(partial[..<lineBreak]), true)
        }
        if partial.count >= maximumStreamedGraphemeCount {
            // The sanitizer keeps only whole words within its own, shorter limit.
            return (String(partial.prefix(maximumStreamedGraphemeCount)), true)
        }
        // Once a word past the last one shown has begun, the words shown are all complete.
        var wordCount = 0
        let body = partial[start...]
        body.enumerateSubstrings(
            in: body.startIndex..<body.endIndex,
            options: [.byWords, .substringNotRequired]
        ) { _, _, _, stop in
            wordCount += 1
            if wordCount > FlowProseCompletionSanitizer.maximumVisibleWordCount {
                stop = true
            }
        }
        return (partial, wordCount > FlowProseCompletionSanitizer.maximumVisibleWordCount)
    }

    /// The sanitizer refuses a completion this long, so there is no point waiting for more.
    static let maximumStreamedGraphemeCount = 96
}

#if canImport(FoundationModels)
/// One prewarmed, single-use `LanguageModelSession` kept ready for the next request of one kind.
/// Each request still gets a session of its own, so no text from one request reaches another.
///
/// The on-device model answers one request at a time for the whole system, and prewarming takes a
/// turn too, so a session is prewarmed only when the model has been idle long enough to have gone
/// cold, on the first keys after that: a prewarm between two requests would only delay the second.
@available(macOS 26.0, *)
final class FlowPrewarmedSession: @unchecked Sendable {
    /// How long the model must have been unused before typing prewarms it.
    static let idleBeforePrewarm: TimeInterval = 5

    private let lock = NSLock()
    private var spare: (key: String, session: LanguageModelSession)?
    private let makeSession: @Sendable () -> LanguageModelSession

    init(makeSession: @escaping @Sendable () -> LanguageModelSession) {
        self.makeSession = makeSession
    }

    /// Makes the spare session for requests under `key` and asks the system to load the model and
    /// process the instructions and `promptPrefix`, the start every such prompt shares, unless a
    /// spare is ready or the model is in use or was used moments ago.
    func prewarm(key: String, promptPrefix: String?) {
        guard FlowModelActivity.shared.isIdle(for: Self.idleBeforePrewarm) else { return }
        lock.lock()
        if let spare, spare.key == key {
            lock.unlock()
            return
        }
        let session = makeSession()
        spare = (key, session)
        lock.unlock()
        session.prewarm(promptPrefix: promptPrefix.map { Prompt($0) })
    }

    /// The spare session made for `key`, or a new one. The session answers one request.
    func take(key: String) -> LanguageModelSession {
        lock.lock()
        defer { lock.unlock() }
        if let spare, spare.key == key {
            self.spare = nil
            return spare.session
        }
        spare = nil
        return makeSession()
    }
}

/// When Monknot last used the on-device model, across completions and repairs.
final class FlowModelActivity: @unchecked Sendable {
    static let shared = FlowModelActivity()

    private let lock = NSLock()
    private var callsInFlight = 0
    private var lastCallEndedAt: TimeInterval?

    /// Runs `operation` as one use of the model.
    func use<Value>(_ operation: () async throws -> Value) async rethrows -> Value {
        lock.withLock { callsInFlight += 1 }
        defer {
            lock.withLock {
                callsInFlight -= 1
                lastCallEndedAt = ProcessInfo.processInfo.systemUptime
            }
        }
        return try await operation()
    }

    /// Whether nothing uses the model and nothing has for `interval`.
    func isIdle(for interval: TimeInterval) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard callsInFlight == 0 else { return false }
        guard let lastCallEndedAt else { return true }
        return ProcessInfo.processInfo.systemUptime - lastCallEndedAt >= interval
    }
}
#endif
