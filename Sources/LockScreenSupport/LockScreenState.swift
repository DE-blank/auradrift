import Foundation

import ClipAnalysis
import DisplayTopology
import MetalRenderer
import PowerGuard

public extension Notification.Name {
    static let auradriftLockScreenStateDidChange = Notification.Name("dev.blankde.auradrift.lockScreenStateDidChange")
}

/// Per-display role and snapshot metadata synced to the screen saver bundle.
public struct LockScreenDisplayAssignment: Codable, Equatable, Sendable {
    public var displayUUID: String
    public var isMain: Bool
    public var targetCols: Int
    public var inheritedDirection: NeighborDirection?
    public var snapshotFilename: String?
    public var pointWidth: Double?
    public var pointHeight: Double?

    public init(
        displayUUID: String,
        isMain: Bool,
        targetCols: Int,
        inheritedDirection: NeighborDirection? = nil,
        snapshotFilename: String? = nil,
        pointWidth: Double? = nil,
        pointHeight: Double? = nil
    ) {
        self.displayUUID = displayUUID
        self.isMain = isMain
        self.targetCols = targetCols
        self.inheritedDirection = inheritedDirection
        self.snapshotFilename = snapshotFilename
        self.pointWidth = pointWidth
        self.pointHeight = pointHeight
    }
}

/// Serialized state shared between `Auradrift.app` and the sandboxed `Auradrift.saver` process.
public struct LockScreenState: Codable, Equatable, Sendable {
    public var version: Int
    public var mode: LockScreenMode
    public var stagedClipFilename: String?
    public var sourceClipPath: String?
    public var targetCols: Int
    public var edgeThreshold: Float
    public var contrastBoost: Float
    public var ambientIntensity: Float
    public var ambientMode: AmbientMode
    public var renderTheme: RenderTheme
    public var crossfadeEnabled: Bool
    public var colorAdjustment: ColorAdjustment
    public var ambientProfile: AmbientProfile?
    public var mainDisplayUUID: String?
    public var displays: [LockScreenDisplayAssignment]
    public var acFPS: Int
    public var batteryFPS: Int
    public var updatedAt: TimeInterval

    public init(
        version: Int = 1,
        mode: LockScreenMode = .off,
        stagedClipFilename: String? = nil,
        sourceClipPath: String? = nil,
        targetCols: Int = 560,
        edgeThreshold: Float = 0.18,
        contrastBoost: Float = 1.15,
        ambientIntensity: Float = 1.0,
        ambientMode: AmbientMode = .auto,
        renderTheme: RenderTheme = .auto,
        crossfadeEnabled: Bool = false,
        colorAdjustment: ColorAdjustment = .identity,
        ambientProfile: AmbientProfile? = nil,
        mainDisplayUUID: String? = nil,
        displays: [LockScreenDisplayAssignment] = [],
        acFPS: Int = 20,
        batteryFPS: Int = 12,
        updatedAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.version = version
        self.mode = mode
        self.stagedClipFilename = stagedClipFilename
        self.sourceClipPath = sourceClipPath
        self.targetCols = targetCols
        self.edgeThreshold = edgeThreshold
        self.contrastBoost = contrastBoost
        self.ambientIntensity = ambientIntensity
        self.ambientMode = ambientMode
        self.renderTheme = renderTheme
        self.crossfadeEnabled = crossfadeEnabled
        self.colorAdjustment = colorAdjustment
        self.ambientProfile = ambientProfile
        self.mainDisplayUUID = mainDisplayUUID
        self.displays = displays
        self.acFPS = acFPS
        self.batteryFPS = batteryFPS
        self.updatedAt = updatedAt
    }
}
