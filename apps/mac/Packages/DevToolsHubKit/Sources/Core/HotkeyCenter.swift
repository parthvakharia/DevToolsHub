import Foundation
import Observation

/// Something a global shortcut can trigger.
public struct HotkeyAction: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let defaultCombo: KeyCombo?
    /// Whether it may use ⌘Tab and ⌘` in place of macOS's app switcher.
    public let replacesAppSwitcher: Bool

    public init(id: String, title: String, defaultCombo: KeyCombo?, replacesAppSwitcher: Bool = false) {
        self.id = id
        self.title = title
        self.defaultCombo = defaultCombo
        self.replacesAppSwitcher = replacesAppSwitcher
    }
}

public enum HotkeyProblem: Equatable, Sendable {
    case needsModifier
    case usedByAction(String)
    case usedBySystem
    case rejected

    public var message: String {
        switch self {
        case .needsModifier: "Add ⌘, ⌥ or ⌃ to the shortcut."
        case .usedByAction(let title): "Already used by “\(title)”."
        case .usedBySystem: "macOS already uses this shortcut."
        case .rejected: "macOS wouldn’t accept this shortcut. Try another."
        }
    }
}

/// Owns every global shortcut: saves choices, registers them and reports conflicts.
@MainActor
@Observable
public final class HotkeyCenter {
    public let actions: [HotkeyAction]
    public private(set) var combos: [String: KeyCombo] = [:]
    public private(set) var problems: [String: HotkeyProblem] = [:]
    /// Shortcuts whose feature is off. They keep their setting but are left free for other apps.
    public private(set) var disabled: Set<String>

    @ObservationIgnored private let registrar: any HotkeyRegistering
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let perform: (String) -> Void
    @ObservationIgnored private var isPaused = false
    @ObservationIgnored private var captured: [UInt32: () -> Void] = [:]
    private static let storageKey = "hotkeys"
    private static let firstCapturedID: UInt32 = 1000

    public init(
        actions: [HotkeyAction], registrar: any HotkeyRegistering,
        defaults: UserDefaults = .standard, disabled: Set<String> = [], perform: @escaping (String) -> Void
    ) {
        self.disabled = disabled
        self.actions = actions
        self.registrar = registrar
        self.defaults = defaults
        self.perform = perform

        let saved = Self.load(from: defaults)
        for action in actions {
            if let choice = saved[action.id] {
                combos[action.id] = choice.combo
            } else {
                combos[action.id] = action.defaultCombo
            }
        }
        registrar.onPress = { [weak self] id in self?.pressed(id) }
        registerAll()
    }

    /// Saves a shortcut, or returns why it can't be used and keeps the old one. `nil` clears it.
    @discardableResult
    public func set(_ combo: KeyCombo?, for action: HotkeyAction) -> HotkeyProblem? {
        guard let id = registrationID(action) else { return .rejected }
        let previous = combos[action.id]
        if let combo {
            if let problem = validate(combo, for: action) { return problem }
            if !registrar.register(combo, id: id) {
                if let previous { _ = registrar.register(previous, id: id) }
                if isPaused || disabled.contains(action.id) { registrar.unregister(id: id) }
                return .rejected
            }
            if isPaused || disabled.contains(action.id) { registrar.unregister(id: id) }
        } else {
            registrar.unregister(id: id)
        }
        combos[action.id] = combo
        problems[action.id] = nil
        save()
        return nil
    }

    public func setEnabled(_ enabled: Bool, for action: HotkeyAction) {
        guard enabled == disabled.contains(action.id), let id = registrationID(action) else { return }
        if enabled {
            disabled.remove(action.id)
            if !isPaused { registerAll() }
        } else {
            disabled.insert(action.id)
            registrar.unregister(id: id)
            problems[action.id] = nil
        }
    }

    public func reset(_ action: HotkeyAction) -> HotkeyProblem? {
        set(action.defaultCombo, for: action)
    }

    /// Turns shortcuts off while the user records a new one, so pressing the old one doesn't fire it.
    public func pause() {
        isPaused = true
        registrar.setRecording(true)
        for action in actions {
            if let id = registrationID(action) { registrar.unregister(id: id) }
        }
    }

    public func resume() {
        guard isPaused else { return }
        isPaused = false
        registerAll()
        registrar.setRecording(false) // Last, so ⌘Tab isn't handed back and taken again if it was chosen.
    }

    /// Call before the app quits.
    public func releaseSystemKeys() { registrar.releaseSystemKeys() }

    /// Takes over keys for a moment, ahead of the app in front, such as while a pop-up is open.
    /// Always follow with `releaseCaptured`, or other apps can't use those keys.
    public func capture(_ keys: [(KeyCombo, () -> Void)]) {
        releaseCaptured()
        for (offset, key) in keys.enumerated() {
            let id = Self.firstCapturedID + UInt32(offset)
            if registrar.register(key.0, id: id) { captured[id] = key.1 }
        }
    }

    public func releaseCaptured() {
        for id in captured.keys { registrar.unregister(id: id) }
        captured = [:]
    }

    private func validate(_ combo: KeyCombo, for action: HotkeyAction) -> HotkeyProblem? {
        if !combo.isUsableAsGlobalShortcut { return .needsModifier }
        if let other = actions.first(where: { $0.id != action.id && combos[$0.id] == combo }) {
            return .usedByAction(other.title)
        }
        // Defaults are always allowed. macOS reports its 🌐 shortcuts with arrow keys as if they didn't
        // need 🌐, so some defaults look taken when they aren't.
        if combo == action.defaultCombo { return nil }
        if combo.isAppSwitcher {
            return action.replacesAppSwitcher && registrar.canReplaceAppSwitcher ? nil : .usedBySystem
        }
        if combo.isWindowCycler, action.replacesAppSwitcher { return nil }
        return registrar.systemShortcuts().contains(combo) ? .usedBySystem : nil
    }

    private func registerAll() {
        for action in actions {
            guard !disabled.contains(action.id), let combo = combos[action.id],
                  let id = registrationID(action) else { continue }
            problems[action.id] = registrar.register(combo, id: id) ? nil : .rejected
        }
    }

    private func pressed(_ id: UInt32) {
        if let action = captured[id] { return action() }
        guard !isPaused, id > 0, Int(id) <= actions.count else { return }
        perform(actions[Int(id) - 1].id)
    }

    private func registrationID(_ action: HotkeyAction) -> UInt32? {
        actions.firstIndex { $0.id == action.id }.map { UInt32($0 + 1) }
    }

    /// Wrapping the shortcut lets us tell "cleared by the user" from "never changed".
    private struct SavedChoice: Codable { let combo: KeyCombo? }

    private func save() {
        // Start from what's stored, so shortcuts this version doesn't know about survive.
        var saved = Self.load(from: defaults)
        for action in actions {
            let combo = combos[action.id]
            saved[action.id] = combo == action.defaultCombo ? nil : SavedChoice(combo: combo)
        }
        if let data = try? JSONEncoder().encode(saved) { defaults.set(data, forKey: Self.storageKey) }
    }

    private static func load(from defaults: UserDefaults) -> [String: SavedChoice] {
        guard let data = defaults.data(forKey: storageKey) else { return [:] }
        return (try? JSONDecoder().decode([String: SavedChoice].self, from: data)) ?? [:]
    }
}
