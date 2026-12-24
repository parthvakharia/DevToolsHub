import AppKit
import Carbon.HIToolbox
import Core
import Observation
import SwiftUI
import Windows

/// What the pop-up is showing.
@MainActor
@Observable
final class SwitcherState {
    private var all: [WindowEntry]
    private(set) var windows: [WindowEntry]
    var selection: SwitcherSelection
    var layout: SwitcherLayout
    var isSearching = false
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            windows = WindowSearch.filter(all, query: query)
            selection = SwitcherSelection(count: windows.count)
        }
    }

    init(_ list: (windows: [WindowEntry], start: Int), layout: SwitcherLayout) {
        all = list.windows
        windows = list.windows
        self.layout = layout
        selection = SwitcherSelection(count: list.windows.count, start: list.start)
    }

    var selected: WindowEntry? {
        windows.indices.contains(selection.index) ? windows[selection.index] : nil
    }

    /// Keeps the order and the selected window, so nothing jumps around.
    func update(_ new: [WindowEntry]) {
        let selected = selected?.id
        all = WindowFilter.keepOrder(of: all, in: new)
        windows = WindowSearch.filter(all, query: query)
        selection.resize(to: windows.count)
        if let index = windows.firstIndex(where: { $0.id == selected }) { selection.select(index) }
    }
}

/// Runs the switcher: hold ⌥, press Tab to move along, let go to switch.
///
/// While the keys are held, the pop-up doesn't take the keyboard from the app in front. Its keys are
/// captured as shortcuts, and letting go of ⌥ is noticed by checking the keyboard, which needs no extra
/// permission. For searching, or staying open after letting go, it does take the keyboard.
@MainActor
final class SwitcherPanelController: NSObject, NSWindowDelegate {
    private enum Mode {
        /// The shortcut's keys are down.
        case holding
        /// Searching, with the shortcut's keys still down.
        case holdingToSearch
        /// The keys were let go, and the pop-up has the keyboard.
        case open
    }

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    /// Lets a click choose a window even though the pop-up isn't active.
    private final class ClickThroughView<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    /// A quick press switches without showing the pop-up, so it doesn't flash.
    private static let delayBeforeShowing: TimeInterval = 0.12

    private static let commandKeys: [(character: String, command: WindowCommand)] = [
        ("w", .close), ("m", .minimize), ("f", .fullScreen), ("h", .hide), ("q", .quit),
    ]

    private let controller: SwitcherController
    private let hotkeys: HotkeyCenter
    private let onMissingPermission: () -> Void
    private var state: SwitcherState?
    private var scope = SwitcherScope.all
    private var combo = KeyCombo(keyCode: kVK_Tab, modifiers: optionKey)
    private var mode = Mode.holding
    private var panel: Panel?
    private var timer: Timer?
    private var clickMonitor: Any?
    private var keyMonitor: Any?
    private var openedAt = Date.distantPast
    private var screen: NSScreen?
    /// The letters and digits on this keyboard.
    private var characterKeys: [(character: String, code: Int)] = []
    /// A key that's down. macOS doesn't repeat shortcuts by itself.
    private var repeating: (code: CGKeyCode, next: Date, action: () -> Void)?
    /// Where the pointer was when the keyboard was last used. Until it moves, what's under it doesn't count.
    private var restingPointer = NSPoint.zero
    private var lastCommandAt = Date.distantPast

    init(controller: SwitcherController, hotkeys: HotkeyCenter, onMissingPermission: @escaping () -> Void) {
        self.controller = controller
        self.hotkeys = hotkeys
        self.onMissingPermission = onMissingPermission
    }

    /// A shortcut was pressed: opens the switcher, or moves along if it's already open.
    func advance(_ newScope: SwitcherScope) {
        guard let combo = hotkeys.combos[newScope.hotkey.id] else { return }
        if state == nil {
            open(newScope, combo)
        } else if newScope == scope {
            step(1)
        } else {
            change(to: newScope, combo)
        }
        if state != nil, mode != .open { startRepeating(Int(combo.keyCode)) { [weak self] in self?.step(1, wraps: false) } }
    }

    func cancel() { close() }

    private func open(_ newScope: SwitcherScope, _ newCombo: KeyCombo) {
        guard PermissionCenter.systemStatus(.accessibility) else { return onMissingPermission() }
        screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let list = controller.loadWindows(newScope, on: screen)
        guard !list.windows.isEmpty else { return NSSound.beep() }

        scope = newScope
        combo = newCombo
        state = SwitcherState(list, layout: layout(for: list.windows.count))
        openedAt = Date()
        restingPointer = NSEvent.mouseLocation
        characterKeys = (0..<50).compactMap { code in
            let name = KeyCombo(keyCode: code, modifiers: 0).displayString.lowercased()
            return name.count == 1 && name.first!.isASCII && (name.first!.isLetter || name.first!.isNumber) ? (name, code) : nil
        }

        // A shortcut such as F13 has nothing to hold, so it stays open until you choose.
        guard !combo.heldFlags.isEmpty else {
            show()
            return takeKeyboard(searches: controller.release == .search)
        }
        mode = .holding
        captureKeys()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkKeys() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Another of the switcher's shortcuts was pressed while it's open.
    private func change(to newScope: SwitcherScope, _ newCombo: KeyCombo) {
        let list = controller.loadWindows(newScope, on: screen)
        guard !list.windows.isEmpty else { return NSSound.beep() }
        scope = newScope
        combo = newCombo
        let isSearching = state?.isSearching == true, query = state?.query ?? ""
        let new = SwitcherState(list, layout: layout(for: list.windows.count))
        new.isSearching = isSearching
        new.query = query
        state = new
        captureKeys()
        guard let panel else { return }
        panel.contentView = makeContent(new)
        place(panel)
        updatePreviews()
        announce()
    }

    // MARK: Keys

    private func checkKeys() {
        guard NSEvent.modifierFlags.isSuperset(of: combo.heldFlags) else {
            repeating = nil
            switch (mode, controller.release) {
            case (.holding, .switchWindow): choose()
            case (.holding, let release): takeKeyboard(searches: release == .search)
            default: takeKeyboard(searches: true)
            }
            return
        }
        if panel == nil, Date().timeIntervalSince(openedAt) >= Self.delayBeforeShowing { show() }
        if let current = repeating {
            if !CGEventSource.keyState(.combinedSessionState, key: current.code) {
                repeating = nil
            } else if Date() >= current.next {
                repeating?.next = Date(timeIntervalSinceNow: NSEvent.keyRepeatInterval)
                current.action()
            }
        }
    }

    private func startRepeating(_ code: Int, _ action: @escaping () -> Void) {
        repeating = (CGKeyCode(code), Date(timeIntervalSinceNow: NSEvent.keyRepeatDelay), action)
    }

    private func captureKeys() {
        let held = Int(combo.modifiers) & ~shiftKey
        func key(_ code: Int, _ modifiers: Int = held, _ action: @escaping () -> Void) -> (KeyCombo, () -> Void) {
            (KeyCombo(keyCode: code, modifiers: modifiers), action)
        }
        /// Moves now, and again while the key is down.
        func moving(_ code: Int, _ modifiers: Int = held, _ action: @escaping (_ wraps: Bool) -> Void) -> (KeyCombo, () -> Void) {
            key(code, modifiers) { [weak self] in
                action(true)
                if self?.mode != .open { self?.startRepeating(code) { action(false) } }
            }
        }
        var keys = [
            moving(Int(combo.keyCode), Int(combo.modifiers) ^ shiftKey) { [weak self] in self?.step(-1, wraps: $0) },
        ]
        if mode == .open {
            // The app in front would get these first, and might close or quit.
            for (character, command) in Self.commandKeys {
                if let code = code(for: character) { keys.append(key(code, cmdKey) { [weak self] in self?.perform(command) }) }
            }
            return hotkeys.capture(keys)
        }
        keys += [
            moving(kVK_RightArrow) { [weak self] in self?.step(1, wraps: $0) },
            moving(kVK_LeftArrow) { [weak self] in self?.step(-1, wraps: $0) },
            moving(kVK_DownArrow) { [weak self] _ in self?.moveRow(1) },
            moving(kVK_UpArrow) { [weak self] _ in self?.moveRow(-1) },
            key(kVK_Return) { [weak self] in self?.choose() },
            key(kVK_Escape) { [weak self] in self?.close() },
        ]
        if mode == .holding {
            for (character, command) in Self.commandKeys {
                if let code = code(for: character) { keys.append(key(code) { [weak self] in self?.perform(command) }) }
            }
            if let code = code(for: "s") { keys.append(key(code) { [weak self] in self?.startSearch() }) }
        } else {
            // ⌥ would turn letters into symbols, and ⌘ would run the other app's commands.
            keys += characterKeys.map { item in key(item.code) { [weak self] in self?.type(item.character) } }
            keys.append(key(kVK_Space) { [weak self] in self?.type(" ") })
            keys.append(key(kVK_Delete) { [weak self] in _ = self?.state?.query.popLast() })
        }
        hotkeys.capture(keys)
    }

    private func code(for character: String) -> Int? { characterKeys.first { $0.character == character }?.code }

    private func type(_ text: String) {
        state?.query += text
        announce()
    }

    private func startSearch() {
        guard let state, !state.isSearching else { return }
        if mode == .open { return takeKeyboard(searches: true) }
        state.isSearching = true
        mode = .holdingToSearch
        repeating = nil
        captureKeys()
        if let panel { place(panel) } else { show() }
    }

    /// Stays open with nothing held, and gets what's typed.
    private func takeKeyboard(searches: Bool) {
        guard let state else { return }
        timer?.invalidate()
        timer = nil
        mode = .open
        if searches { state.isSearching = true }
        if panel == nil { show() }
        guard let panel else { return }
        place(panel)
        panel.delegate = self
        panel.makeKeyAndOrderFront(nil)
        captureKeys()
        DispatchQueue.main.async { [weak panel] in
            // Getting the keyboard can select what's already typed, and the next letter would replace it.
            guard let editor = panel?.firstResponder as? NSTextView else { return }
            editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        }
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            return handle(event) ? nil : event
        }
    }

    /// Returns true when the key was for us and not for the search box.
    private func handle(_ event: NSEvent) -> Bool {
        guard let state else { return false }
        // Let people finish typing in Japanese, Chinese and similar input methods.
        if (panel?.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch (Int(event.keyCode), flags) {
        case (kVK_Escape, _): close()
        case (kVK_Return, []), (kVK_ANSI_KeypadEnter, []): choose()
        case (kVK_Tab, []), (kVK_RightArrow, []): step(1, wraps: !event.isARepeat)
        case (kVK_Tab, .shift), (kVK_LeftArrow, []): step(-1, wraps: !event.isARepeat)
        case (kVK_DownArrow, []): moveRow(1)
        case (kVK_UpArrow, []): moveRow(-1)
        default:
            if state.isSearching { return false }
            if flags.isEmpty {
                let character = event.charactersIgnoringModifiers?.lowercased()
                if character == "s" {
                    startSearch()
                } else if let command = Self.commandKeys.first(where: { $0.character == character })?.command, !event.isARepeat {
                    perform(command)
                }
            }
        }
        return true
    }

    func windowDidResignKey(_ notification: Notification) {
        // Hiding or quitting an app can make macOS activate another one, which takes the keyboard.
        guard Date().timeIntervalSince(lastCommandAt) < 1.5 else { return close() }
        DispatchQueue.main.async { [weak self] in self?.panel?.makeKey() }
    }

    // MARK: Showing

    private func show() {
        guard let state else { return }
        let panel = Panel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.animationBehavior = .none
        panel.contentView = makeContent(state)
        self.panel = panel
        place(panel)
        panel.orderFrontRegardless()
        announce()
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        updatePreviews()
    }

    private func makeContent(_ state: SwitcherState) -> NSView {
        ClickThroughView(rootView: SwitcherPanelView(
            state: state, style: style, previews: style == .previews ? controller.previews : nil,
            hover: controller.selectsOnHover ? { [weak self] in self?.hover($0) } : nil,
            choose: { [weak self] index in
                self?.state?.selection.select(index)
                self?.choose()
            }))
    }

    /// Without the permission for previews, there are only icons to show.
    private var style: SwitcherStyle {
        controller.style == .previews && !PermissionCenter.systemStatus(.screenRecording) ? .icons : controller.style
    }

    private func updatePreviews() {
        guard let state, style == .previews else { return }
        controller.previews.update(
            state.windows.map(\.id), maxPixels: state.layout.tile.width * (screen?.backingScaleFactor ?? 2))
    }

    private func layout(for count: Int) -> SwitcherLayout {
        let area = screen?.visibleFrame.size ?? CGSize(width: 1200, height: 800)
        return SwitcherLayout(
            count: count, style: style, size: controller.size,
            available: CGSize(width: area.width * 0.9, height: area.height * 0.85 - SwitcherPanelView.searchHeight))
    }

    private func place(_ panel: NSPanel) {
        guard let state, let area = screen?.visibleFrame else { return }
        let size = SwitcherPanelView.size(state)
        panel.setFrame(
            NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height),
            display: true)
    }

    // MARK: Moving

    private func step(_ amount: Int, wraps: Bool = true) { move { $0.step(amount, wraps: wraps) } }

    private func moveRow(_ rows: Int) {
        guard let columns = state?.layout.columns else { return }
        move { $0.stepRow(rows, columns: columns) }
    }

    private func move(_ change: (inout SwitcherSelection) -> Void) {
        guard let state else { return }
        restingPointer = NSEvent.mouseLocation
        change(&state.selection)
        announce()
    }

    private func hover(_ index: Int) {
        let pointer = NSEvent.mouseLocation
        guard let state, index != state.selection.index,
              hypot(pointer.x - restingPointer.x, pointer.y - restingPointer.y) > 3 else { return }
        state.selection.select(index)
    }

    /// For VoiceOver, which doesn't follow a window that isn't active.
    private func announce() {
        guard let panel, let state else { return }
        let text = state.selected.map { "\($0.title), \($0.appName)" } ?? "No matching windows"
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    // MARK: Choosing

    private func choose() {
        guard let state else { return }
        guard let window = state.selected else {
            // Nothing matches the search. Keep it open so the search can be changed.
            return NSSound.beep()
        }
        close()
        controller.focus(window)
    }

    private func perform(_ command: WindowCommand) {
        guard let state, let window = state.selected else { return NSSound.beep() }
        lastCommandAt = Date()
        guard controller.perform(command, on: window) else { return NSSound.beep() }
        Task { [weak self] in
            // Looks again instead of assuming it worked, since the app may be slow or ask about unsaved changes.
            for delay in [250, 500, 1000] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard let self, self.state === state else { return }
                refresh()
            }
        }
    }

    private func refresh() {
        guard let state else { return }
        let windows = controller.loadWindows(scope, on: screen).windows
        guard !windows.isEmpty else { return close() }
        let before = state.windows.map(\.id)
        state.update(windows)
        guard state.windows.map(\.id) != before else { return }
        if state.query.isEmpty { state.layout = layout(for: windows.count) }
        if let panel { place(panel) }
        announce()
    }

    private func close() {
        timer?.invalidate()
        timer = nil
        repeating = nil
        for monitor in [clickMonitor, keyMonitor].compactMap(\.self) { NSEvent.removeMonitor(monitor) }
        clickMonitor = nil
        keyMonitor = nil
        if state != nil { hotkeys.releaseCaptured() }
        state = nil
        controller.previews.stop()
        guard let panel else { return }
        self.panel = nil // First, because closing also calls windowDidResignKey.
        panel.delegate = nil
        panel.close()
    }
}

private extension KeyCombo {
    /// The keys to keep holding. Shift isn't one, because it reverses direction.
    var heldFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        return flags
    }
}
