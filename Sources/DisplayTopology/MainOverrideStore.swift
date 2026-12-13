import Foundation

/// Persists which display should be treated as the main display for a given
/// set of fingerprints (i.e. a specific physical setup combination).
public protocol MainOverrideStore: AnyObject {
    func override(for fingerprints: Set<DisplayFingerprint>) -> DisplayID?
    func setOverride(_ id: DisplayID?, for fingerprints: Set<DisplayFingerprint>)
}

/// Thread-safe in-memory implementation keyed by the stable keys of a set of
/// fingerprints.
///
/// The storage is keyed on `Set<String>` (the `stableKey`s) rather than on
/// `Set<DisplayFingerprint>` directly, so that two fingerprints that carry the
/// same EDID identity but differ in irrelevant details still resolve to the
/// same override entry.
public final class InMemoryMainOverrideStore: MainOverrideStore, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Set<String>: DisplayID] = [:]

    public init() {}

    public func override(for fingerprints: Set<DisplayFingerprint>) -> DisplayID? {
        let key = key(for: fingerprints)
        lock.lock()
        defer { lock.unlock() }
        return storage[key]
    }

    public func setOverride(_ id: DisplayID?, for fingerprints: Set<DisplayFingerprint>) {
        let key = key(for: fingerprints)
        lock.lock()
        defer { lock.unlock() }
        if let id {
            storage[key] = id
        } else {
            storage.removeValue(forKey: key)
        }
    }

    private func key(for fingerprints: Set<DisplayFingerprint>) -> Set<String> {
        Set(fingerprints.map(\.stableKey))
    }
}

/// Persistent `MainOverrideStore` backed by `UserDefaults`, keyed by the sorted
/// canonical `stableKey` list of a physical monitor setup.
public final class UserDefaultsMainOverrideStore: MainOverrideStore, @unchecked Sendable {
    private let defaults: UserDefaults
    private let storageKey: String
    private let lock = NSLock()

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = "brunoswallpaper.mainDisplayOverrides"
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
    }

    public func override(for fingerprints: Set<DisplayFingerprint>) -> DisplayID? {
        let key = setupKey(for: fingerprints)
        lock.lock()
        defer { lock.unlock() }
        guard let map = defaults.dictionary(forKey: storageKey) as? [String: Int],
              let rawID = map[key] else {
            return nil
        }
        return DisplayID(rawID)
    }

    public func setOverride(_ id: DisplayID?, for fingerprints: Set<DisplayFingerprint>) {
        let key = setupKey(for: fingerprints)
        lock.lock()
        defer { lock.unlock() }
        var map = (defaults.dictionary(forKey: storageKey) as? [String: Int]) ?? [:]
        if let id {
            map[key] = id.rawValue
        } else {
            map.removeValue(forKey: key)
        }
        defaults.set(map, forKey: storageKey)
    }

    private func setupKey(for fingerprints: Set<DisplayFingerprint>) -> String {
        fingerprints.map(\.stableKey).sorted().joined(separator: ";;")
    }
}
