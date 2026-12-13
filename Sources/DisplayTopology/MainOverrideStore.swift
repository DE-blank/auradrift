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
