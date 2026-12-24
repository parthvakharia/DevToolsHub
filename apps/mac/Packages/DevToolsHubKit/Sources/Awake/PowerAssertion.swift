import Foundation
import IOKit.ps
import IOKit.pwr_mgt

/// What stays awake.
public enum AwakeKind: String, Codable, Sendable {
    /// The Mac and its display. The screen doesn't dim, turn off or lock.
    case display
    /// Only the Mac. The display may turn off and lock, while downloads and builds carry on.
    case system
}

/// Holds the Mac awake. A protocol so tests don't really keep the Mac awake.
@MainActor
public protocol PowerAsserting: AnyObject {
    /// Replaces any earlier hold. Returns false if macOS refused.
    func hold(_ kind: AwakeKind, reason: String) -> Bool
    func release()
}

/// macOS power assertions, the same mechanism as the `caffeinate` command. They need no permission,
/// and macOS drops them on its own if the app quits or crashes, so the Mac can never be left stuck awake.
/// They show in Activity Monitor's Energy tab and in `pmset -g assertions`.
@MainActor
public final class SystemPowerAssertion: PowerAsserting {
    private var id: IOPMAssertionID?

    public init() {}

    public func hold(_ kind: AwakeKind, reason: String) -> Bool {
        release()
        let type = kind == .display ? kIOPMAssertionTypePreventUserIdleDisplaySleep : kIOPMAssertionTypePreventUserIdleSystemSleep
        var newID: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(
            type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), reason as CFString, &newID)
        guard result == kIOReturnSuccess else { return false }
        id = newID
        return true
    }

    public func release() {
        guard let id else { return }
        IOPMAssertionRelease(id)
        self.id = nil
    }
}

/// The battery's charge, or nil on a Mac without one.
public struct BatteryState: Equatable, Sendable {
    public var percent: Int
    public var isCharging: Bool

    public init(percent: Int, isCharging: Bool) {
        self.percent = percent
        self.isCharging = isCharging
    }

    /// Reads the internal battery. Nil on desktop Macs.
    public static func current() -> BatteryState? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let capacity = description[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            let onPower = description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            return BatteryState(percent: capacity * 100 / maximum, isCharging: onPower)
        }
        return nil
    }
}
