import Foundation
import Testing
@testable import Awake

@MainActor
final class FakePower: PowerAsserting {
    var held: AwakeKind?
    var refuses = false
    func hold(_ kind: AwakeKind, reason: String) -> Bool {
        guard !refuses else { return false }
        held = kind
        return true
    }
    func release() { held = nil }
}

@MainActor
@Suite struct KeepAwakeTests {
    let power = FakePower()
    let defaults = UserDefaults(suiteName: "test-\(UUID().uuidString)")!
    let clock = Clock()
    var running: Set<String> = ["com.apple.dt.Xcode"]

    final class Clock: @unchecked Sendable {
        var date = Date(timeIntervalSince1970: 1_800_000_000)
        var battery: BatteryState?
    }

    func make(running: Set<String> = ["com.apple.dt.Xcode"]) -> KeepAwake {
        KeepAwake(power: power, defaults: defaults, now: { [clock] in clock.date },
                  battery: { [clock] in clock.battery }, isRunning: { running.contains($0) })
    }

    @Test func timedSessionEndsOnItsOwn() {
        let awake = make()
        awake.start(.minutes(30))
        #expect(power.held == .display)
        #expect(awake.remaining == 1800)
        clock.date += 1799
        awake.check()
        #expect(awake.isOn)
        clock.date += 1
        awake.check()
        #expect(!awake.isOn)
        #expect(power.held == nil)
        #expect(awake.lastEnding == "Ended after 30 min")
    }

    @Test func extendingAddsTime() {
        let awake = make()
        awake.start(.minutes(60))
        clock.date += 3000
        awake.extend(minutes: 15)
        #expect(awake.remaining.map { $0.rounded() } == 1500)
        #expect(awake.session?.limit == .minutes(75))
    }

    @Test func endsWhenTheAppQuits() {
        var running: Set<String> = ["com.apple.dt.Xcode"]
        let awake = KeepAwake(power: power, defaults: defaults, now: { [clock] in clock.date },
                              battery: { nil }, isRunning: { running.contains($0) })
        awake.start(.whileRunning(bundleID: "com.apple.dt.Xcode", name: "Xcode"))
        #expect(awake.isOn)
        running.removeAll()
        awake.check()
        #expect(!awake.isOn)
        #expect(awake.lastEnding == "Ended when Xcode quit")
        awake.start(.whileRunning(bundleID: "com.apple.dt.Xcode", name: "Xcode"))
        #expect(!awake.isOn)
        #expect(awake.problem == "Xcode isn’t open.")
    }

    @Test func batteryFloorOnlyCountsWhenNotCharging() {
        let awake = make()
        awake.batteryFloor = 20
        clock.battery = BatteryState(percent: 15, isCharging: true)
        awake.start(.indefinitely)
        #expect(awake.isOn)
        clock.battery = BatteryState(percent: 20, isCharging: false)
        awake.check()
        #expect(!awake.isOn)
        #expect(awake.lastEnding == "Ended when the battery fell to 20%")
    }

    @Test func changingKindReassertsAndSettingsPersist() {
        let awake = make()
        awake.start(.indefinitely)
        awake.kind = .system
        #expect(power.held == .system)
        awake.shortcutLimit = .minutes(60)
        awake.batteryFloor = 10
        let again = make()
        #expect(again.kind == .system)
        #expect(again.shortcutLimit == .minutes(60))
        #expect(again.batteryFloor == 10)
    }

    @Test func toggleAndRefusal() {
        let awake = make()
        awake.shortcutLimit = .minutes(15)
        awake.toggle()
        #expect(awake.session?.limit == .minutes(15))
        awake.toggle()
        #expect(!awake.isOn)
        power.refuses = true
        awake.start(.indefinitely)
        #expect(!awake.isOn)
        #expect(awake.problem != nil)
        awake.start(.until(clock.date - 60))
        #expect(awake.problem == "Choose a time in the future.")
    }

    @Test func titles() {
        #expect(AwakeLimit.minutes(90).title == "1 h 30 min")
        #expect(AwakeLimit.minutes(120).title == "2 h")
        #expect(AwakeLimit(presetKey: "240") == .minutes(240))
        #expect(AwakeLimit(presetKey: "x") == .indefinitely)
    }
}
