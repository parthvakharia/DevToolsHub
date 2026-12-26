import AppKit
import Carbon.HIToolbox

/// The part of hotkeys that talks to macOS. A protocol so tests can use a fake.
@MainActor
public protocol HotkeyRegistering: AnyObject {
    var onPress: ((UInt32) -> Void)? { get set }
    /// Returns false when macOS refuses the shortcut.
    func register(_ combo: KeyCombo, id: UInt32) -> Bool
    func unregister(id: UInt32)
    /// Shortcuts macOS itself currently uses (Spotlight, screenshots and so on).
    func systemShortcuts() -> Set<KeyCombo>
    /// Whether ⌘Tab can be taken over from macOS.
    var canReplaceAppSwitcher: Bool { get }
    /// While the user records a shortcut, ⌘Tab has to reach us instead of macOS.
    func setRecording(_ isRecording: Bool)
    /// Gives back anything taken from macOS. Call before the app quits.
    func releaseSystemKeys()
}

/// Uses the Carbon hotkey API, which needs no special permission.
@MainActor
public final class CarbonHotkeyRegistrar: HotkeyRegistering {
    public var onPress: ((UInt32) -> Void)?
    private var references: [UInt32: EventHotKeyRef] = [:]
    private let appSwitcher = SystemAppSwitcher()
    private var appSwitcherIDs: Set<UInt32> = []
    private var isRecording = false
    private var handler: EventHandlerRef?
    private static let signature: OSType = 0x4454_4842 // "DTHB"

    /// Keep one instance for the app's lifetime: macOS holds a pointer to it.
    public init() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                var hotkey = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &hotkey)
                guard status == noErr, let context else { return OSStatus(eventNotHandledErr) }
                let id = hotkey.id
                let address = UInt(bitPattern: context)
                // Carbon delivers these events on the main thread.
                MainActor.assumeIsolated {
                    guard let pointer = UnsafeRawPointer(bitPattern: address) else { return }
                    Unmanaged<CarbonHotkeyRegistrar>.fromOpaque(pointer)
                        .takeUnretainedValue().onPress?(id)
                }
                return noErr
            },
            1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &handler)
        // Another switcher, such as AltTab, turns macOS's ⌘Tab back on when it quits, even if we still use it.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateAppSwitcher() }
        }
    }

    public func register(_ combo: KeyCombo, id: UInt32) -> Bool {
        remove(id)
        defer { updateAppSwitcher() }
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            combo.keyCode, combo.modifiers, EventHotKeyID(signature: Self.signature, id: id),
            GetApplicationEventTarget(), 0, &reference)
        guard status == noErr, let reference else { return false }
        references[id] = reference
        if combo.isAppSwitcher { appSwitcherIDs.insert(id) }
        return true
    }

    public func unregister(id: UInt32) {
        remove(id)
        updateAppSwitcher()
    }

    public var canReplaceAppSwitcher: Bool { appSwitcher.isAvailable }

    public func setRecording(_ isRecording: Bool) {
        self.isRecording = isRecording
        updateAppSwitcher()
    }

    public func releaseSystemKeys() { appSwitcher.giveBack() }

    /// ⌘Tab and ⇧⌘Tab go together, or one would open our switcher and the other macOS's.
    private func updateAppSwitcher() {
        if isRecording || !appSwitcherIDs.isEmpty { appSwitcher.take() } else { appSwitcher.giveBack() }
    }

    private func remove(_ id: UInt32) {
        appSwitcherIDs.remove(id)
        if let reference = references.removeValue(forKey: id) {
            UnregisterEventHotKey(reference)
        }
    }

    public func systemShortcuts() -> Set<KeyCombo> {
        var result: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&result) == noErr,
              let entries = result?.takeRetainedValue() as? [[String: Any]]
        else { return [] }
        return Set(entries.compactMap { entry in
            guard entry[kHISymbolicHotKeyEnabled as String] as? Bool == true,
                  let code = entry[kHISymbolicHotKeyCode as String] as? Int,
                  let modifiers = entry[kHISymbolicHotKeyModifiers as String] as? Int,
                  code >= 0, code < 0xFFFF
            else { return nil }
            return KeyCombo(keyCode: code, modifiers: modifiers)
        })
    }
}
