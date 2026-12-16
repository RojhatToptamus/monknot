import Foundation

public enum WorkspaceQuickOpenMatcher {
    /// The documents whose path has the query's characters in order, best match first. Runs on each
    /// key, so it never sorts every match: in a large workspace most match a short query.
    ///
    /// Without a query the files opened last come first, then the others in the sidebar's order.
    public static func rankedDocuments(
        query: String,
        documents: [WorkspaceDocument],
        recentIDs: [String] = [],
        limit: Int = 50
    ) -> [WorkspaceDocument] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            let wanted = Set(recentIDs)
            let recents = Dictionary(documents.lazy.filter { wanted.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return Array((recentIDs.compactMap { recents[$0] } + documents.lazy.filter { !wanted.contains($0.id) }.prefix(limit)).prefix(limit))
        }
        guard limit > 0 else { return [] }

        let query = Query(trimmed)
        var best: [(document: WorkspaceDocument, score: Int)] = []
        for document in documents {
            let score = query.score(in: document.relativePath) + query.score(in: document.displayName) / 2
            guard score > 0 else { continue }

            func comesBefore(_ other: (document: WorkspaceDocument, score: Int)) -> Bool {
                if score != other.score { return score > other.score }
                return document.relativePath.localizedCaseInsensitiveCompare(other.document.relativePath) == .orderedAscending
            }
            if best.count == limit {
                guard comesBefore(best[limit - 1]) else { continue }
                best.removeLast()
            }
            var low = 0
            var high = best.count
            while low < high {
                let middle = (low + high) / 2
                if comesBefore(best[middle]) {
                    high = middle
                } else {
                    low = middle + 1
                }
            }
            best.insert((document, score), at: low)
        }
        return best.map(\.document)
    }

    private struct Query {
        private let characters: [Character]
        /// The query as ASCII, which most names are too. Nil when it is not ASCII.
        private let bytes: [UInt8]?

        init(_ text: String) {
            let lowercased = text.lowercased()
            characters = Array(lowercased)
            bytes = lowercased.utf8.allSatisfy { $0 < 0x80 } ? Array(lowercased.utf8) : nil
        }

        func score(in name: String) -> Int {
            var name = name
            let asciiScore: Int? = name.withUTF8 { source in
                guard source.allSatisfy({ $0 < 0x80 }) else { return nil }
                // No ASCII name holds a character outside it.
                guard let bytes else { return 0 }
                return Self.score(of: bytes, in: source, isSeparator: { $0 == 0x2F || $0 == 0x5C }) {
                    $0 >= 0x41 && $0 <= 0x5A ? $0 | 0x20 : $0
                }
            }
            if let asciiScore { return asciiScore }
            return Self.score(of: characters, in: Array(name.lowercased()), isSeparator: { $0 == "/" || $0 == "\\" }) { $0 }
        }

        @inline(__always)
        private static func score<Name: RandomAccessCollection>(
            of query: [Name.Element],
            in name: Name,
            isSeparator: (Name.Element) -> Bool,
            lowercased: (Name.Element) -> Name.Element
        ) -> Int where Name.Element: Equatable, Name.Index == Int {
            var score = 0
            var matchedCount = 0
            var previousMatch: Int?
            var consecutiveBonus = 0

            for index in name.indices {
                guard matchedCount < query.count else { break }
                guard lowercased(name[index]) == query[matchedCount] else { continue }
                score += 10
                if index == 0 || isSeparator(name[index - 1]) {
                    score += 25
                }
                consecutiveBonus = previousMatch == index - 1 ? consecutiveBonus + 5 : 0
                score += consecutiveBonus
                previousMatch = index
                matchedCount += 1
            }

            guard matchedCount == query.count else { return 0 }
            // The query is the start of the name.
            return previousMatch == query.count - 1 ? score + 40 : score
        }
    }
}
