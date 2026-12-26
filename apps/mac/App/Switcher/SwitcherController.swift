import AppKit
import Carbon.HIToolbox
import Core
import Observation
import Windows

extension SwitcherScope {
    var hotkey: HotkeyAction {
        switch self {
        case .all:
            HotkeyAction(
                id: "windowSwitcher", title: "Switch windows",
                defaultCombo: KeyCombo(keyCode: kVK_Tab, modifiers: optionKey), replacesAppSwitcher: true)
        case .app:
            HotkeyAction(
                id: "windowSwitcher.app", title: "Switch windows of the current app",
                defaultCombo: KeyCombo(keyCode: kVK_ANSI_Grave, modifiers: optionKey), replacesAppSwitcher: true)
        case .desktop:
            HotkeyAction(id: "windowSwitcher.desktop", title: "Switch windows on this desktop", defaultCombo: nil,
                         replacesAppSwitcher: true)
        case .display:
            HotkeyAction(id: "windowSwitcher.display", title: "Switch windows on this display", defaultCombo: nil,
                         replacesAppSwitcher: true)
        }
    }

    static let hotkeys = allCases.map(\.hotkey)

    init?(hotkeyID: String) {
        guard let scope = Self.allCases.first(where: { $0.hotkey.id == hotkeyID }) else { return nil }
        self = scope
    }
}

/// The window switcher's settings, shared by the pop-up and the main window.
@MainActor
@Observable
final class SwitcherController {
    private enum Key {
        static let enabled = "switcher.enabled"
        static let oldShowsPreviews = "switcher.showsPreviews" // Used by 0.2 and 0.3.
        static let style = "switcher.style"
        static let size = "switcher.size"
        static let order = "switcher.order"
        static let release = "switcher.release"
        static let otherDesktops = "switcher.otherDesktops"
        static let otherDisplays = "switcher.otherDisplays"
        static let minimized = "switcher.minimized"
        static let windowless = "switcher.appsWithoutWindows"
        static let onePerApp = "switcher.onePerApp"
        static let hover = "switcher.selectsOnHover"
        static let exceptions = "switcher.exceptions"
    }

    let previews = WindowPreviews()
    @ObservationIgnored let catalog = WindowCatalog(ownWindows: SwitcherController.ownWindows)
    @ObservationIgnored var onEnabledChange: (Bool) -> Void = { _ in }
    /// Says whether the shortcuts should work now. They don't while an exception's app is in front.
    @ObservationIgnored var onActiveChange: (Bool) -> Void = { _ in }
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var pauseCheck: Task<Void, Never>?
    @ObservationIgnored private var isPaused = false

    /// Off until the user turns it on, like everything that takes over a shortcut other apps may use.
    var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            defaults.set(isEnabled, forKey: Key.enabled)
            if isEnabled {
                catalog.start()
            } else {
                catalog.stop()
                previews.clear()
            }
            isPaused = false
            onActiveChange(isEnabled)
            onEnabledChange(isEnabled)
            watchForExceptions()
        }
    }

    var style: SwitcherStyle {
        didSet {
            defaults.set(style.rawValue, forKey: Key.style)
            if style != .previews { previews.clear() } else if isEnabled { catalog.lookSoon() }
        }
    }
    var size: SwitcherSize { didSet { defaults.set(size.rawValue, forKey: Key.size) } }
    var order: SwitcherOrder { didSet { defaults.set(order.rawValue, forKey: Key.order) } }
    var release: SwitcherRelease { didSet { defaults.set(release.rawValue, forKey: Key.release) } }
    var includesOtherDesktops: Bool { didSet { defaults.set(includesOtherDesktops, forKey: Key.otherDesktops) } }
    /// Off lists only the windows on the display the switcher opens on.
    var includesOtherDisplays: Bool { didSet { defaults.set(includesOtherDisplays, forKey: Key.otherDisplays) } }
    /// Covers minimized windows and windows of hidden apps.
    var includesMinimized: Bool { didSet { defaults.set(includesMinimized, forKey: Key.minimized) } }
    var includesAppsWithoutWindows: Bool {
        didSet {
            defaults.set(includesAppsWithoutWindows, forKey: Key.windowless)
            catalog.listsAppsWithoutWindows = includesAppsWithoutWindows
        }
    }
    var onePerApp: Bool { didSet { defaults.set(onePerApp, forKey: Key.onePerApp) } }
    var selectsOnHover: Bool { didSet { defaults.set(selectsOnHover, forKey: Key.hover) } }
    var exceptions: [SwitcherException] {
        didSet {
            guard exceptions != oldValue else { return }
            if let data = try? JSONEncoder().encode(exceptions) { defaults.set(data, forKey: Key.exceptions) }
            watchForExceptions()
        }
    }

    /// Whether the shortcuts should work now.
    var isActive: Bool { isEnabled && !isPaused }

    init() {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [Key.otherDesktops: true, Key.otherDisplays: true, Key.minimized: true])
        func choice<Value: RawRepresentable<String>>(_ key: String, _ standard: Value) -> Value {
            defaults.string(forKey: key).flatMap { Value(rawValue: $0) } ?? standard
        }
        isEnabled = defaults.bool(forKey: Key.enabled)
        let hadPreviewsOff = defaults.object(forKey: Key.oldShowsPreviews) as? Bool == false
        style = choice(Key.style, hadPreviewsOff ? .icons : .previews)
        size = choice(Key.size, .automatic)
        order = choice(Key.order, .recent)
        release = choice(Key.release, .switchWindow)
        includesOtherDesktops = defaults.bool(forKey: Key.otherDesktops)
        includesOtherDisplays = defaults.bool(forKey: Key.otherDisplays)
        includesMinimized = defaults.bool(forKey: Key.minimized)
        includesAppsWithoutWindows = defaults.bool(forKey: Key.windowless)
        onePerApp = defaults.bool(forKey: Key.onePerApp)
        selectsOnHover = defaults.bool(forKey: Key.hover)
        exceptions = defaults.data(forKey: Key.exceptions)
            .flatMap { try? JSONDecoder().decode([SwitcherException].self, from: $0) } ?? Self.remoteDesktops()
        catalog.listsAppsWithoutWindows = includesAppsWithoutWindows
        catalog.onLook = { [weak self] in self?.previews.forget(allExcept: $0) }
        catalog.onChange = { [weak self] windows, current in
            guard let self, isEnabled, style == .previews else { return }
            previews.prepare(current: current, all: windows.compactMap(\.pictureTarget))
        }
        if isEnabled { catalog.start() }
        watchForExceptions()
    }

    func loadWindows(_ scope: SwitcherScope, on screen: NSScreen?) -> (windows: [WindowEntry], start: Int) {
        var filter = WindowFilter()
        filter.scope = scope
        filter.order = order
        filter.includesOtherDesktops = includesOtherDesktops
        filter.includesOtherDisplays = includesOtherDisplays
        filter.includesMinimized = includesMinimized
        filter.onePerApp = onePerApp
        filter.hiddenApps = Set(exceptions.filter(\.isHidden).map(\.bundleID))
        filter.frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        filter.display = number.map(CGDisplayBounds)
        filter.displays = NSScreen.screens.compactMap {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID).map(CGDisplayBounds)
        }
        let result = catalog.load()
        return filter.apply(to: result.windows, current: result.current)
    }

    // MARK: Windows

    func focus(_ entry: WindowEntry) {
        catalog.markUsed(entry.id)
        guard let window = ownWindow(entry) else { return entry.focus() }
        NSApp.unhide(nil)
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Whether the command could be sent.
    func perform(_ command: WindowCommand, on entry: WindowEntry) -> Bool {
        guard let window = ownWindow(entry) else { return entry.perform(command) }
        switch command {
        case .close: window.performClose(nil)
        case .minimize: window.isMiniaturized ? window.deminiaturize(nil) : window.miniaturize(nil)
        case .fullScreen: window.toggleFullScreen(nil)
        case .hide: NSApp.isHidden ? NSApp.unhideWithoutActivation() : NSApp.hide(nil)
        case .quit: return false // It would take the switcher with it.
        }
        return true
    }

    private func ownWindow(_ entry: WindowEntry) -> NSWindow? {
        guard entry.pid == ProcessInfo.processInfo.processIdentifier else { return nil }
        return NSApp.windows.first { $0.windowNumber == Int(entry.id) }
    }

    private static func ownWindows() -> [WindowCatalog.OwnWindow] {
        NSApp.windows
            .filter { $0.canBecomeMain && ($0.isVisible || $0.isMiniaturized) && $0.windowNumber > 0 }
            .map { .init(id: CGWindowID($0.windowNumber), title: $0.title, isMinimized: $0.isMiniaturized) }
    }

    // MARK: Exceptions

    /// To begin with, full-screen remote desktops and virtual machines on this Mac get the shortcuts themselves,
    /// so ⌥Tab or ⌘Tab reaches the other computer.
    private static func remoteDesktops() -> [SwitcherException] {
        [
            "com.apple.ScreenSharing", "com.microsoft.rdc.macos", "com.teamviewer.TeamViewer", "com.parallels.desktop.console",
            "com.vmware.fusion", "com.utmapp.UTM", "org.virtualbox.app.VirtualBoxVM", "com.citrix.receiver.icaviewer.mac",
        ].compactMap { id in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            return SwitcherException(bundleID: id, name: name, isHidden: false, pause: .fullScreen)
        }
    }

    /// Only watches if an exception needs it.
    private func watchForExceptions() {
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach(center.removeObserver)
        observers = []
        if isEnabled, exceptions.contains(where: { $0.pause != .never }) {
            // Going in or out of full screen also changes the desktop.
            let names = [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification]
            observers = names.map { name in
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.checkPause() }
                }
            }
        }
        checkPause()
    }

    private func checkPause() {
        pauseCheck?.cancel()
        let app = NSWorkspace.shared.frontmostApplication
        let exception = exceptions.first { $0.bundleID == app?.bundleIdentifier }
        guard isEnabled, let app, let exception, exception.pause == .fullScreen else {
            return setPaused(isEnabled && exception?.pause == .always)
        }
        let pid = app.processIdentifier
        pauseCheck = Task { [weak self] in
            // Twice, since the app may still be changing to or from full screen.
            for delay in [0, 1000] {
                try? await Task.sleep(for: .milliseconds(delay))
                let isFullScreen = await Task.detached { AXWindow.isFullScreen(pid: pid) }.value
                guard !Task.isCancelled else { return }
                self?.setPaused(isFullScreen)
            }
        }
    }

    private func setPaused(_ new: Bool) {
        guard new != isPaused else { return }
        isPaused = new
        onActiveChange(isActive)
    }
}
