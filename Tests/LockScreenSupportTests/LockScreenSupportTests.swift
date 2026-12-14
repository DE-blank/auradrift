import Foundation
import Testing

import ClipAnalysis
import DisplayTopology
import MetalRenderer
import PowerGuard
@testable import LockScreenSupport

@Suite
struct LockScreenSupportTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("auradrift-lockscreen-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test
    func lockScreenStateRoundTripsViaJSON() throws {
        let profile = AmbientProfile(
            baseColor: RGBColor(r: 0.1, g: 0.2, b: 0.3),
            accents: [RGBColor(r: 0.9, g: 0.3, b: 0.2)],
            edges: EdgeProfileSet(
                top: EdgeProfile(color: RGBColor(r: 0.4, g: 0.5, b: 0.6), luminance: 0.45, variance: 0.1),
                bottom: EdgeProfile(color: RGBColor(r: 0.1, g: 0.1, b: 0.1), luminance: 0.1, variance: 0.02),
                left: EdgeProfile(color: RGBColor(r: 0.2, g: 0.3, b: 0.4), luminance: 0.25, variance: 0.05),
                right: EdgeProfile(color: RGBColor(r: 0.5, g: 0.2, b: 0.3), luminance: 0.3, variance: 0.08)
            ),
            flow: FlowEstimate(dx: 0.25, dy: -0.5),
            particleRatio: 0.4,
            meanLuminance: 0.35
        )
        let original = LockScreenState(
            version: 1,
            mode: .alwaysLive,
            stagedClipFilename: "clip-1234abcd.mp4",
            sourceClipPath: "/tmp/demo.mp4",
            targetCols: 640,
            edgeThreshold: 0.22,
            contrastBoost: 1.15,
            ambientIntensity: 1.2,
            ambientMode: .mirrorWarp,
            renderTheme: .dark,
            crossfadeEnabled: true,
            colorAdjustment: ColorAdjustment(
                hueShiftDegrees: 45,
                customBaseColor: RGBColor(r: 0.1, g: 0.15, b: 0.2),
                customAccentColor: RGBColor(r: 0.8, g: 0.5, b: 0.2)
            ),
            ambientProfile: profile,
            mainDisplayUUID: "MAIN-UUID",
            displays: [
                LockScreenDisplayAssignment(displayUUID: "MAIN-UUID", isMain: true, targetCols: 640, inheritedDirection: nil, snapshotFilename: "snapshot-MAIN-1.png", pointWidth: 1920, pointHeight: 1080),
                LockScreenDisplayAssignment(displayUUID: "SIDE-UUID", isMain: false, targetCols: 320, inheritedDirection: .right, snapshotFilename: "snapshot-SIDE-2.png", pointWidth: 1470, pointHeight: 956)
            ],
            acFPS: 20,
            batteryFPS: 12,
            updatedAt: 123456.789
        )

        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = LockScreenSharedStore(baseDirectory: dir)
        try store.writeState(original, notify: false)
        let loaded = store.readState()

        #expect(loaded == original)
    }

    @Test
    func stageClipCreatesFileAndPrunesOlderClips() throws {
        let dir = try makeTempDir()
        let sourceDir = try makeTempDir()
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: sourceDir)
        }

        let clipA = sourceDir.appendingPathComponent("first.mp4")
        let clipB = sourceDir.appendingPathComponent("second.mp4")
        try Data("clip-a-bytes".utf8).write(to: clipA)
        try Data("clip-b-bytes".utf8).write(to: clipB)

        let store = LockScreenSharedStore(baseDirectory: dir)
        let stagedA = try store.stageClip(from: clipA)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent(stagedA).path))

        let stagedB = try store.stageClip(from: clipB)
        #expect(stagedA != stagedB)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(stagedA).path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent(stagedB).path))

        let state = LockScreenState(stagedClipFilename: stagedB, sourceClipPath: clipB.path)
        #expect(store.clipURL(for: state) == dir.appendingPathComponent(stagedB).standardizedFileURL)

        store.clearStagedClip()
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(stagedB).path))
    }

    @Test
    func pruneOldSnapshotsKeepsOnlyActiveFiles() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = LockScreenSharedStore(baseDirectory: dir)
        try store.ensureDirectory()

        let keepName = store.nextSnapshotFilename(displayUUID: "DISP-1", generation: 2)
        let oldName = store.nextSnapshotFilename(displayUUID: "DISP-1", generation: 1)
        try Data([1, 2, 3]).write(to: store.snapshotURL(for: keepName))
        try Data([4, 5, 6]).write(to: store.snapshotURL(for: oldName))

        store.pruneOldSnapshots(keeping: [keepName])

        #expect(FileManager.default.fileExists(atPath: store.snapshotURL(for: keepName).path))
        #expect(!FileManager.default.fileExists(atPath: store.snapshotURL(for: oldName).path))
    }
}
