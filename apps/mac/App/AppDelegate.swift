import AppKit
import Awake
import Core
import DevTools
import Links
import Spaces
import SwiftUI
import Windows

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let model = AppModel()
    private lazy var clipboardPanel = ClipboardPanelController(
        controller: model.clipboard, hotkeys: model.hotkeys)
    private lazy var switcherPanel = SwitcherPanelController(
        controller: model.switcher, hotkeys: model.hotkeys,
        onMissingPermission: { [weak self] in
            self?.model.selection = .tool("switcher")
            self?.showMainWindow()
        })
    private lazy var linkPicker = LinkPickerController(links: model.links, hotkeys: model.hotkeys)
    private lazy var palette = CommandPaletteController { [weak self] in
        guard let self else { return [] }
        return model.paletteCommands(paletteActions)
    }
    private var paletteActions: PaletteActions {
        PaletteActions(
            showTool: { [weak self] id in
                self?.model.selection = .tool(id)
                self?.showMainWindow()
            },
            showClipboardHistory: { [weak self] in self?.clipboardPanel.toggle() },
            showSettings: { [weak self] in self?.showSettings() },
            renameSpace: { [weak self] in self?.model.promptToRenameCurrentSpace() })
    }
    private var statusItem: NSStatusItem?
    private var window: NSWindow?
    private let openItem = NSMenuItem(
        title: "Open DevTools Hub", action: #selector(showMainWindow), keyEquivalent: "")

    private let clipboardItem = NSMenuItem(
        title: "Clipboard History", action: #selector(showClipboardHistory), keyEquivalent: "")

    private let paletteItem = NSMenuItem(title: "Command Palette", action: #selector(showPalette), keyEquivalent: "")

    /// Offers to open what is on the clipboard in the right tool. Hidden when it is ordinary text.
    private let smartClipboardItem = NSMenuItem(title: "", action: #selector(openClipboardInTool), keyEquivalent: "")
    private let smartClipboardSeparator = NSMenuItem.separator()
    private var clipboardDetection: ClipboardDetection?

    @objc private func showPalette() { palette.toggle() }

    @objc private func openClipboardInTool() {
        guard let clipboardDetection else { return }
        model.open(clipboardDetection)
        showMainWindow()
    }

    private let arrangeItem = NSMenuItem(title: "Arrange Window", action: nil, keyEquivalent: "")

    private let awakeItem = NSMenuItem(title: "Keep Awake", action: nil, keyEquivalent: "")

    @objc private func showClipboardHistory() { clipboardPanel.toggle() }

    /// Registered before launch finishes, so a link that starts the app isn't missed.
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleGetURL(_:withReply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
        model.links.presentPicker = { [weak self] url, context in self?.linkPicker.show(url, context: context) }
    }

    /// A link clicked in another app, sent to us because we're the default browser.
    @objc private func handleGetURL(_ event: NSAppleEventDescriptor, withReply reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: text) else { return }
        let pid = event.attributeDescriptor(forKeyword: keySenderPIDAttr)?.int32Value ?? 0
        let source = pid > 0 ? NSRunningApplication(processIdentifier: pid) : nil
        model.links.handle(url, source: source, modifiers: Self.heldModifiers())
    }

    /// HTML files opened with us, for example from Finder.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            model.links.handle(url, source: NSWorkspace.shared.frontmostApplication, modifiers: Self.heldModifiers())
        }
    }

    private static func heldModifiers() -> LinkModifiers {
        let flags = NSEvent.modifierFlags
        var modifiers: LinkModifiers = []
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.control) { modifiers.insert(.control) }
        return modifiers
    }

    @objc private func arrangeWindow(_ item: NSMenuItem) {
        if let action = item.representedObject as? WindowAction { model.windowManagement.perform(action) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.onHotkey = { [weak self] id in
            // Both pop-ups capture keys, so only one can be open.
            if let scope = SwitcherScope(hotkeyID: id) {
                self?.clipboardPanel.close()
                self?.palette.close()
                self?.switcherPanel.advance(scope)
                return
            }
            self?.switcherPanel.cancel()
            if id != AppModel.commandPalette.id { self?.palette.close() }
            switch id {
            case AppModel.openHub.id: self?.toggleMainWindow()
            case AppModel.commandPalette.id:
                self?.clipboardPanel.close()
                self?.palette.toggle()
            case AppModel.clipboardHistory.id: self?.clipboardPanel.toggle()
            case AppModel.keepAwake.id: self?.model.keepAwake.toggle()
            default:
                if let action = WindowAction(hotkeyID: id) { self?.model.windowManagement.perform(action) }
            }
        }
        model.windowManagement.onMissingPermission = { [weak self] in
            self?.model.selection = .tool("windows")
            self?.showMainWindow()
        }
        addStatusItem()
        model.keepAwake.onChange = { [weak self] in self?.updateStatusIcon() }
        watchSpaces()
        model.onStaysInDockChange = { [weak self] in self?.updateDockPresence() }
        updateDockPresence()

        // First launch: show the window, since a lone menu bar icon is easy to miss.
        if !UserDefaults.standard.bool(forKey: "hasLaunched") {
            UserDefaults.standard.set(true, forKey: "hasLaunched")
            showMainWindow()
        }
        if let permission = model.permissions.takeRequestAfterReset() {
            model.selection = .permissions
            showMainWindow()
            model.permissions.request(permission)
            return
        }
        let missing = model.permissions.launchReminder(needed: model.neededPermissions)
        if !missing.isEmpty { showPermissionReminder(missing) }
    }

    /// Called only at launch, so it appears at most once each time the app is opened.
    private func showPermissionReminder(_ missing: [Permission]) {
        showMainWindow()
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "DevTools Hub needs a permission for features you’ve turned on"
        alert.informativeText = missing
            .map { "\($0.title): \($0.reason)" }
            .joined(separator: "\n\n")
        alert.addButton(withTitle: "Review Permissions")
        alert.addButton(withTitle: "Not Now").keyEquivalent = "\u{1b}" // Esc
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don’t remind me again"
        alert.beginSheetModal(for: window) { [model] response in
            if alert.suppressionButton?.state == .on { model.permissions.remindsAtLaunch = false }
            if response == .alertFirstButtonReturn { model.selection = .permissions }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.permissions.refresh()
    }

    /// Opening the app again from Finder or Spotlight shows the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showMainWindow()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.clipboard.history.finishWriting()
        model.hotkeys.releaseSystemKeys()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc func showSettings() {
        model.selection = .general
        showMainWindow()
    }

    func showAbout() {
        model.selection = .about
        showMainWindow()
    }

    @objc private func showMainWindow() {
        let window = window ?? makeWindow()
        self.window = window
        updateDockPresence(isWindowOpen: true)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func toggleMainWindow() {
        if let window, window.isVisible, window.isKeyWindow {
            window.performClose(nil)
        } else {
            showMainWindow()
        }
    }

    func windowWillClose(_ notification: Notification) {
        updateDockPresence(isWindowOpen: false)
    }

    /// The app is in the Dock and ⌘Tab while its window is open, or always if the user chose that.
    private func updateDockPresence(isWindowOpen: Bool? = nil) {
        let isOpen = isWindowOpen ?? (window.map { $0.isVisible || $0.isMiniaturized } ?? false)
        let policy: NSApplication.ActivationPolicy = isOpen || model.staysInDock ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "DevTools Hub"
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: MainView(model: model))
        window.setContentSize(NSSize(width: 920, height: 600))
        window.contentMinSize = NSSize(width: 680, height: 420)
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("MainWindow")
        return window
    }

    private func addStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = MenuBarIcon.make()
        let menu = NSMenu()
        menu.delegate = self
        smartClipboardItem.target = self
        menu.addItem(smartClipboardItem)
        menu.addItem(smartClipboardSeparator)
        openItem.target = self
        menu.addItem(openItem)
        paletteItem.target = self
        menu.addItem(paletteItem)
        clipboardItem.target = self
        menu.addItem(clipboardItem)
        arrangeItem.submenu = makeArrangeMenu()
        menu.addItem(arrangeItem)
        awakeItem.submenu = NSMenu()
        menu.addItem(awakeItem)
        let settings = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: "")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(
            title: "Quit DevTools Hub", action: #selector(NSApplication.terminate), keyEquivalent: ""))
        item.menu = menu
        statusItem = item
    }

    /// The icon gets a dot while Keep Awake is on, and the Space's name beside it if you chose that.
    private func updateStatusIcon() {
        guard let item = statusItem, let button = item.button else { return }
        button.image = MenuBarIcon.make(awake: model.keepAwake.isOn)
        let spaces = model.spaces
        if spaces.showsInMenuBar, let space = spaces.current {
            let name = spaces.name(for: space)
            button.title = name.count > 24 ? String(name.prefix(23)) + "…" : name
            button.imagePosition = .imageLeading
            item.length = NSStatusItem.variableLength
        } else {
            button.title = ""
            button.imagePosition = .imageOnly
            item.length = NSStatusItem.squareLength
        }
    }

    /// macOS says when you switch Spaces, but not which one, so this reads the list each time.
    private func watchSpaces() {
        let spaces = model.spaces
        spaces.onChange = { [weak self] in self?.updateStatusIcon() }
        spaces.onArrive = { [weak self] space in
            guard let self, spaces.showsOverlay else { return }
            Task { @MainActor [weak self] in
                // A full-screen app comes to the front a moment after the switch; wait for it, to show its name.
                if space.isFullScreen, spaces.customName(for: space).isEmpty {
                    try? await Task.sleep(for: .milliseconds(300))
                    if let app = NSWorkspace.shared.frontmostApplication?.localizedName { spaces.noteApp(app, for: space) }
                }
                guard let self, spaces.current?.uuid == space.uuid else { return } // Already moved on.
                model.spaceOverlay.show(spaces.name(for: space), color: spaces.color(for: space), on: space.displayID,
                                        position: spaces.position, size: spaces.size, duration: spaces.duration)
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                // The permission may have been allowed since the last switch, which macOS doesn't announce.
                self?.model.missionControlNames.update()
                // The list is sometimes a moment behind the notification, so look again a few times.
                guard spaces.refresh() == nil else { return }
                Task { @MainActor in
                    for delay in [100, 250, 500] {
                        try? await Task.sleep(for: .milliseconds(delay))
                        if spaces.refresh() != nil { return }
                    }
                }
            }
        }
        // Names a full-screen Space after its app, once that app is in front.
        workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let name = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.localizedName
            MainActor.assumeIsolated {
                if let name, let space = spaces.current, space.isFullScreen { spaces.noteApp(name, for: space) }
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { _ = spaces.refresh(announces: false) }
        }
        model.missionControlNames.update()
        updateStatusIcon()
    }

    /// Rebuilt each time the menu opens, so the time left is current.
    private func updateAwakeMenu() {
        guard let menu = awakeItem.submenu else { return }
        menu.removeAllItems()
        let awake = model.keepAwake
        awakeItem.state = awake.isOn ? .on : .off
        if let session = awake.session {
            let status: String
            if let remaining = awake.remaining, session.end != nil {
                let minutes = Int((remaining / 60).rounded(.up))
                status = "On · \(minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min") left"
            } else if case .whileRunning(_, let name) = session.limit {
                status = "On while \(name) is open"
            } else {
                status = "On until you turn it off"
            }
            menu.addItem(NSMenuItem(title: status, action: nil, keyEquivalent: ""))
            let off = NSMenuItem(title: "Turn Off", action: #selector(stopAwake), keyEquivalent: "")
            off.target = self
            menu.addItem(off)
            if session.end != nil {
                let more = NSMenuItem(title: "Add 15 Minutes", action: #selector(extendAwake), keyEquivalent: "")
                more.target = self
                menu.addItem(more)
            }
            menu.addItem(.separator())
        }
        for limit in AwakeLimit.presets {
            let title = limit == .indefinitely ? "Indefinitely" : "For \(limit.title)"
            let item = NSMenuItem(title: title, action: #selector(startAwake), keyEquivalent: "")
            item.target = self
            item.representedObject = limit.presetKey
            item.state = awake.session?.limit == limit ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let more = NSMenuItem(title: "More Options…", action: #selector(showKeepAwake), keyEquivalent: "")
        more.target = self
        menu.addItem(more)
        let combo = model.hotkeys.combos[AppModel.keepAwake.id]
        awakeItem.badge = combo.map { NSMenuItemBadge(string: $0.displayString) }
    }

    @objc private func startAwake(_ item: NSMenuItem) {
        if let key = item.representedObject as? String { model.keepAwake.start(AwakeLimit(presetKey: key)) }
    }

    @objc private func stopAwake() { model.keepAwake.stop() }

    @objc private func extendAwake() { model.keepAwake.extend(minutes: 15) }

    @objc private func showKeepAwake() {
        model.selection = .tool("awake")
        showMainWindow()
    }

    /// Reads the clipboard only now, when you open the menu.
    private func updateSmartClipboardItem() {
        let detection = AppModel.clipboardDetections().first
        clipboardDetection = detection
        smartClipboardItem.isHidden = detection == nil
        smartClipboardSeparator.isHidden = detection == nil
        guard let detection, let tool = Tool.all.first(where: { $0.id == detection.toolID }) else { return }
        smartClipboardItem.title = "Open Copied \(detection.title) in \(tool.name)"
        smartClipboardItem.subtitle = String(detection.detail.prefix(60))
        smartClipboardItem.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil)
    }

    private func makeArrangeMenu() -> NSMenu {
        let menu = NSMenu()
        for group in WindowAction.Group.allCases {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            for action in WindowAction.allCases where action.group == group {
                let item = NSMenuItem(title: action.title, action: #selector(arrangeWindow), keyEquivalent: "")
                item.target = self
                item.representedObject = action
                menu.addItem(item)
            }
        }
        return menu
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === statusItem?.menu else { return }
        model.spaces.refresh(announces: false)
        updateSmartClipboardItem()
        let paletteCombo = model.hotkeys.combos[AppModel.commandPalette.id]
        paletteItem.badge = paletteCombo.map { NSMenuItemBadge(string: $0.displayString) }
        let combo = model.hotkeys.combos[AppModel.openHub.id]
        openItem.badge = combo.map { NSMenuItemBadge(string: $0.displayString) }
        let clipboardCombo = model.hotkeys.combos[AppModel.clipboardHistory.id]
        clipboardItem.badge = clipboardCombo.map { NSMenuItemBadge(string: $0.displayString) }
        clipboardItem.isHidden = !model.clipboard.isEnabled
        arrangeItem.isHidden = !model.windowManagement.isEnabled
        updateAwakeMenu()
        for item in arrangeItem.submenu?.items ?? [] {
            guard let action = item.representedObject as? WindowAction else { continue }
            let combo = model.hotkeys.combos[action.hotkey.id]
            item.badge = combo.map { NSMenuItemBadge(string: $0.displayString) }
        }
    }
}
