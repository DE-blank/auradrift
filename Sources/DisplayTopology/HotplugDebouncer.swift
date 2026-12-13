import Dispatch
import Foundation

/// Debounces bursts of display-changes notifications so that `onStable` fires
/// once, with the last observed state, after the layout has settled.
public final class HotplugDebouncer: @unchecked Sendable {
    private let window: TimeInterval
    private let queue: DispatchQueue
    private let onStable: @Sendable ([DisplayDescriptor]) -> Void

    private let lock = NSLock()
    private var generation: UInt64 = 0
    private var pendingWorkItem: DispatchWorkItem?
    private var lastDescriptors: [DisplayDescriptor]?

    public init(
        window: TimeInterval = 0.25,
        queue: DispatchQueue = .main,
        onStable: @escaping @Sendable ([DisplayDescriptor]) -> Void
    ) {
        self.window = window
        self.queue = queue
        self.onStable = onStable
    }

    /// Records the latest state and (re)schedules the stability callback.
    public func receive(_ descriptors: [DisplayDescriptor]) {
        lock.lock()
        generation &+= 1
        let capturedGeneration = generation
        lastDescriptors = descriptors
        pendingWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.fire(generation: capturedGeneration)
        }
        pendingWorkItem = workItem
        lock.unlock()
        queue.asyncAfter(deadline: .now() + window, execute: workItem)
    }

    /// Cancels the pending callback and invokes `onStable` immediately with the
    /// last received state (if any).
    public func flushNow() {
        lock.lock()
        generation &+= 1
        pendingWorkItem?.cancel()
        pendingWorkItem = nil
        let snapshot = lastDescriptors
        lastDescriptors = nil
        lock.unlock()
        if let snapshot {
            onStable(snapshot)
        }
    }

    deinit {
        lock.lock()
        pendingWorkItem?.cancel()
        pendingWorkItem = nil
        lock.unlock()
    }

    private func fire(generation capturedGeneration: UInt64) {
        lock.lock()
        guard capturedGeneration == generation else {
            lock.unlock()
            return
        }
        pendingWorkItem = nil
        let snapshot = lastDescriptors
        lastDescriptors = nil
        lock.unlock()
        if let snapshot {
            onStable(snapshot)
        }
    }
}
