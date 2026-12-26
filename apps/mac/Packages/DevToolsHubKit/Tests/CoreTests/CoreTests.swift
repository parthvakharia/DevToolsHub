import Carbon.HIToolbox
import Foundation
import Testing
@testable import Core

@MainActor
final class FakeRegistrar: HotkeyRegistering {
    var onPress: ((UInt32) -> Void)?
    var active: [UInt32: KeyCombo] = [:]
    var refused: Set<KeyCombo> = []
    var system: Set<KeyCombo> = []

    func register(_ combo: KeyCombo, id: UInt32) -> Bool {
        active[id] = nil
        guard !refused.contains(combo) else { return false }
        active[id] = combo
        return true
    }
    func unregister(id: UInt32) { active[id] = nil }
    func systemShortcuts() -> Set<KeyCombo> { system }
    var canReplaceAppSwitcher = true
    var isRecording = false
    func setRecording(_ isRecording: Bool) { self.isRecording = isRecording }
    func releaseSystemKeys() {}
}

private let comboA = KeyCombo(keyCode: kVK_ANSI_A, modifiers: cmdKey | optionKey)
private let comboB = KeyCombo(keyCode: kVK_ANSI_B, modifiers: cmdKey | optionKey)
private let comboC = KeyCombo(keyCode: kVK_ANSI_C, modifiers: cmdKey | optionKey)

@MainActor
@Suite struct HotkeyTests {
    let registrar = FakeRegistrar()
    let defaults = UserDefaults(suiteName: "test-\(UUID().uuidString)")!
    let first = HotkeyAction(id: "first", title: "First", defaultCombo: comboA)
    let second = HotkeyAction(id: "second", title: "Second", defaultCombo: comboB)

    func makeCenter(perform: @escaping (String) -> Void = { _ in }) -> HotkeyCenter {
        HotkeyCenter(actions: [first, second], registrar: registrar, defaults: defaults, perform: perform)
    }

    @Test func registersDefaultsAndPerformsTheRightAction() {
        var performed: [String] = []
        let center = makeCenter { performed.append($0) }
        #expect(registrar.active == [1: comboA, 2: comboB])
        registrar.onPress?(2)
        registrar.onPress?(99)
        #expect(performed == ["second"])
        _ = center
    }

    @Test func changesAndClearedShortcutsSurviveRelaunch() {
        let center = makeCenter()
        #expect(center.set(comboC, for: first) == nil)
        #expect(center.set(nil, for: second) == nil)
        let relaunched = makeCenter()
        #expect(relaunched.combos == ["first": comboC])
    }

    @Test func rejectsConflictsAndKeepsTheOldShortcut() {
        registrar.system = [comboC]
        let center = makeCenter()
        #expect(center.set(comboB, for: first) == .usedByAction("Second"))
        #expect(center.set(comboC, for: first) == .usedBySystem)
        #expect(center.set(KeyCombo(keyCode: kVK_ANSI_A, modifiers: shiftKey), for: first) == .needsModifier)
        #expect(center.set(KeyCombo(keyCode: kVK_Tab, modifiers: cmdKey), for: first) == .usedBySystem)
        #expect(center.set(KeyCombo(keyCode: kVK_Tab, modifiers: cmdKey | shiftKey), for: first) == .usedBySystem)
        #expect(center.combos["first"] == comboA)
        #expect(registrar.active[1] == comboA)
        #expect(center.set(KeyCombo(keyCode: kVK_Tab, modifiers: optionKey), for: first) == nil)
    }

    @Test func onlySwitchersCanReplaceTheAppSwitcher() {
        let commandTab = KeyCombo(keyCode: kVK_Tab, modifiers: cmdKey)
        let switcher = HotkeyAction(id: "switcher", title: "Switcher", defaultCombo: nil, replacesAppSwitcher: true)
        let center = HotkeyCenter(actions: [first, switcher], registrar: registrar, defaults: defaults) { _ in }
        center.pause()
        #expect(registrar.isRecording)
        #expect(center.set(commandTab, for: first) == .usedBySystem)
        #expect(center.set(commandTab, for: switcher) == nil)
        center.resume()
        #expect(!registrar.isRecording)
        #expect(registrar.active[2] == commandTab)
        let commandGrave = KeyCombo(keyCode: kVK_ANSI_Grave, modifiers: cmdKey)
        registrar.system = [commandGrave]
        #expect(center.set(commandGrave, for: first) == .usedBySystem)
        #expect(center.set(commandGrave, for: switcher) == nil)
        registrar.canReplaceAppSwitcher = false
        #expect(center.set(commandTab, for: switcher) == .usedBySystem)
    }

    @Test func appSwitcherKeysAreGivenBack() {
        var on: [Int32: Bool] = [1: true, 2: true]
        let system = SystemAppSwitcher.System(isEnabled: { on[$0]! }, setEnabled: { on[$0] = $1 })
        let keys = SystemAppSwitcher(system: system, defaults: defaults)
        keys.take()
        #expect(on == [1: false, 2: false])
        keys.giveBack()
        #expect(on == [1: true, 2: true])

        // Another switcher quit and turned one back on while we still use it.
        keys.take()
        on[1] = true
        keys.take()
        #expect(on == [1: false, 2: false])
        keys.giveBack()
        #expect(on == [1: true, 2: true])

        // Stopped without a chance to give them back: the next launch does it.
        keys.take()
        _ = SystemAppSwitcher(system: system, defaults: defaults)
        #expect(on == [1: true, 2: true])

        // Another switcher turned them off, so they aren't ours to turn on.
        on = [1: false, 2: false]
        let other = SystemAppSwitcher(system: system, defaults: defaults)
        other.take()
        other.giveBack()
        #expect(on == [1: false, 2: false])
    }

    @Test func defaultsCanAlwaysBeRestored() {
        registrar.system = [comboA]
        let center = makeCenter()
        #expect(center.set(nil, for: first) == nil)
        #expect(center.reset(first) == nil)
        #expect(registrar.active[1] == comboA)
    }

    @Test func refusedShortcutRestoresTheOldOne() {
        registrar.refused = [comboC]
        let center = makeCenter()
        #expect(center.set(comboC, for: first) == .rejected)
        #expect(registrar.active[1] == comboA)
    }

    @Test func capturedKeysWorkUntilReleased() {
        var pressed: [String] = []
        let center = makeCenter { pressed.append($0) }
        center.capture([(comboC, { pressed.append("captured") })])
        #expect(registrar.active[1000] == comboC)
        registrar.onPress?(1000)
        registrar.onPress?(1)
        center.releaseCaptured()
        registrar.onPress?(1000)
        #expect(pressed == ["captured", "first"])
        #expect(registrar.active == [1: comboA, 2: comboB])
    }

    @Test func disabledShortcutsAreLeftFree() {
        let center = HotkeyCenter(
            actions: [first, second], registrar: registrar, defaults: defaults, disabled: ["second"]) { _ in }
        #expect(registrar.active == [1: comboA])
        center.set(comboC, for: second)
        #expect(registrar.active == [1: comboA])
        center.setEnabled(true, for: second)
        #expect(registrar.active == [1: comboA, 2: comboC])
        center.setEnabled(false, for: second)
        #expect(registrar.active == [1: comboA])
    }

    @Test func recordingPausesShortcuts() {
        let center = makeCenter()
        center.pause()
        #expect(registrar.active.isEmpty)
        center.set(comboC, for: first)
        #expect(registrar.active.isEmpty)
        center.resume()
        #expect(registrar.active == [1: comboC, 2: comboB])
    }
}

@MainActor
@Suite struct KeyComboTests {
    @Test func displaysModifiersInMacOrder() {
        let combo = KeyCombo(keyCode: kVK_Space, modifiers: cmdKey | shiftKey | optionKey | controlKey)
        #expect(combo.displayString == "⌃⌥⇧⌘Space")
    }

    @Test func functionKeysNeedNoModifier() {
        #expect(KeyCombo(keyCode: kVK_F6, modifiers: 0).isUsableAsGlobalShortcut)
        #expect(!KeyCombo(keyCode: kVK_ANSI_A, modifiers: 0).isUsableAsGlobalShortcut)
    }
}

@Suite struct ToolSearchTests {
    private func search(_ query: String) -> [String] {
        Tool.all.filter { $0.matches(query) }.map(\.id)
    }

    @Test func findsToolsByNameKeywordAndPrefix() {
        #expect(search("yaml") == ["formatter"])
        #expect(search("GUID") == ["uuid"])
        #expect(search("alt-tab") == ["switcher"])
        #expect(search("jwt dec") == ["jwt"])
        #expect(search("zzz").isEmpty)
        #expect(search(" ").count == Tool.all.count)
    }

    @Test func idsAreUnique() {
        #expect(Set(Tool.all.map(\.id)).count == Tool.all.count)
    }
}

@MainActor
@Suite struct PermissionReminderTests {
    let defaults = UserDefaults(suiteName: "test-\(UUID().uuidString)")!

    @Test func remindsOnlyWhileANeededPermissionIsMissing() {
        var allowed: Set<Permission> = []
        let center = PermissionCenter(defaults: defaults) { allowed.contains($0) }
        #expect(center.launchReminder(needed: []).isEmpty)
        #expect(center.launchReminder(needed: [.accessibility]) == [.accessibility])
        allowed.insert(.accessibility)
        center.refresh()
        #expect(center.launchReminder(needed: [.accessibility]).isEmpty)
    }

    @Test func mutingSurvivesRelaunchAndCanBeUndone() {
        PermissionCenter(defaults: defaults) { _ in false }.remindsAtLaunch = false
        let relaunched = PermissionCenter(defaults: defaults) { _ in false }
        #expect(relaunched.launchReminder(needed: [.accessibility]).isEmpty)
        relaunched.remindsAtLaunch = true
        let again = PermissionCenter(defaults: defaults) { _ in false }
        #expect(again.launchReminder(needed: [.accessibility]) == [.accessibility])
    }
}

@MainActor
@Suite struct UpdateTests {
    private func status(current: String = "0.2.0", _ body: String, code: Int = 200) async -> UpdateChecker.Status {
        let checker = UpdateChecker(current: current) { (Data(body.utf8), code) }
        await checker.check()
        return checker.status
    }

    @Test func comparesVersionsAsNumbers() throws {
        #expect(try #require(AppVersion("v0.10.0")) > #require(AppVersion("0.9.1")))
        #expect(AppVersion("1.2") == AppVersion("1.2.0"))
        for text in ["", "v", "1..2", "1.0-beta", "-1.0"] { #expect(AppVersion(text) == nil) }
    }

    @Test func reportsNewerVersionsOnly() async throws {
        #expect(await status(#"{"tag_name":"v0.3.0"}"#) == .available(try #require(AppVersion("0.3.0"))))
        #expect(await status(#"{"tag_name":"v0.2.0"}"#) == .upToDate)
        #expect(await status(#"{"tag_name":"v0.1.0"}"#) == .upToDate)
    }

    @Test func explainsFailures() async {
        for (body, code) in [("{}", 404), ("{}", 403), ("not json", 200), (#"{"tag_name":"latest"}"#, 200)] {
            guard case .failed = await status(body, code: code) else {
                Issue.record("Expected a failure for \(code) \(body)")
                continue
            }
        }
        let offline = UpdateChecker(current: "0.2.0") { throw URLError(.notConnectedToInternet) }
        await offline.check()
        #expect(offline.status == .failed("Couldn’t reach GitHub. Check your internet connection."))
    }
}
