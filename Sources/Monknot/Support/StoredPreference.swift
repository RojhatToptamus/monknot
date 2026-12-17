import Combine
import Foundation
import SwiftUI

/// A value in `UserDefaults`, like `@AppStorage`, that updates its view only when the value changes.
///
/// `@AppStorage` re-evaluates its view on every write to the defaults, whatever the key, because it
/// cannot observe a key that contains a dot, as every Monknot key does. AppKit, WebKit and Monknot
/// itself write defaults while the user works, and a window's root view is expensive to evaluate.
@propertyWrapper
struct StoredPreference<Value: Equatable & Sendable>: DynamicProperty {
    @StateObject private var storage: StoredPreferenceStorage<Value>
    @Environment(\.preferenceDefaults) private var defaults

    init(wrappedValue: Value, _ key: String) {
        _storage = StateObject(wrappedValue: StoredPreferenceStorage(
            key: key, defaultValue: wrappedValue, decode: { $0 as? Value }, encode: { $0 }
        ))
    }

    init(wrappedValue: Value, _ key: String) where Value: RawRepresentable, Value.RawValue == String {
        _storage = StateObject(wrappedValue: StoredPreferenceStorage(
            key: key, defaultValue: wrappedValue,
            decode: { ($0 as? String).flatMap(Value.init(rawValue:)) }, encode: { $0.rawValue }
        ))
    }

    var wrappedValue: Value {
        get { storage.value }
        nonmutating set { storage.store(newValue) }
    }

    var projectedValue: Binding<Value> {
        Binding(get: { storage.value }, set: { storage.store($0) })
    }

    nonisolated func update() {
        MainActor.assumeIsolated { storage.use(defaults) }
    }
}

extension EnvironmentValues {
    /// Where `StoredPreference` keeps its values; a test gives its views their own.
    @Entry var preferenceDefaults: UserDefaults = .standard
}

extension View {
    func preferenceDefaults(_ defaults: UserDefaults) -> some View {
        environment(\.preferenceDefaults, defaults)
    }
}

@MainActor
final class StoredPreferenceStorage<Value: Equatable & Sendable>: ObservableObject {
    nonisolated let objectWillChange = ObservableObjectPublisher()
    private(set) var value: Value
    private let key: String
    private let defaultValue: Value
    private let decode: (Any) -> Value?
    private let encode: (Value) -> Any
    private var defaults: UserDefaults?
    private var observer: NSObjectProtocol?

    init(key: String, defaultValue: Value, decode: @escaping (Any) -> Value?, encode: @escaping (Value) -> Any) {
        self.key = key
        self.defaultValue = defaultValue
        self.decode = decode
        self.encode = encode
        value = defaultValue
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// Reads from `defaults` from now on. Called while the view updates, so it publishes nothing: the
    /// view reads the value right after.
    func use(_ defaults: UserDefaults) {
        guard self.defaults !== defaults else { return }
        self.defaults = defaults
        value = stored
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: defaults,
            queue: nil
        ) { [weak self] _ in
            // A write on the main thread takes effect before the writer's next line. One on another
            // thread is read on the main thread.
            if Thread.isMainThread {
                MainActor.assumeIsolated { self?.refresh() }
            } else {
                DispatchQueue.main.async { self?.refresh() }
            }
        }
    }

    func store(_ newValue: Value) {
        let defaults = defaults ?? .standard
        guard newValue != value || defaults.object(forKey: key) == nil else { return }
        defaults.set(encode(newValue), forKey: key)
        refresh()
    }

    private var stored: Value {
        defaults?.object(forKey: key).flatMap(decode) ?? defaultValue
    }

    private func refresh() {
        let stored = stored
        guard stored != value else { return }
        objectWillChange.send()
        value = stored
    }
}
