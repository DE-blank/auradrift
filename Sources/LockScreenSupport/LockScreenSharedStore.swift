import CryptoKit
import Foundation

/// IPC store backed by `/Users/Shared/Auradrift/lockscreen/` so both `Auradrift.app`
/// and the sandboxed `legacyScreenSaver.appex` process can read the active clip,
/// pre-rendered PNG snapshots, and render settings reliably.
public final class LockScreenSharedStore: @unchecked Sendable {
    public static let defaultDirectory = URL(fileURLWithPath: "/Users/Shared/Auradrift/lockscreen", isDirectory: true)
    private static let stateFilename = "state.json"

    public let baseDirectory: URL
    private let fileManager: FileManager

    public init(
        baseDirectory: URL = LockScreenSharedStore.defaultDirectory,
        fileManager: FileManager = .default
    ) {
        self.baseDirectory = baseDirectory.standardizedFileURL
        self.fileManager = fileManager
    }

    public var stateFileURL: URL {
        baseDirectory.appendingPathComponent(Self.stateFilename)
    }

    public func ensureDirectory() throws {
        let parent = baseDirectory.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: parent.path) {
            try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
            try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent.path)
        }
        if !fileManager.fileExists(atPath: baseDirectory.path) {
            try fileManager.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        }
        try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: baseDirectory.path)
    }

    public func writeState(_ state: LockScreenState, notify: Bool = true) throws {
        try ensureDirectory()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(state)
        try data.write(to: stateFileURL, options: .atomic)
        try? fileManager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: stateFileURL.path)

        if notify {
            DistributedNotificationCenter.default().postNotificationName(
                .auradriftLockScreenStateDidChange,
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
        }
    }

    public func readState() -> LockScreenState? {
        guard let data = try? Data(contentsOf: stateFileURL),
              let decoded = try? JSONDecoder().decode(LockScreenState.self, from: data) else {
            return nil
        }
        return decoded
    }

    /// Stages the clip into `baseDirectory` using a deterministic filename based on path,
    /// size, and modification time. Prefers hardlinks to avoid duplicating disk space.
    public func stageClip(from sourceURL: URL) throws -> String {
        let resolvedSource = sourceURL.standardizedFileURL
        try ensureDirectory()

        let attrs = try fileManager.attributesOfItem(atPath: resolvedSource.path)
        let fileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let fingerprintInput = "\(resolvedSource.path)|\(fileSize)|\(mtime)"
        let digest = SHA256.hash(data: Data(fingerprintInput.utf8))
        let hexPrefix = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        let ext = resolvedSource.pathExtension.lowercased()
        let targetName = ext.isEmpty ? "clip-\(hexPrefix)" : "clip-\(hexPrefix).\(ext)"
        let targetURL = baseDirectory.appendingPathComponent(targetName)

        if !fileManager.fileExists(atPath: targetURL.path) {
            do {
                try fileManager.linkItem(at: resolvedSource, to: targetURL)
            } catch {
                let tempURL = baseDirectory.appendingPathComponent(".clip-\(UUID().uuidString)")
                try? fileManager.removeItem(at: tempURL)
                try fileManager.copyItem(at: resolvedSource, to: tempURL)
                _ = try? fileManager.removeItem(at: targetURL)
                try fileManager.moveItem(at: tempURL, to: targetURL)
            }
        }
        try? fileManager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: targetURL.path)

        pruneStagedClips(keeping: targetName)
        return targetName
    }

    public func clearStagedClip() {
        pruneStagedClips(keeping: nil)
    }

    public func clipURL(for state: LockScreenState) -> URL? {
        if let staged = state.stagedClipFilename {
            let candidate = baseDirectory.appendingPathComponent(staged)
            if fileManager.isReadableFile(atPath: candidate.path) {
                return candidate
            }
        }
        if let sourcePath = state.sourceClipPath,
           fileManager.isReadableFile(atPath: sourcePath) {
            return URL(fileURLWithPath: sourcePath)
        }
        return nil
    }

    public func snapshotURL(for filename: String) -> URL {
        baseDirectory.appendingPathComponent(filename)
    }

    public func nextSnapshotFilename(displayUUID: String, generation: UInt64) -> String {
        let sanitized = displayUUID
            .map { ch -> Character in
                if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_") {
                    return ch
                }
                return "_"
            }
        return "snapshot-\(String(sanitized))-\(generation).png"
    }

    public func pruneOldSnapshots(keeping activeFilenames: Set<String>) {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: baseDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        for url in contents {
            let name = url.lastPathComponent
            if name.hasPrefix("snapshot-") && name.hasSuffix(".png") && !activeFilenames.contains(name) {
                try? fileManager.removeItem(at: url)
            }
        }
    }

    private func pruneStagedClips(keeping activeFilename: String?) {
        guard let contents = try? fileManager.contentsOfDirectory(
            at: baseDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        for url in contents {
            let name = url.lastPathComponent
            if name.hasPrefix("clip-") && name != activeFilename {
                try? fileManager.removeItem(at: url)
            }
        }
    }
}
