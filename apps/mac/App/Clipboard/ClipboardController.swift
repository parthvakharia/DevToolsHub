import AppKit
import Clipboard
import Core
import Observation

/// Clipboard history's settings and actions, shared by the pop-up and the main window.
@MainActor
@Observable
final class ClipboardController {
    private enum Key {
        static let enabled = "clipboard.enabled"
        static let maxItems = "clipboard.maxItems"
        static let maxDays = "clipboard.maxDays"
        static let excludedApps = "clipboard.excludedApps"
    }
    private static let passwordApps = [
        "com.apple.Passwords", "com.apple.keychainaccess", "com.1password.1password", "com.agilebits.onepassword7",
        "com.bitwarden.desktop", "org.keepassxc.keepassxc", "com.dashlane.dashlanephonefinal", "in.sinew.Enpass-Desktop",
    ]

    let history: ClipboardHistory
    let monitor: ClipboardMonitor
    @ObservationIgnored var onEnabledChange: (Bool) -> Void = { _ in }
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let thumbnails = NSCache<NSUUID, NSImage>()
    @ObservationIgnored private let icons = NSCache<NSString, NSImage>()

    /// Off until the user turns it on, because it saves what they copy.
    var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            defaults.set(isEnabled, forKey: Key.enabled)
            isEnabled ? monitor.start() : monitor.stop()
            onEnabledChange(isEnabled)
        }
    }

    var limits: ClipLimits {
        didSet {
            defaults.set(limits.maxItems, forKey: Key.maxItems)
            defaults.set(limits.maxDays, forKey: Key.maxDays)
            history.limits = limits
        }
    }

    var excludedApps: [String] {
        didSet {
            defaults.set(excludedApps, forKey: Key.excludedApps)
            monitor.excludedApps = Set(excludedApps)
        }
    }

    init() {
        var limits = ClipLimits()
        if let saved = defaults.object(forKey: Key.maxItems) as? Int { limits.maxItems = saved }
        if let saved = defaults.object(forKey: Key.maxDays) as? Int { limits.maxDays = saved }
        let folder = URL.applicationSupportDirectory.appending(path: "DevToolsHub/Clipboard", directoryHint: .isDirectory)
        self.limits = limits
        history = ClipboardHistory(store: DiskClipStore(folder: folder), limits: limits)
        monitor = ClipboardMonitor(history: history)
        isEnabled = defaults.bool(forKey: Key.enabled)
        excludedApps = defaults.stringArray(forKey: Key.excludedApps) ?? Self.passwordApps
        monitor.excludedApps = Set(excludedApps)
        if isEnabled { monitor.start() }
    }

    /// Puts an entry on the clipboard. Returns false if its data is gone.
    @discardableResult
    func copy(_ item: ClipItem, plainText: Bool = false) -> Bool {
        guard let content = history.content(of: item) else {
            history.delete(item)
            return false
        }
        PasteboardReader.write(content, to: .general, plainText: plainText)
        monitor.ignoreCurrentContents()
        history.markUsed(item)
        return true
    }

    /// Presses ⌘V in the app in front. macOS allows this only with the Accessibility permission.
    static func pressPaste() {
        guard PermissionCenter.systemStatus(.accessibility) else { return }
        let key = KeyCombo.keyCode(for: "V") ?? 9
        let source = CGEventSource(stateID: .combinedSessionState)
        for isDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: isDown)
            event?.flags = .maskCommand // Replaces any keys still held from the shortcut.
            event?.post(tap: .cghidEventTap)
        }
    }

    func thumbnail(for item: ClipItem) -> NSImage? {
        guard item.hasThumbnail else { return nil }
        if let cached = thumbnails.object(forKey: item.id as NSUUID) { return cached }
        guard let image = history.thumbnail(of: item).flatMap(NSImage.init(data:)) else { return nil }
        thumbnails.setObject(image, forKey: item.id as NSUUID)
        return image
    }

    /// An icon for the first copied file, based on its name.
    func fileIcon(for item: ClipItem) -> NSImage? {
        guard let path = item.filePaths.first else { return nil }
        // Apps have their own icons, which are easier to recognize.
        if path.hasSuffix(".app") { return NSWorkspace.shared.icon(forFile: path) }
        guard let theme = FileIcons.shared else { return nil }
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: path, isDirectory: &isFolder)
        let name = theme.iconName(for: (path as NSString).lastPathComponent, isFolder: isFolder.boolValue)
        if let cached = icons.object(forKey: name as NSString) { return cached }
        guard let image = theme.svg(named: name).flatMap(NSImage.init(data:)) else { return nil }
        icons.setObject(image, forKey: name as NSString)
        return image
    }

    func openPasteboardSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard")!)
    }

    func chooseExcludedApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(filePath: "/Applications")
        panel.prompt = "Exclude"
        guard panel.runModal() == .OK, let url = panel.url,
              let id = Bundle(url: url)?.bundleIdentifier, !excludedApps.contains(id) else { return }
        excludedApps.append(id)
    }
}
