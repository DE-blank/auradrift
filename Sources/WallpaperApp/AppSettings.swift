import Foundation

import AudioReactivity
import ClipAnalysis
import MetalRenderer
import PowerGuard

/// Persisted user preferences restored on launch unless overridden by CLI flags.
struct AppSettings: Codable, Equatable {
    var lastClipPath: String?
    var libraryFolderPath: String?
    var targetCols: Int = 560
    var edgeThreshold: Float = 0.18
    var ambientIntensity: Float = 1.0
    var recentClipPaths: [String] = []
    var ambientMode: String = AmbientMode.auto.rawValue
    var renderTheme: String = RenderTheme.auto.rawValue
    var crossfadeEnabled: Bool = false
    var hueShiftDegrees: Float = 0.0
    var customBaseColorRGB: [Float]? = nil
    var customAccentColorRGB: [Float]? = nil
    var lockScreenMode: String = LockScreenMode.off.rawValue
    var savedOriginalWallpaperPaths: [String: String] = [:]
    var audioReactivityEnabled: Bool = false
    var audioFPSBoostMode: String = AudioFPSBoostMode.autoAC.rawValue

    init(
        lastClipPath: String? = nil,
        libraryFolderPath: String? = nil,
        targetCols: Int = 560,
        edgeThreshold: Float = 0.18,
        ambientIntensity: Float = 1.0,
        recentClipPaths: [String] = [],
        ambientMode: String = AmbientMode.auto.rawValue,
        renderTheme: String = RenderTheme.auto.rawValue,
        crossfadeEnabled: Bool = false,
        hueShiftDegrees: Float = 0.0,
        customBaseColorRGB: [Float]? = nil,
        customAccentColorRGB: [Float]? = nil,
        lockScreenMode: String = LockScreenMode.off.rawValue,
        savedOriginalWallpaperPaths: [String: String] = [:],
        audioReactivityEnabled: Bool = false,
        audioFPSBoostMode: String = AudioFPSBoostMode.autoAC.rawValue
    ) {
        self.lastClipPath = lastClipPath
        self.libraryFolderPath = libraryFolderPath
        self.targetCols = targetCols
        self.edgeThreshold = edgeThreshold
        self.ambientIntensity = ambientIntensity
        self.recentClipPaths = recentClipPaths
        self.ambientMode = ambientMode
        self.renderTheme = renderTheme
        self.crossfadeEnabled = crossfadeEnabled
        self.hueShiftDegrees = hueShiftDegrees
        self.customBaseColorRGB = customBaseColorRGB
        self.customAccentColorRGB = customAccentColorRGB
        self.lockScreenMode = lockScreenMode
        self.savedOriginalWallpaperPaths = savedOriginalWallpaperPaths
        self.audioReactivityEnabled = audioReactivityEnabled
        self.audioFPSBoostMode = audioFPSBoostMode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.lastClipPath = try container.decodeIfPresent(String.self, forKey: .lastClipPath)
        self.libraryFolderPath = try container.decodeIfPresent(String.self, forKey: .libraryFolderPath)
        self.targetCols = try container.decodeIfPresent(Int.self, forKey: .targetCols) ?? 560
        self.edgeThreshold = try container.decodeIfPresent(Float.self, forKey: .edgeThreshold) ?? 0.18
        self.ambientIntensity = try container.decodeIfPresent(Float.self, forKey: .ambientIntensity) ?? 1.0
        self.recentClipPaths = try container.decodeIfPresent([String].self, forKey: .recentClipPaths) ?? []
        self.ambientMode = try container.decodeIfPresent(String.self, forKey: .ambientMode) ?? AmbientMode.auto.rawValue
        self.renderTheme = try container.decodeIfPresent(String.self, forKey: .renderTheme) ?? RenderTheme.auto.rawValue
        self.crossfadeEnabled = try container.decodeIfPresent(Bool.self, forKey: .crossfadeEnabled) ?? false
        self.hueShiftDegrees = try container.decodeIfPresent(Float.self, forKey: .hueShiftDegrees) ?? 0.0
        self.customBaseColorRGB = try container.decodeIfPresent([Float].self, forKey: .customBaseColorRGB)
        self.customAccentColorRGB = try container.decodeIfPresent([Float].self, forKey: .customAccentColorRGB)
        self.lockScreenMode = try container.decodeIfPresent(String.self, forKey: .lockScreenMode) ?? LockScreenMode.off.rawValue
        self.savedOriginalWallpaperPaths = try container.decodeIfPresent([String: String].self, forKey: .savedOriginalWallpaperPaths) ?? [:]
        self.audioReactivityEnabled = try container.decodeIfPresent(Bool.self, forKey: .audioReactivityEnabled) ?? false
        self.audioFPSBoostMode = try container.decodeIfPresent(String.self, forKey: .audioFPSBoostMode) ?? AudioFPSBoostMode.autoAC.rawValue
    }

    var colorAdjustment: ColorAdjustment {
        ColorAdjustment(
            hueShiftDegrees: hueShiftDegrees,
            customBaseColor: Self.decodeRGB(customBaseColorRGB),
            customAccentColor: Self.decodeRGB(customAccentColorRGB)
        )
    }

    mutating func applyColorAdjustment(_ adjustment: ColorAdjustment) {
        hueShiftDegrees = adjustment.hueShiftDegrees
        customBaseColorRGB = adjustment.customBaseColor.map { [$0.r, $0.g, $0.b] }
        customAccentColorRGB = adjustment.customAccentColor.map { [$0.r, $0.g, $0.b] }
    }

    private static func decodeRGB(_ components: [Float]?) -> RGBColor? {
        guard let components, components.count == 3 else { return nil }
        return RGBColor(r: components[0], g: components[1], b: components[2])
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
    private static let storageKey = "auradrift.appSettings"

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

enum ClipLibraryScanner {
    static let supportedExtensions: Set<String> = [
        "mp4", "mov", "png", "jpg", "jpeg", "webp", "tiff", "heic"
    ]

    static func scanFolder(at folderURL: URL) -> [URL] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return entries
            .filter { url in
                let isRegular = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
                return isRegular && supportedExtensions.contains(url.pathExtension.lowercased())
            }
            .map(\.standardizedFileURL)
            .sorted {
                $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending
            }
    }
}
