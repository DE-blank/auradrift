import Foundation
import Testing
@testable import DisplayTopology

@Suite
struct DisplayTopologyTests {

    // MARK: - Helpers

    private func descriptor(
        _ id: Int,
        bounds: DisplayRect,
        backingScale: Double = 1.0,
        name: String = "Display",
        serial: UInt32? = nil
    ) -> DisplayDescriptor {
        let size = bounds.size
        let fingerprint = DisplayFingerprint(
            vendorID: nil,
            productID: nil,
            serialNumber: serial,
            name: name,
            nativeSize: size
        )
        return DisplayDescriptor(
            id: DisplayID(id),
            fingerprint: fingerprint,
            bounds: bounds,
            backingScale: backingScale,
            nativeSize: size
        )
    }

    // MARK: - 1. Format classification

    @Test
    func formatClassifiesAllTargetAspectRatios() {
        #expect(DisplayFormat(aspectRatio: 1512.0 / 982.0) == .macBook16x10)
        #expect(DisplayFormat(aspectRatio: 2560.0 / 1440.0) == .standard16x9)
        #expect(DisplayFormat(aspectRatio: 1920.0 / 1080.0) == .standard16x9)
        #expect(DisplayFormat(aspectRatio: 1440.0 / 2560.0) == .portrait9x16)
        #expect(DisplayFormat(aspectRatio: 3440.0 / 1440.0) == .ultrawide21x9)
        #expect(DisplayFormat(aspectRatio: 5120.0 / 1440.0) == .superUltrawide32x9)
    }

    // MARK: - 2. Main display determination

    @Test
    func primaryIDWinsWithoutOverride() {
        let descriptors = [
            descriptor(1, bounds: DisplayRect(x: 0, y: 0, width: 3440, height: 1440)),
            descriptor(2, bounds: DisplayRect(x: 0, y: 1440, width: 1512, height: 982)),
        ]
        let topology = TopologyEngine.compute(descriptors: descriptors, primaryID: DisplayID(2))
        #expect(topology.mainDisplayID == DisplayID(2))
        #expect(topology.mainDisplay?.id == DisplayID(2))
    }

    @Test
    func mainOverrideWinsOverPrimaryID() {
        let descriptors = [
            descriptor(1, bounds: DisplayRect(x: 0, y: 0, width: 3440, height: 1440)),
            descriptor(2, bounds: DisplayRect(x: 0, y: 1440, width: 1512, height: 982)),
        ]
        let topology = TopologyEngine.compute(
            descriptors: descriptors,
            mainOverride: DisplayID(1),
            primaryID: DisplayID(2)
        )
        #expect(topology.mainDisplayID == DisplayID(1))
    }

    @Test
    func largestDisplayWinsWithoutHints() {
        let descriptors = [
            descriptor(1, bounds: DisplayRect(x: 0, y: 0, width: 1512, height: 982)),
            descriptor(2, bounds: DisplayRect(x: 0, y: 0, width: 3440, height: 1440)),
        ]
        let topology = TopologyEngine.compute(descriptors: descriptors)
        #expect(topology.mainDisplayID == DisplayID(2))
    }

    // MARK: - 3. Neighborhoods

    @Test
    func verticallyStackedDisplayIsBelowWithSharedEdge() throws {
        let main = DisplayRect(x: 0, y: 0, width: 3440, height: 1440)
        let below = DisplayRect(x: 0, y: 1440, width: 1512, height: 982)
        let topology = TopologyEngine.compute(
            descriptors: [descriptor(1, bounds: main), descriptor(2, bounds: below)],
            primaryID: DisplayID(1)
        )

        let position = try #require(topology.display(DisplayID(2))?.relativePosition)
        #expect(position.direction == .below)
        #expect(position.sharedEdgeLength > 0)
    }

    @Test
    func asymmetricThreeDisplaySetup() throws {
        let main = DisplayRect(x: 1440, y: 0, width: 2560, height: 1440)
        let leftPortrait = DisplayRect(x: 0, y: 0, width: 1440, height: 2560)
        let rightMacBook = DisplayRect(x: 4000, y: 0, width: 1512, height: 982)
        let topology = TopologyEngine.compute(
            descriptors: [
                descriptor(1, bounds: main),
                descriptor(2, bounds: leftPortrait),
                descriptor(3, bounds: rightMacBook),
            ],
            primaryID: DisplayID(1)
        )

        let left = try #require(topology.display(DisplayID(2)))
        #expect(left.relativePosition?.direction == .left)

        let right = try #require(topology.display(DisplayID(3)))
        #expect(right.relativePosition?.direction == .right)
    }

    @Test
    func mixedDPIPreservesDescriptorsAndNeighborhood() throws {
        let main = DisplayRect(x: 0, y: 0, width: 2560, height: 1440)
        let retina = DisplayRect(x: 2560, y: 0, width: 2560, height: 1440)
        let topology = TopologyEngine.compute(
            descriptors: [
                descriptor(1, bounds: main, backingScale: 1.0),
                descriptor(2, bounds: retina, backingScale: 2.0),
            ],
            primaryID: DisplayID(1)
        )

        let mainNode = try #require(topology.display(DisplayID(1)))
        #expect(mainNode.descriptor.backingScale == 1.0)

        let retinaNode = try #require(topology.display(DisplayID(2)))
        #expect(retinaNode.descriptor.backingScale == 2.0)
        #expect(retinaNode.relativePosition?.direction == .right)
    }

    // MARK: - 4. Main override isolation

    @Test
    func mainOverrideIsolationBetweenSetups() {
        let setupA: Set<DisplayFingerprint> = [
            DisplayFingerprint(name: "A1", nativeSize: DisplaySize(width: 100, height: 100)),
            DisplayFingerprint(name: "A2", nativeSize: DisplaySize(width: 200, height: 200)),
        ]
        let setupB: Set<DisplayFingerprint> = [
            DisplayFingerprint(name: "B1", nativeSize: DisplaySize(width: 300, height: 300)),
            DisplayFingerprint(name: "B2", nativeSize: DisplaySize(width: 400, height: 400)),
        ]

        let store = InMemoryMainOverrideStore()
        store.setOverride(DisplayID(2), for: setupA)

        #expect(store.override(for: setupA) == DisplayID(2))
        #expect(store.override(for: setupB) == nil)
    }

    // MARK: - 5. Fingerprint stability

    @Test
    func fingerprintStableKeyIsDeterministic() {
        let a = DisplayFingerprint(
            vendorID: 0x10AC,
            productID: 0x4141,
            serialNumber: 123,
            name: "Dell",
            nativeSize: DisplaySize(width: 2560, height: 1440)
        )
        let b = DisplayFingerprint(
            vendorID: 0x10AC,
            productID: 0x4141,
            serialNumber: 123,
            name: "Dell",
            nativeSize: DisplaySize(width: 2560, height: 1440)
        )
        let c = DisplayFingerprint(
            vendorID: 0x10AC,
            productID: 0x4141,
            serialNumber: 456,
            name: "Dell",
            nativeSize: DisplaySize(width: 2560, height: 1440)
        )

        #expect(a.stableKey == b.stableKey)
        #expect(a.stableKey != c.stableKey)
    }

    // MARK: - 6. Hotplug debouncer

    @Test
    func hotplugDebouncerFiresExactlyOnceWithLastPayload() {
        final class Recorder: @unchecked Sendable {
            var calls = 0
            var last: [DisplayDescriptor] = []
        }

        let recorder = Recorder()
        let debouncer = HotplugDebouncer(window: 0.25, queue: .main) { payload in
            recorder.calls += 1
            recorder.last = payload
        }

        for index in 0..<20 {
            debouncer.receive([
                descriptor(index, bounds: DisplayRect(x: 0, y: 0, width: 100, height: 100))
            ])
        }
        debouncer.flushNow()

        #expect(recorder.calls == 1)
        #expect(recorder.last.count == 1)
        #expect(recorder.last.first?.id == DisplayID(19))
    }

    // MARK: - 7. Additional regression coverage

    @Test
    func hotplugDebouncerFlushWithoutReceiveDoesNotFire() {
        final class Recorder: @unchecked Sendable {
            var calls = 0
        }

        let recorder = Recorder()
        let debouncer = HotplugDebouncer(window: 0.25, queue: .main) { _ in
            recorder.calls += 1
        }
        debouncer.flushNow()

        #expect(recorder.calls == 0)
    }

    @Test
    func emptyDescriptorsYieldEmptyTopologyWithSentinel() {
        let topology = TopologyEngine.compute(descriptors: [])
        #expect(topology.displays.isEmpty)
        #expect(topology.mainDisplayID == DisplayID(-1))
        #expect(topology.mainDisplay == nil)
    }

    @Test
    func unknownAspectRatioClassifiesAsUnknown() {
        #expect(DisplayFormat(aspectRatio: 4.0 / 3.0) == .unknown)
    }

    @Test
    func mainOverrideWithUnknownIDFallsBackToPrimaryID() {
        let descriptors = [
            descriptor(1, bounds: DisplayRect(x: 0, y: 0, width: 3440, height: 1440)),
            descriptor(2, bounds: DisplayRect(x: 0, y: 1440, width: 1512, height: 982)),
        ]
        let topology = TopologyEngine.compute(
            descriptors: descriptors,
            mainOverride: DisplayID(99),
            primaryID: DisplayID(2)
        )
        #expect(topology.mainDisplayID == DisplayID(2))
    }

    @Test
    func mainOverrideWithUnknownIDFallsBackToLargestDisplay() {
        let descriptors = [
            descriptor(1, bounds: DisplayRect(x: 0, y: 0, width: 1512, height: 982)),
            descriptor(2, bounds: DisplayRect(x: 0, y: 0, width: 3440, height: 1440)),
        ]
        let topology = TopologyEngine.compute(descriptors: descriptors, mainOverride: DisplayID(99))
        #expect(topology.mainDisplayID == DisplayID(2))
    }

    @Test
    func userDefaultsMainOverrideStorePersistsAcrossInstances() throws {
        let suiteName = "brunoswallpaper.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let setupA: Set<DisplayFingerprint> = [
            DisplayFingerprint(name: "A1", nativeSize: DisplaySize(width: 2560, height: 1440)),
            DisplayFingerprint(name: "A2", nativeSize: DisplaySize(width: 1512, height: 982)),
        ]
        let setupB: Set<DisplayFingerprint> = [
            DisplayFingerprint(name: "B1", nativeSize: DisplaySize(width: 3440, height: 1440)),
        ]

        let writer = UserDefaultsMainOverrideStore(defaults: defaults)
        writer.setOverride(DisplayID(42), for: setupA)

        let reader = UserDefaultsMainOverrideStore(defaults: defaults)
        #expect(reader.override(for: setupA) == DisplayID(42))
        #expect(reader.override(for: setupB) == nil)

        reader.setOverride(nil, for: setupA)
        #expect(writer.override(for: setupA) == nil)
    }
}
