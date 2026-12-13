import AppKit
import Foundation
import IOKit.ps

import PowerGuard

/// Zero-polling observer translating macOS power source, Low Power Mode,
/// display sleep, and screen lock events into `PowerState` updates.
@MainActor
public final class SystemPowerObserver {
    private let onChange: @MainActor (PowerState) -> Void

    private var isDisplayAsleep: Bool = false
    private var isSessionLocked: Bool = false
    public private(set) var currentState: PowerState

    private var powerSourceRunLoopSource: CFRunLoopSource?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var defaultCenterObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []

    public init(onChange: @escaping @MainActor (PowerState) -> Void) {
        self.onChange = onChange
        self.currentState = PowerState(
            source: Self.readPowerSource(),
            isLowPowerModeEnabled: ProcessInfo.processInfo.isLowPowerModeEnabled,
            isScreenLocked: false
        )

        registerPowerSourceCallback()
        registerNotificationObservers()
    }

    deinit {
        MainActor.assumeIsolated {
            stop()
        }
    }

    public func stop() {
        if let source = powerSourceRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            powerSourceRunLoopSource = nil
        }

        let defaultCenter = NotificationCenter.default
        for observer in defaultCenterObservers {
            defaultCenter.removeObserver(observer)
        }
        defaultCenterObservers.removeAll()

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            workspaceCenter.removeObserver(observer)
        }
        workspaceObservers.removeAll()

        let distributedCenter = DistributedNotificationCenter.default()
        for observer in distributedObservers {
            distributedCenter.removeObserver(observer)
        }
        distributedObservers.removeAll()
    }

    private func registerPowerSourceCallback() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            MainActor.assumeIsolated {
                let observer = Unmanaged<SystemPowerObserver>.fromOpaque(context).takeUnretainedValue()
                observer.refresh()
            }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            self.powerSourceRunLoopSource = source
        }
    }

    private func registerNotificationObservers() {
        let defaultCenter = NotificationCenter.default
        defaultCenterObservers.append(
            defaultCenter.addObserver(
                forName: .NSProcessInfoPowerStateDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refresh()
                }
            }
        )

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.screensDidSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isDisplayAsleep = true
                    self?.refresh()
                }
            }
        )
        workspaceObservers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.screensDidWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isDisplayAsleep = false
                    self?.refresh()
                }
            }
        )
        workspaceObservers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.sessionDidResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isSessionLocked = true
                    self?.refresh()
                }
            }
        )
        workspaceObservers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.sessionDidBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isSessionLocked = false
                    self?.refresh()
                }
            }
        )

        let distributedCenter = DistributedNotificationCenter.default()
        distributedObservers.append(
            distributedCenter.addObserver(
                forName: Notification.Name("com.apple.screenIsLocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isSessionLocked = true
                    self?.refresh()
                }
            }
        )
        distributedObservers.append(
            distributedCenter.addObserver(
                forName: Notification.Name("com.apple.screenIsUnlocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.isSessionLocked = false
                    self?.refresh()
                }
            }
        )
    }

    private func refresh() {
        let next = PowerState(
            source: Self.readPowerSource(),
            isLowPowerModeEnabled: ProcessInfo.processInfo.isLowPowerModeEnabled,
            isScreenLocked: isDisplayAsleep || isSessionLocked
        )
        guard next != currentState else { return }
        currentState = next
        onChange(next)
    }

    private static func readPowerSource() -> PowerSource {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeRetainedValue() as String? else {
            return .ac
        }
        return type == kIOPSBatteryPowerValue ? .battery : .ac
    }
}
