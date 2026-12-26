import AppKit
import Carbon.HIToolbox

/// A keyboard shortcut: one key plus modifiers, stored in the format macOS hotkeys use.
public struct KeyCombo: Codable, Hashable, Sendable {
    public let keyCode: UInt32
    public let modifiers: UInt32

    static let relevantModifiers = UInt32(cmdKey | optionKey | controlKey | shiftKey)

    public init(keyCode: Int, modifiers: Int) {
        self.keyCode = UInt32(keyCode)
        self.modifiers = UInt32(modifiers) & Self.relevantModifiers
    }

    public init(keyCode: UInt16, flags: NSEvent.ModifierFlags) {
        var carbon = 0
        if flags.contains(.command) { carbon |= cmdKey }
        if flags.contains(.option) { carbon |= optionKey }
        if flags.contains(.control) { carbon |= controlKey }
        if flags.contains(.shift) { carbon |= shiftKey }
        self.init(keyCode: Int(keyCode), modifiers: carbon)
    }

    /// Plain or Shift-only keys would hijack normal typing, so only function keys may go without ⌘, ⌥ or ⌃.
    public var isUsableAsGlobalShortcut: Bool {
        modifiers & UInt32(cmdKey | optionKey | controlKey) != 0
            || Self.functionKeys[Int(keyCode)] != nil
    }

    /// ⌘Tab or ⇧⌘Tab. macOS keeps these for its own app switcher, but doesn't include them in its list of shortcuts.
    var isAppSwitcher: Bool {
        keyCode == UInt32(kVK_Tab) && modifiers & ~UInt32(shiftKey) == UInt32(cmdKey)
    }

    /// ⌘` or ⇧⌘`. macOS lists it as its own, but leaves it to the app in front, so a global shortcut comes first.
    var isWindowCycler: Bool {
        keyCode == UInt32(kVK_ANSI_Grave) && modifiers & ~UInt32(shiftKey) == UInt32(cmdKey)
    }

    /// For example "⌃⌥⌘D".
    public var displayString: String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + keyName
    }

    private var keyName: String {
        let code = Int(keyCode)
        return Self.functionKeys[code] ?? Self.specialKeys[code]
            ?? Self.characterForKey(UInt16(keyCode)) ?? "Key \(keyCode)"
    }

    private static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5",
        kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10",
        kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15",
        kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    private static let specialKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
        kVK_ForwardDelete: "⌦", kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→",
        kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘",
        kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_ANSI_KeypadEnter: "⌤",
    ]

    /// Finds the key that types a letter, since V isn't in the same place on every keyboard layout.
    public static func keyCode(for character: String) -> UInt16? {
        (0..<128).first { characterForKey($0) == character.uppercased() }
    }

    /// Asks the current keyboard layout, so the label matches what is printed on the user's keys.
    private static func characterForKey(_ code: UInt16) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes -> OSStatus in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else {
                return OSStatus(paramErr)
            }
            return UCKeyTranslate(
                layout, code, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys,
                characters.count, &length, &characters)
        }
        guard status == noErr, length > 0 else { return nil }
        let name = String(utf16CodeUnits: characters, count: length)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return name.isEmpty ? nil : name.uppercased()
    }
}
