import Foundation
import NaturalLanguage

/// Validates an on-device model repair without encoding language vocabulary.
///
/// The model result is always presented for explicit review. This policy only
/// rejects structurally unsafe output and unrelated rewrites.
enum EditorFlowAIRepairValidator {
    private static let maximumEditCount = 12

    static func edits(
        originalSentence: String,
        candidateSentence: String
    ) -> [EditorFlowCorrectionEdit]? {
        let original = originalSentence as NSString
        let candidate = candidateSentence as NSString
        guard original.length > 0,
              candidate.length > 0,
              originalSentence != candidateSentence,
              candidate.length <= FlowSentenceRepairRequest.maximumSentenceUTF16Length,
              abs(candidate.length - original.length) <= max(32, original.length / 3),
              structuralTokens(in: originalSentence) == structuralTokens(in: candidateSentence),
              markdownDelimiterSignature(in: originalSentence)
                  == markdownDelimiterSignature(in: candidateSentence),
              enclosureSignature(in: originalSentence) == enclosureSignature(in: candidateSentence),
              symbolSignature(in: originalSentence) == symbolSignature(in: candidateSentence),
              normalizedEditDistanceIsBounded(
                  from: originalSentence,
                  to: candidateSentence
              ),
              let edits = differenceEdits(
                  originalSentence: originalSentence,
                  candidateSentence: candidateSentence
              ),
              !edits.isEmpty,
              edits.count <= maximumEditCount
        else { return nil }

        return edits
    }

    private static func wordRanges(in text: String) -> [NSRange] {
        var ranges: [NSRange] = []
        text.enumerateSubstrings(
            in: text.startIndex..<text.endIndex,
            options: [.byWords, .substringNotRequired]
        ) { _, range, _, _ in
            ranges.append(NSRange(range, in: text))
        }
        return ranges
    }

    /// Uses exact words only as diff anchors. It does not classify or interpret them.
    private static func differenceEdits(
        originalSentence: String,
        candidateSentence: String
    ) -> [EditorFlowCorrectionEdit]? {
        let originalSource = originalSentence as NSString
        let candidateSource = candidateSentence as NSString
        let originalWordRanges = wordRanges(in: originalSentence)
        let candidateWordRanges = wordRanges(in: candidateSentence)
        let originalWords = originalWordRanges.map { originalSource.substring(with: $0) }
        let candidateWords = candidateWordRanges.map { candidateSource.substring(with: $0) }

        var lengths = Array(
            repeating: Array(repeating: 0, count: candidateWords.count + 1),
            count: originalWords.count + 1
        )
        for originalIndex in originalWords.indices.reversed() {
            for candidateIndex in candidateWords.indices.reversed() {
                if originalWords[originalIndex] == candidateWords[candidateIndex] {
                    lengths[originalIndex][candidateIndex] =
                        lengths[originalIndex + 1][candidateIndex + 1] + 1
                } else {
                    lengths[originalIndex][candidateIndex] = max(
                        lengths[originalIndex + 1][candidateIndex],
                        lengths[originalIndex][candidateIndex + 1]
                    )
                }
            }
        }

        var matches: [(original: Int, candidate: Int)] = []
        var originalIndex = 0
        var candidateIndex = 0
        while originalIndex < originalWords.count,
              candidateIndex < candidateWords.count {
            if originalWords[originalIndex] == candidateWords[candidateIndex] {
                matches.append((originalIndex, candidateIndex))
                originalIndex += 1
                candidateIndex += 1
            } else if lengths[originalIndex + 1][candidateIndex]
                        >= lengths[originalIndex][candidateIndex + 1] {
                originalIndex += 1
            } else {
                candidateIndex += 1
            }
        }

        func trimSharedNonlexicalEdges(
            original: NSRange,
            candidate: NSRange
        ) -> (original: NSRange, candidate: NSRange) {
            var original = original
            var candidate = candidate
            let lexical = CharacterSet.alphanumerics
            while original.length > 0, candidate.length > 0 {
                let originalCharacter = originalSource.rangeOfComposedCharacterSequence(
                    at: original.location
                )
                let candidateCharacter = candidateSource.rangeOfComposedCharacterSequence(
                    at: candidate.location
                )
                let originalText = originalSource.substring(with: originalCharacter)
                let candidateText = candidateSource.substring(with: candidateCharacter)
                guard originalText == candidateText,
                      originalText.rangeOfCharacter(from: lexical) == nil
                else { break }
                original.location += originalCharacter.length
                original.length -= originalCharacter.length
                candidate.location += candidateCharacter.length
                candidate.length -= candidateCharacter.length
            }
            while original.length > 0, candidate.length > 0 {
                let originalCharacter = originalSource.rangeOfComposedCharacterSequence(
                    at: NSMaxRange(original) - 1
                )
                let candidateCharacter = candidateSource.rangeOfComposedCharacterSequence(
                    at: NSMaxRange(candidate) - 1
                )
                let originalText = originalSource.substring(with: originalCharacter)
                let candidateText = candidateSource.substring(with: candidateCharacter)
                guard originalText == candidateText,
                      originalText.rangeOfCharacter(from: lexical) == nil
                else { break }
                original.length -= originalCharacter.length
                candidate.length -= candidateCharacter.length
            }
            return (original, candidate)
        }

        var pairedRanges: [(original: NSRange, candidate: NSRange)] = []
        var originalOffset = 0
        var candidateOffset = 0
        for match in matches {
            let originalAnchor = originalWordRanges[match.original]
            let candidateAnchor = candidateWordRanges[match.candidate]
            let gap = trimSharedNonlexicalEdges(
                original: NSRange(
                    location: originalOffset,
                    length: originalAnchor.location - originalOffset
                ),
                candidate: NSRange(
                    location: candidateOffset,
                    length: candidateAnchor.location - candidateOffset
                )
            )
            if originalSource.substring(with: gap.original)
                != candidateSource.substring(with: gap.candidate) {
                pairedRanges.append(gap)
            }
            originalOffset = NSMaxRange(originalAnchor)
            candidateOffset = NSMaxRange(candidateAnchor)
        }
        let finalGap = trimSharedNonlexicalEdges(
            original: NSRange(
                location: originalOffset,
                length: originalSource.length - originalOffset
            ),
            candidate: NSRange(
                location: candidateOffset,
                length: candidateSource.length - candidateOffset
            )
        )
        if originalSource.substring(with: finalGap.original)
            != candidateSource.substring(with: finalGap.candidate) {
            pairedRanges.append(finalGap)
        }
        guard !pairedRanges.isEmpty else { return nil }

        let edits = pairedRanges.map { pair in
            EditorFlowCorrectionEdit(
                range: pair.original,
                originalText: originalSource.substring(with: pair.original),
                replacementText: candidateSource.substring(with: pair.candidate),
                kind: .grammar
            )
        }
        let rebuilt = NSMutableString(string: originalSentence)
        for edit in edits.reversed() {
            rebuilt.replaceCharacters(in: edit.range, with: edit.replacementText)
        }
        return rebuilt as String == candidateSentence ? edits : nil
    }

    /// Preserves authored tokens whose shape identifies code, identifiers, or numbers.
    private static func structuralTokens(in text: String) -> [String] {
        var result: [String] = []
        var token = ""

        func appendToken() {
            guard !token.isEmpty else { return }
            let isStructural = token.contains(where: { $0.isNumber })
                || token.contains("_")
                || token.contains("-")
                || token.dropFirst().contains(where: { $0.isUppercase })
            if isStructural {
                result.append(token)
            }
            token.removeAll(keepingCapacity: true)
        }

        for character in text {
            if character.isLetter || character.isNumber || character == "_" || character == "-" {
                token.append(character)
            } else {
                appendToken()
            }
        }
        appendToken()
        return result
    }

    private static func markdownDelimiterSignature(in text: String) -> String {
        let delimiters = CharacterSet(charactersIn: "*_`~")
        return String(text.unicodeScalars.filter(delimiters.contains))
    }

    private static func enclosureSignature(in text: String) -> String {
        let enclosures = CharacterSet(charactersIn: "()[]{}\"“”«»‹›")
        return String(text.unicodeScalars.filter(enclosures.contains))
    }

    private static func symbolSignature(in text: String) -> [UnicodeScalar] {
        text.unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
                return true
            default:
                return false
            }
        }
    }

    private static func normalizedEditDistanceIsBounded(
        from original: String,
        to candidate: String
    ) -> Bool {
        let left = Array(normalizedText(original))
        let right = Array(normalizedText(candidate))
        guard !left.isEmpty, !right.isEmpty else { return false }
        let maximumLength = max(left.count, right.count)
        return editDistance(left, right) * 2 <= maximumLength
    }

    private static func normalizedText(_ text: String) -> String {
        text.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: nil
        ).filter { $0.isLetter || $0.isNumber }
    }

    private static func editDistance(
        _ left: [Character],
        _ right: [Character]
    ) -> Int {
        var previous = Array(0...right.count)
        for leftIndex in left.indices {
            var current = Array(repeating: 0, count: right.count + 1)
            current[0] = leftIndex + 1
            for rightIndex in right.indices {
                current[rightIndex + 1] = min(
                    previous[rightIndex + 1] + 1,
                    current[rightIndex] + 1,
                    previous[rightIndex] + (left[leftIndex] == right[rightIndex] ? 0 : 1)
                )
            }
            previous = current
        }
        return previous[right.count]
    }
}

/// Which of the on-device model's edits to a sentence Flow offers. The model is told to fix only
/// spelling and grammar, yet a small model still restyles. Measured against human corrections of
/// real sentences (design.md §10.10), its edits to commas, capitals, added words, British and
/// American spellings and whole phrases matched a correction 11–32 % of the time, and its edits to
/// single words about 60 %, most of them to words Apple's checker had flagged. So Flow keeps only
/// edits to single words: a misspelled word, another form of the same word ("was" to "were"), a
/// word spelled almost the same ("their" to "there"), a word split or joined ("alot" to "a lot"),
/// a repeated word removed, a capital at the start of the sentence. It leaves out the other edits
/// and offers the rest of the answer, unless the answer rewrites a phrase: then none of it.
enum EditorFlowModelEditFilter {
    /// A word or phrase Apple's checker flagged, in the sentence's own UTF-16 offsets, with what
    /// Apple suggests for it.
    struct Flag: Equatable {
        let range: NSRange
        let kind: EditorFlowCorrectionKind
        let suggestions: [String]

        init(range: NSRange, kind: EditorFlowCorrectionKind, suggestions: [String] = []) {
            self.range = range
            self.kind = kind
            self.suggestions = suggestions
        }
    }

    enum Verdict: Equatable {
        /// A fix Flow offers.
        case keep
        /// A change of style: Flow leaves it out and may offer the answer's other edits.
        case drop
        /// The model rewrote a phrase: none of its answer is offered.
        case rewrite
    }

    /// The model's edits Flow offers, one word each, in order; nil when the answer rewrites a
    /// phrase. `edits` are `EditorFlowAIRepairValidator`'s, in `sentence`'s UTF-16 offsets.
    static func acceptedEdits(
        _ edits: [EditorFlowCorrectionEdit],
        in sentence: String,
        flags: [Flag],
        language: String? = nil
    ) -> [EditorFlowCorrectionEdit]? {
        var kept: [EditorFlowCorrectionEdit] = []
        for edit in edits {
            for piece in wordEdits(splitting: edit) {
                switch verdict(for: piece, in: sentence, flags: flags, language: language) {
                case .keep:
                    kept.append(piece)
                case .drop:
                    continue
                case .rewrite:
                    return nil
                }
            }
        }
        return kept
    }

    /// What Flow does with one of the model's edits (its range in `sentence`'s UTF-16 offsets).
    static func verdict(
        for edit: EditorFlowCorrectionEdit,
        in sentence: String,
        flags: [Flag],
        language: String? = nil
    ) -> Verdict {
        let oldWords = words(in: edit.originalText)
        let newWords = words(in: edit.replacementText)
        if oldWords == newWords {
            // Only punctuation or spacing changed: commas, stops and quotes are the writer's.
            return .drop
        }
        if punctuation(in: edit.originalText) != punctuation(in: edit.replacementText) {
            // Words and the punctuation between them changed together.
            return oldWords.count + newWords.count > 2 ? .rewrite : .drop
        }
        let touchingFlags = flags.filter { flag in
            NSIntersectionRange(flag.range, edit.range).length > 0
                || edit.range.length == 0
                    && edit.range.location >= flag.range.location
                    && edit.range.location <= NSMaxRange(flag.range)
        }
        switch (oldWords.count, newWords.count) {
        case (1, 1):
            return singleWordVerdict(
                from: oldWords[0],
                to: newWords[0],
                at: edit.range,
                in: sentence,
                flags: touchingFlags,
                language: language
            )
        case (1, 2), (2, 1):
            // "alot" to "a lot", "some times" to "sometimes": the same letters, in the same case
            // ("dockershim" is not "Docker Shim"). A hyphen for a space or a space for a hyphen
            // ("self hosted", "self-hosted") is the writer's style, and a word Apple's checker
            // flagged is split only as Apple suggests ("at least", not "data structures").
            guard letters(oldWords) == letters(newWords) else { return .rewrite }
            let hyphenated = { (words: [String]) in words.joined(separator: "-").lowercased() }
            let single = oldWords.count == 1 ? oldWords[0] : newWords[0]
            let pair = oldWords.count == 1 ? newWords : oldWords
            if single.contains("-"), single.lowercased() == hyphenated(pair) {
                return .drop
            }
            guard oldWords.joined().dropFirst() == newWords.joined().dropFirst() else { return .drop }
            if newWords.count == 2 {
                let split = newWords.joined(separator: " ")
                return touchingFlags.contains { $0.suggestions.contains(split) } ? .keep : .drop
            }
            return .keep
        case (0, 1):
            // An added word is most often an article the writer left out on purpose; one Apple's
            // grammar check asks for is kept.
            return touchingFlags.contains { $0.kind == .grammar } ? .keep : .drop
        case (1, 0):
            return isRepeatedWord(edit, in: sentence)
                || touchingFlags.contains { $0.kind == .grammar } ? .keep : .drop
        default:
            return .rewrite
        }
    }

    private static func singleWordVerdict(
        from old: String,
        to new: String,
        at range: NSRange,
        in sentence: String,
        flags: [Flag],
        language: String?
    ) -> Verdict {
        if old.lowercased() == new.lowercased() {
            // Capitals are the writer's, except at the start of a sentence and for "I".
            let startsSentence = range.location == firstWordLocation(in: sentence)
            let capitalizesFirstLetter = new.first?.isUppercase == true
                && old.first?.isLowercase == true
                && old.dropFirst() == new.dropFirst()
            return (startsSentence || old == "i") && capitalizesFirstLetter ? .keep : .drop
        }
        if isSpellingVariant(old, new) {
            // British and American spellings of the same word are both right.
            return .drop
        }
        if old.lowercased().replacingOccurrences(of: "-", with: "")
            == new.lowercased().replacingOccurrences(of: "-", with: "") {
            // A hyphen added or taken out ("videogames", "video-games") is the writer's style.
            return .drop
        }
        let a = Array(old.lowercased())
        let b = Array(new.lowercased())
        let distance = damerauLevenshtein(a, b)
        // A capitalized word past the start of the sentence is most often a name ("Shiftr",
        // "Robbinson"): it changes only to what Apple's checker suggests for it.
        let startsSentence = range.location == firstWordLocation(in: sentence)
        let isName = old.first?.isUppercase == true && !startsSentence
        if !flags.isEmpty {
            // A word Apple's checker flagged: one of Apple's suggestions. Where Apple had none,
            // a word spelled close to it; where it had some, only another spelling one letter
            // away ("owl" is not a fix for "owudl" when Apple suggests "would").
            if flags.contains(where: { $0.suggestions.contains(new) }) { return .keep }
            if isName { return .drop }
            let suggested = flags.contains { !$0.suggestions.isEmpty }
            let allowed = suggested ? 1 : max(2, max(a.count, b.count) / 4)
            return distance <= allowed ? .keep : .drop
        }
        if isName {
            return .drop
        }
        // A word Apple's checker accepted: only another form of it ("go" to "goes"), the same
        // letters with an apostrophe ("its" to "it's"), "a" and "an", or a word of four letters or
        // more spelled almost the same ("then" to "than") is a grammar fix rather than a new word.
        if let oldLemma = lemma(of: old, language: language),
           let newLemma = lemma(of: new, language: language),
           oldLemma == newLemma {
            return .keep
        }
        let apostrophes: Set<Character> = ["'", "’"]
        let bareA = a.filter { !apostrophes.contains($0) }
        let bareB = b.filter { !apostrophes.contains($0) }
        if bareA == bareB {
            return .keep
        }
        if a.contains(where: apostrophes.contains) != b.contains(where: apostrophes.contains),
           min(bareA.count, bareB.count) >= 3,
           damerauLevenshtein(bareA, bareB) <= 2 {
            // A contraction and the word it is mixed up with: "their" and "they're".
            return .keep
        }
        if Set([String(a), String(b)]) == ["a", "an"] {
            return .keep
        }
        return distance <= 2 && min(a.count, b.count) >= 4 && distance * 2 <= max(a.count, b.count)
            ? .keep
            : .drop
    }

    /// One edit per changed word when an edit changes words one for one ("recieved teh" to
    /// "received the", or "its" to ", it's"), so each word is judged alone. What changes between
    /// the words is punctuation, which Flow leaves to the writer, so it is not part of any edit.
    static func wordEdits(splitting edit: EditorFlowCorrectionEdit) -> [EditorFlowCorrectionEdit] {
        let oldRanges = wordRanges(in: edit.originalText)
        let newRanges = wordRanges(in: edit.replacementText)
        guard !oldRanges.isEmpty, oldRanges.count == newRanges.count else { return [edit] }
        let old = edit.originalText as NSString
        let new = edit.replacementText as NSString
        return zip(oldRanges, newRanges).compactMap { oldRange, newRange in
            let original = old.substring(with: oldRange)
            let replacement = new.substring(with: newRange)
            guard original != replacement else { return nil }
            return EditorFlowCorrectionEdit(
                range: NSRange(location: edit.range.location + oldRange.location, length: oldRange.length),
                originalText: original,
                replacementText: replacement,
                kind: edit.kind
            )
        }
    }

    /// Whether the edit removes a word that the word before or after it repeats.
    private static func isRepeatedWord(_ edit: EditorFlowCorrectionEdit, in sentence: String) -> Bool {
        guard let removed = words(in: edit.originalText).first?.lowercased() else { return false }
        let source = sentence as NSString
        let before = source.substring(to: max(0, min(source.length, edit.range.location)))
        let after = source.substring(from: min(source.length, NSMaxRange(edit.range)))
        return words(in: before).last?.lowercased() == removed
            || words(in: after).first?.lowercased() == removed
    }

    /// The words of `text`: letters and digits, with the apostrophes and hyphens inside them.
    static func words(in text: String) -> [String] {
        let source = text as NSString
        return wordRanges(in: text).map { source.substring(with: $0) }
    }

    /// Where the words of `text` are, in UTF-16 offsets.
    static func wordRanges(in text: String) -> [NSRange] {
        var ranges: [NSRange] = []
        var start: String.Index?
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            let next = text.index(after: index)
            let isInner = (character == "'" || character == "’" || character == "-")
                && start != nil
                && next < text.endIndex
                && (text[next].isLetter || text[next].isNumber)
            if character.isLetter || character.isNumber || isInner {
                if start == nil { start = index }
            } else if let wordStart = start {
                ranges.append(NSRange(wordStart..<index, in: text))
                start = nil
            }
            index = next
        }
        if let wordStart = start {
            ranges.append(NSRange(wordStart..<text.endIndex, in: text))
        }
        return ranges
    }

    /// The punctuation outside words, in order.
    private static func punctuation(in text: String) -> String {
        let source = text as NSString
        var result = ""
        var location = 0
        for range in wordRanges(in: text) {
            result += source.substring(with: NSRange(location: location, length: range.location - location))
            location = NSMaxRange(range)
        }
        result += source.substring(from: location)
        return result.filter { !$0.isWhitespace }
    }

    private static func letters(_ words: [String]) -> String {
        words.joined().lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static func firstWordLocation(in sentence: String) -> Int {
        wordRanges(in: sentence).first?.location ?? NSNotFound
    }

    /// Whether two spellings are the British and American forms of one word: colour and color,
    /// organise and organize, centre and center, travelled and traveled, licence and license.
    static func isSpellingVariant(_ left: String, _ right: String) -> Bool {
        let a = left.lowercased()
        let b = right.lowercased()
        guard a != b, a.count >= 5, b.count >= 5 else { return false }
        return americanized(a) == americanized(b)
    }

    private static func americanized(_ word: String) -> String {
        var value = word
        let rules: [(String, String)] = [
            ("isation", "ization"), ("ise", "ize"), ("yse", "yze"), ("our", "or"), ("tre", "ter"),
            ("ogue", "og"), ("ence", "ense"), ("lled", "led"), ("lling", "ling"), ("ller", "ler"),
        ]
        for (british, american) in rules {
            value = value.replacingOccurrences(of: british, with: american)
        }
        if value.count >= 6 {
            value = value.replacingOccurrences(of: "oe", with: "e").replacingOccurrences(of: "ae", with: "e")
        }
        return value
    }

    private static func lemma(of word: String, language: String?) -> String? {
        let tagger = NLTagger(tagSchemes: [.lemma])
        tagger.string = word
        if let language {
            tagger.setLanguage(NLLanguage(rawValue: language), range: word.startIndex..<word.endIndex)
        }
        return tagger.tag(at: word.startIndex, unit: .word, scheme: .lemma).0?.rawValue.lowercased()
    }

    /// Edits between two words, a swap of neighbouring letters counting as one.
    static func damerauLevenshtein(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var distances = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { distances[i][0] = i }
        for j in 0...b.count { distances[0][j] = j }
        for i in 1...a.count {
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                distances[i][j] = min(
                    distances[i - 1][j] + 1,
                    distances[i][j - 1] + 1,
                    distances[i - 1][j - 1] + cost
                )
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    distances[i][j] = min(distances[i][j], distances[i - 2][j - 2] + 1)
                }
            }
        }
        return distances[a.count][b.count]
    }
}
