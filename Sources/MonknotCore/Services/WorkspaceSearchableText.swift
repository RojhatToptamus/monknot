import Foundation

/// What a search looks for, with the folded form `WorkspaceSearchableText` compares first.
struct WorkspaceSearchNeedle: Sendable {
    let query: String
    let options: MonknotSearchOptions
    /// Nil when folding could miss a match of this query, so every line is compared.
    fileprivate let folded: [UInt8]?

    init(query: String, options: MonknotSearchOptions) {
        self.query = query
        self.options = options
        folded = WorkspaceSearchableText.folded(query).map { Array($0.utf8) }
    }
}

/// A text split into lines, with a copy of them in one case and without accents.
///
/// Foundation compares text slowly because it folds case and accents, and joins composed
/// characters, as it goes. A byte search in the folded copy finds the few lines that can match, and
/// Foundation then decides on those lines alone, so the matches are the ones it finds by itself.
struct WorkspaceSearchableText: Sendable {
    private struct Line {
        var start: UInt32
        var end: UInt32
        var foldedStart: UInt32
    }

    /// The text as UTF-8.
    private let bytes: [UInt8]
    /// Every line folded and ended by a line feed. Empty for a line that cannot be folded.
    private let folded: [UInt8]
    private let lines: [Line]
    /// The lines that cannot be folded, which every search compares.
    private let unfoldedLines: [UInt32]

    /// What the text holds in memory, in bytes.
    var byteCount: Int {
        bytes.capacity + folded.capacity
            + lines.capacity * MemoryLayout<Line>.stride
            + unfoldedLines.capacity * MemoryLayout<UInt32>.stride
    }

    init(_ text: String) {
        let bytes = Array(text.utf8)
        var folded: [UInt8] = []
        var lines: [Line] = []
        var unfoldedLines: [UInt32] = []
        folded.reserveCapacity(bytes.count + 1)

        bytes.withUnsafeBufferPointer { source in
            var start = 0
            while start < source.count {
                var end = start
                var isASCII = true
                var separator = 0
                while end < source.count {
                    let byte = source[end]
                    if byte >= 0x80 {
                        separator = Self.separatorLength(in: source, at: end)
                        if separator > 0 { break }
                        isASCII = false
                    } else if byte == 0x0A || byte == 0x0D {
                        separator = byte == 0x0D && end + 1 < source.count && source[end + 1] == 0x0A ? 2 : 1
                        break
                    }
                    end += 1
                }

                lines.append(Line(start: UInt32(start), end: UInt32(end), foldedStart: UInt32(folded.count)))
                let line = UnsafeBufferPointer(rebasing: source[start..<end])
                if isASCII {
                    folded.append(contentsOf: line.lazy.map(Self.lowercased))
                } else if let foldedLine = Self.folded(String(decoding: line, as: UTF8.self)) {
                    folded.append(contentsOf: foldedLine.utf8)
                } else {
                    unfoldedLines.append(UInt32(lines.count - 1))
                }
                folded.append(0x0A)
                start = end + separator
            }
        }

        self.bytes = bytes
        self.folded = folded
        self.lines = lines
        self.unfoldedLines = unfoldedLines
    }

    /// Calls `body` for each line that has a match, in order, with the line's index, its text and
    /// the matches' UTF-16 ranges in it, until `body` returns false.
    func forEachMatchingLine(
        of needle: WorkspaceSearchNeedle,
        _ body: (_ index: Int, _ line: String, _ ranges: [NSRange]) -> Bool
    ) {
        guard let query = needle.folded else {
            for index in lines.indices where !compare(index, with: needle, body) { return }
            return
        }

        var unfolded = unfoldedLines[...]
        var searchStart = 0
        while true {
            let candidate = nextLine(containing: query, from: searchStart)
            while let index = unfolded.first, index < candidate ?? lines.count {
                unfolded.removeFirst()
                guard compare(Int(index), with: needle, body) else { return }
            }
            guard let candidate else { return }
            guard compare(candidate, with: needle, body) else { return }
            guard candidate + 1 < lines.count else { return }
            searchStart = Int(lines[candidate + 1].foldedStart)
        }
    }

    private func compare(
        _ index: Int,
        with needle: WorkspaceSearchNeedle,
        _ body: (Int, String, [NSRange]) -> Bool
    ) -> Bool {
        let line = String(decoding: bytes[Int(lines[index].start)..<Int(lines[index].end)], as: UTF8.self)
        let ranges = MonknotTextSearch.matchingRanges(of: needle.query, in: line, options: needle.options)
        return ranges.isEmpty || body(index, line, ranges)
    }

    /// The first line from the folded offset `start` on whose folded text holds `query`.
    private func nextLine(containing query: [UInt8], from start: Int) -> Int? {
        let offset: Int? = folded.withUnsafeBytes { haystack in
            query.withUnsafeBytes { needle in
                guard start < haystack.count, let base = haystack.baseAddress, let needleBase = needle.baseAddress,
                      let found = memmem(base + start, haystack.count - start, needleBase, needle.count)
                else { return nil }
                return UnsafeRawPointer(found) - base
            }
        }
        guard let offset else { return nil }
        // The last line that starts at or before the match.
        var low = 0
        var high = lines.count
        while low + 1 < high {
            let middle = (low + high) / 2
            if Int(lines[middle].foldedStart) <= offset {
                low = middle
            } else {
                high = middle
            }
        }
        return low
    }

    // MARK: - Folding

    /// `text` in one case and without accents, or nil when it holds a character that Foundation
    /// matches in a way folding does not show.
    fileprivate static func folded(_ text: String) -> String? {
        // Foundation composes some characters past U+FFFF, and some loose Korean letters, into others.
        guard text.unicodeScalars.allSatisfy({ $0.value <= 0xFFFF && !(0x1100...0x11FF).contains($0.value) }) else {
            return nil
        }
        let composed = text.precomposedStringWithCanonicalMapping
        guard composed.unicodeScalars.allSatisfy(foldsAlone) else { return nil }
        let folded = composed
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .decomposedStringWithCanonicalMapping
        // More characters than before: a ligature, or a mark that folding keeps and matching ignores,
        // as in "が" and "إ".
        return folded.unicodeScalars.count == composed.unicodeScalars.count ? folded : nil
    }

    private static func foldsAlone(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.isASCII { return scalar.value != 0 }
        switch scalar.properties.generalCategory {
        // Accents and joiners on their own, and digits, which match the same digit of another script.
        case .nonspacingMark, .spacingMark, .enclosingMark, .modifierLetter, .format, .control,
             .decimalNumber, .letterNumber, .otherNumber, .privateUse, .surrogate, .unassigned:
            return false
        default:
            break
        }
        switch scalar.value {
        // Iota, which a loose iota subscript matches, and old Cyrillic forms of modern letters.
        case 0x399, 0x3B9, 0x1FBE, 0x1C80...0x1C8F: return false
        default: return true
        }
    }

    @inline(__always)
    private static func lowercased(_ byte: UInt8) -> UInt8 {
        byte >= 0x41 && byte <= 0x5A ? byte | 0x20 : byte
    }

    /// The length of the Unicode line separator at `offset` (next line, line separator, paragraph
    /// separator), or 0.
    @inline(__always)
    private static func separatorLength(in source: UnsafeBufferPointer<UInt8>, at offset: Int) -> Int {
        if source[offset] == 0xC2 {
            return offset + 1 < source.count && source[offset + 1] == 0x85 ? 2 : 0
        }
        guard source[offset] == 0xE2, offset + 2 < source.count, source[offset + 1] == 0x80 else { return 0 }
        return source[offset + 2] == 0xA8 || source[offset + 2] == 0xA9 ? 3 : 0
    }
}
