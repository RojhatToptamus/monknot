import Foundation

/// A file's date and size as the disk has them now. A `URL` keeps the resource values it read once,
/// which would hide a change to a file read through the same URL again.
struct WorkspaceFileVersion: Equatable, Sendable {
    let modificationNanoseconds: Int64?
    let size: Int64?

    init(path: String) {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            modificationNanoseconds = nil
            size = nil
            return
        }
        modificationNanoseconds = Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec)
        size = Int64(info.st_size)
    }
}

/// Values bounded by a count and by what they cost in bytes. Adding one past a limit removes those
/// used longest ago. The owner locks it.
struct WorkspaceSearchStore<Key: Hashable, Value> {
    private struct Entry {
        let value: Value
        let cost: Int
        var lastUse: UInt64
    }

    let maxCount: Int
    let maxCost: Int
    private var entries: [Key: Entry] = [:]
    private var totalCost = 0
    private var useClock: UInt64 = 0

    init(maxCount: Int, maxCost: Int) {
        self.maxCount = max(1, maxCount)
        self.maxCost = max(1, maxCost)
    }

    var keys: Set<Key> { Set(entries.keys) }

    func contains(_ key: Key) -> Bool {
        entries[key] != nil
    }

    mutating func value(for key: Key) -> Value? {
        guard let index = entries.index(forKey: key) else { return nil }
        entries.values[index].lastUse = nextUse()
        return entries.values[index].value
    }

    /// Returns false, adding nothing, when the value does not fit beside the ones `isKept` names.
    @discardableResult
    mutating func insert(
        _ value: Value,
        cost: Int,
        for key: Key,
        keeping isKept: (Key) -> Bool = { _ in false }
    ) -> Bool {
        remove(key)
        guard cost <= maxCost else { return false }
        if entries.count + 1 > maxCount || totalCost + cost > maxCost {
            // Make more room than this value needs, so a full store does not sort on every insert.
            let count = maxCount - maxCount / 8 - 1
            let room = max(0, maxCost - maxCost / 8 - cost)
            for (key, _) in entries.filter({ !isKept($0.key) }).sorted(by: { $0.value.lastUse < $1.value.lastUse }) {
                guard entries.count > count || totalCost > room else { break }
                remove(key)
            }
            guard entries.count < maxCount, totalCost + cost <= maxCost else { return false }
        }
        entries[key] = Entry(value: value, cost: cost, lastUse: nextUse())
        totalCost += cost
        return true
    }

    mutating func remove(_ key: Key) {
        if let entry = entries.removeValue(forKey: key) {
            totalCost -= entry.cost
        }
    }

    mutating func removeAll() {
        entries.removeAll()
        totalCost = 0
    }

    private mutating func nextUse() -> UInt64 {
        useClock &+= 1
        return useClock
    }
}
