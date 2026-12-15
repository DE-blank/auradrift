import CoreAudio
import Foundation
import os

/// Captures system audio output via macOS 14.2+ CoreAudio Process Tap (`CATapDescription`)
/// and publishes real-time `AudioCloudSignal` values without third-party drivers or
/// screen-recording permissions.
public final class SystemAudioTap: @unchecked Sendable {
    public enum Status: Equatable, Sendable {
        case inactive
        case running
        case permissionDenied
        case unavailable(String)
    }

    private struct SharedState {
        var signal: AudioCloudSignal = .zero
        var lastCallbackTime: TimeInterval = 0
    }

    private let stateLock = OSAllocatedUnfairLock(initialState: SharedState())
    private let analyzer = AudioCloudAnalyzer(fftSize: 1024)
    private let lifecycleLock = NSLock()

    private var tapID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateDeviceID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var sampleRate: Double = 48_000
    private var channelCount: Int = 2

    public private(set) var status: Status = .inactive

    public init() {}

    deinit {
        stop()
    }

    /// Reads the latest smoothed audio signal. Safe to call from any thread.
    public func currentSignal(now: TimeInterval = CFAbsoluteTimeGetCurrent()) -> AudioCloudSignal {
        stateLock.withLock { state in
            if state.lastCallbackTime > 0, (now - state.lastCallbackTime) > 0.35 {
                return AudioCloudSignal(
                    kickDrive: 0,
                    macroEnergy: 0,
                    subPulse: 0,
                    isActive: (now - state.lastCallbackTime) <= 1.5 && state.signal.isActive
                )
            }
            return state.signal
        }
    }

    @discardableResult
    public func start() -> Status {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }

        if status == .running {
            return .running
        }

        if #available(macOS 14.2, *) {
            return startProcessTapLocked()
        } else {
            status = .unavailable("Requires macOS 14.2 or later")
            return status
        }
    }

    public func stop() {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        teardownLocked()
        status = .inactive
        analyzer.reset()
        stateLock.withLock { state in
            state.signal = .zero
            state.lastCallbackTime = 0
        }
    }

    @available(macOS 14.2, *)
    private func startProcessTapLocked() -> Status {
        teardownLocked()
        analyzer.reset()

        let tapDescription = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        tapDescription.name = "Auradrift Audio Tap"
        tapDescription.isPrivate = true
        tapDescription.muteBehavior = .unmuted

        var createdTapID = AudioObjectID(kAudioObjectUnknown)
        let tapErr = AudioHardwareCreateProcessTap(tapDescription, &createdTapID)
        guard tapErr == noErr, createdTapID != AudioObjectID(kAudioObjectUnknown) else {
            if tapErr == kAudioHardwareNotRunningError || tapErr == OSStatus(kAudioHardwareBadObjectError) {
                status = .unavailable("System audio tap failed (OSStatus \(tapErr))")
            } else {
                status = .permissionDenied
            }
            return status
        }
        self.tapID = createdTapID

        var streamDesc = AudioStreamBasicDescription()
        var propSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var formatAddress = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(createdTapID, &formatAddress, 0, nil, &propSize, &streamDesc) == noErr {
            if streamDesc.mSampleRate > 0 {
                self.sampleRate = streamDesc.mSampleRate
            }
            if streamDesc.mChannelsPerFrame > 0 {
                self.channelCount = Int(streamDesc.mChannelsPerFrame)
            }
        }

        let aggregateUID = "dev.blankde.auradrift.audiotap.\(UUID().uuidString)"
        let aggregateDescription: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Auradrift Audio Tap Device",
            kAudioAggregateDeviceUIDKey: aggregateUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: tapDescription.uuid.uuidString
                ]
            ]
        ]

        var createdAggregateID = AudioObjectID(kAudioObjectUnknown)
        let aggErr = AudioHardwareCreateAggregateDevice(aggregateDescription as CFDictionary, &createdAggregateID)
        guard aggErr == noErr, createdAggregateID != AudioObjectID(kAudioObjectUnknown) else {
            teardownLocked()
            status = .unavailable("Aggregate device creation failed (OSStatus \(aggErr))")
            return status
        }
        self.aggregateDeviceID = createdAggregateID

        let capturedSampleRate = self.sampleRate
        let capturedChannels = max(1, self.channelCount)
        let analyzer = self.analyzer
        let stateLock = self.stateLock

        var createdIOProcID: AudioDeviceIOProcID?
        let ioQueue = DispatchQueue(label: "dev.blankde.auradrift.audiotap.io", qos: .userInteractive)
        let procErr = AudioDeviceCreateIOProcIDWithBlock(&createdIOProcID, createdAggregateID, ioQueue) { _, inInputData, _, _, _ in
            let now = CFAbsoluteTimeGetCurrent()
            let bufferList = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
            guard let firstBuffer = bufferList.first,
                  let dataPtr = firstBuffer.mData,
                  firstBuffer.mDataByteSize > 0 else {
                return
            }

            let floatCount = Int(firstBuffer.mDataByteSize) / MemoryLayout<Float>.size
            guard floatCount > 0 else { return }

            let floatPtr = dataPtr.assumingMemoryBound(to: Float.self)
            let samples = UnsafeBufferPointer(start: floatPtr, count: floatCount)
            let channels = max(1, Int(firstBuffer.mNumberChannels > 0 ? firstBuffer.mNumberChannels : UInt32(capturedChannels)))

            let signal = analyzer.process(
                samples: samples,
                channelCount: channels,
                sampleRate: capturedSampleRate,
                timestamp: now
            )
            stateLock.withLock { state in
                state.signal = signal
                state.lastCallbackTime = now
            }
        }

        guard procErr == noErr, let validProcID = createdIOProcID else {
            teardownLocked()
            status = .unavailable("Audio IOProc creation failed (OSStatus \(procErr))")
            return status
        }
        self.ioProcID = validProcID

        let startErr = AudioDeviceStart(createdAggregateID, validProcID)
        guard startErr == noErr else {
            teardownLocked()
            status = .permissionDenied
            return status
        }

        status = .running
        return .running
    }

    private func teardownLocked() {
        if let procID = ioProcID, aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) {
            AudioDeviceStop(aggregateDeviceID, procID)
            AudioDeviceDestroyIOProcID(aggregateDeviceID, procID)
        }
        ioProcID = nil

        if aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
        }
        aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)

        if #available(macOS 14.2, *), tapID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyProcessTap(tapID)
        }
        tapID = AudioObjectID(kAudioObjectUnknown)
    }
}
