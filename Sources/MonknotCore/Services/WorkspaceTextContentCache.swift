import Foundation

public final class WorkspaceTextContentCache: @unchecked Sendable {
    public static let shared = WorkspaceTextContentCache()

    struct Revision: Equatable {
        let global: Int
        let path: Int
    }

    /// The largest amount of text kept, in bytes.
    public static let defaultMaxBytes = 64 * 1_024 * 1_024

    private struct Entry {
        let version: WorkspaceFileVersion
        let text: String
    }

    private var entries: WorkspaceSearchStore<String, Entry>
    /// Files found not to be text (binary data under a source-like name), by their version then,
    /// so search does not read them again until they change.
    private var unreadable: [String: (version: WorkspaceFileVersion, error: WorkspaceTextFileGuard.Error)] = [:]
    private var pathRevisions: [String: Int] = [:]
    private var globalRevision = 0
    private let lock = NSLock()

    public init(maxEntryCount: Int = 512, maxBytes: Int = defaultMaxBytes) {
        entries = WorkspaceSearchStore(maxCount: maxEntryCount, maxCost: maxBytes)
    }

    public var maxEntryCount: Int { entries.maxCount }

    public func text(for url: URL) -> String? {
        let path = url.standardizedFileURL.path
        let version = WorkspaceFileVersion(path: path)
        return lock.withLock {
            guard let entry = entries.value(for: path) else { return nil }
            guard entry.version == version else {
                entries.remove(path)
                pathRevisions[path, default: 0] &+= 1
                return nil
            }
            return entry.text
        }
    }

    public func store(text: String, for url: URL) {
        let path = url.standardizedFileURL.path
        let version = WorkspaceFileVersion(path: path)
        lock.withLock {
            entries.insert(Entry(version: version, text: text), cost: text.utf8.count, for: path)
            pathRevisions[path, default: 0] &+= 1
        }
    }

    public func invalidate(paths: some Sequence<String>) {
        lock.lock()
        for path in paths {
            let normalizedPath = URL(fileURLWithPath: path).standardizedFileURL.path
            entries.remove(normalizedPath)
            unreadable.removeValue(forKey: normalizedPath)
            pathRevisions[normalizedPath, default: 0] &+= 1
        }
        lock.unlock()
    }

    /// Why `url` is not text, when it was found so and has not changed since.
    public func unreadableError(for url: URL) -> WorkspaceTextFileGuard.Error? {
        unreadableError(forPath: url.standardizedFileURL.path)
    }

    func unreadableError(forPath path: String) -> WorkspaceTextFileGuard.Error? {
        guard let known = lock.withLock({ unreadable[path] }) else { return nil }
        return known.version == WorkspaceFileVersion(path: path) ? known.error : nil
    }

    public func markUnreadable(_ url: URL, error: WorkspaceTextFileGuard.Error) {
        let path = url.standardizedFileURL.path
        let version = WorkspaceFileVersion(path: path)
        lock.withLock {
            unreadable[path] = (version, error)
            if unreadable.count > maxEntryCount * 8 {
                unreadable.removeAll()
            }
        }
    }

    public func invalidateAll() {
        lock.lock()
        entries.removeAll()
        unreadable.removeAll()
        globalRevision &+= 1
        lock.unlock()
    }

    func revision(for url: URL) -> Revision {
        revision(forPath: url.standardizedFileURL.path)
    }

    func revision(forPath path: String) -> Revision {
        lock.withLock { Revision(global: globalRevision, path: pathRevisions[path] ?? 0) }
    }
}
