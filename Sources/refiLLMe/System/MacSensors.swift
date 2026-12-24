import AppKit
import IOKit
import IOKit.ps
import Network
import os
import RefillCore
import RefillRuntime

/// Network, power, lid and sleep, read afresh whenever somebody asks.
final class MacSensors: @unchecked Sendable {
    private let network = NWPathMonitor()
    private let sleep = OSAllocatedUnfairLock(initialState: SleepWatch())
    private var observers: [any NSObjectProtocol] = []

    /// - Parameter changed: The network is back or the Mac is awake again, so nothing has to wait for the next look.
    init(changed: @escaping @Sendable () -> Void) {
        network.pathUpdateHandler = { _ in changed() }
        network.start(queue: DispatchQueue(label: "network"))
        for (name, goesToSleep) in [
            (NSWorkspace.willSleepNotification, true), (NSWorkspace.didWakeNotification, false), (NSWorkspace.screensDidWakeNotification, false),
        ] {
            let observer = NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.sleep.withLock { goesToSleep ? $0.willSleep() : $0.didWake() }
                changed()
            }
            observers.append(observer)
        }
    }

    deinit {
        network.cancel()
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
    }

    var surroundings: Surroundings {
        Surroundings(isOnline: isAwake && network.currentPath.status == .satisfied, isOnPower: Self.isOnPower, isLidClosed: Self.isLidClosed)
    }

    private var isAwake: Bool {
        let isScreenOn = Self.isScreenOn
        return sleep.withLock { $0.isAwake(isScreenOn: isScreenOn) }
    }

    private static var isScreenOn: Bool {
        let screen = CGMainDisplayID()
        return screen != kCGNullDirectDisplay && CGDisplayIsAsleep(screen) == 0
    }

    private static var isOnPower: Bool {
        guard let sources = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(sources)?.takeUnretainedValue()
        else { return true }
        return type as String != kIOPSBatteryPowerValue
    }

    /// A Mac without a lid has none to close.
    private static var isLidClosed: Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        let state = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)
        return state?.takeRetainedValue() as? Bool ?? false
    }
}
