import Foundation

/// Persisted user preferences restored on launch unless overridden by CLI flags.
struct AppSettings: Codable, Equatable {
    var lastClipPath: String?
    var targetCols: Int = 560
    var edgeThreshold: Float = 0.18
    var ambientIntensity: Float = 1.0
    var recentClipPaths: [String] = []

    init(
        lastClipPath: String? = nil,
        targetCols: Int = 560,
        edgeThreshold: Float = 0.18,
        ambientIntensity: Float = 1.0,
        recentClipPaths: [String] = []
    ) {
        self.lastClipPath = lastClipPath
        self.targetCols = targetCols
        self.edgeThreshold = edgeThreshold
        self.ambientIntensity = ambientIntensity
        self.recentClipPaths = recentClipPaths
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.lastClipPath = try container.decodeIfPresent(String.self, forKey: .lastClipPath)
        self.targetCols = try container.decodeIfPresent(Int.self, forKey: .targetCols) ?? 560
        self.edgeThreshold = try container.decodeIfPresent(Float.self, forKey: .edgeThreshold) ?? 0.18
        self.ambientIntensity = try container.decodeIfPresent(Float.self, forKey: .ambientIntensity) ?? 1.0
        self.recentClipPaths = try container.decodeIfPresent([String].self, forKey: .recentClipPaths) ?? []
    }

    mutating func recordRecentClip(_ path: String, maxCount: Int = 8) {
        recentClipPaths.removeAll { $0 == path }
        recentClipPaths.insert(path, at: 0)
        if recentClipPaths.count > maxCount {
            recentClipPaths.removeLast(recentClipPaths.count - maxCount)
        }
    }

    mutating func removeRecentClip(_ path: String) {
        recentClipPaths.removeAll { $0 == path }
    }

    mutating func pruneMissingRecentClips() {
        recentClipPaths.removeAll { !FileManager.default.fileExists(atPath: $0) }
    }
}

enum AppSettingsStore {
    private static let storageKey = "brunoswallpaper.appSettings"

    static func load(defaults: UserDefaults = .standard) -> AppSettings {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return decoded
    }

    static func save(_ settings: AppSettings, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: storageKey)
    }
}
