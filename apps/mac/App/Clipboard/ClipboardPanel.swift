import AppKit
import Carbon.HIToolbox
import Clipboard
import Core
import SwiftUI

/// The pop-up that appears over other apps. It takes typing without becoming the active app, so the
/// app you were using stays in front and receives the paste.
@MainActor
final class ClipboardPanelController: NSObject, NSWindowDelegate {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    private let controller: ClipboardController
    private let hotkeys: HotkeyCenter
    private var panel: Panel?
    private var state: ClipSelection?
    private var keyMonitor: Any?

    init(controller: ClipboardController, hotkeys: HotkeyCenter) {
        self.controller = controller
        self.hotkeys = hotkeys
    }

    func toggle() { panel == nil ? show() : close() }

    private func show() {
        let state = ClipSelection(history: controller.history)
        let size = NSSize(width: 520, height: 440)
        let panel = Panel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = "Clipboard History"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.animationBehavior = .utilityWindow
        panel.delegate = self
        let content = NSHostingView(rootView: ClipboardPanelView(
            state: state, controller: controller,
            canPaste: PermissionCenter.systemStatus(.accessibility),
            choose: { [weak self] in self?.choose($0, plainText: false) }))
        content.safeAreaRegions = [] // Otherwise it adds room for the hidden title bar.
        panel.contentView = content
        panel.setContentSize(size)
        // The screen with the pointer, a little above the middle.
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(
                x: area.midX - size.width / 2, y: area.midY - size.height / 2 + area.height * 0.08))
        }
        self.state = state
        self.panel = panel
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            return self.handle(event) ? nil : event
        }
        panel.makeKeyAndOrderFront(nil)
        captureShortcuts()
    }

    /// The app in front is still active, so without this it would get ⌘1, ⌘P and so on first.
    private func captureShortcuts() {
        let numberKeys = [
            kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
            kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
        ]
        var keys: [(KeyCombo, () -> Void)] = numberKeys.enumerated().map { index, key in
            (KeyCombo(keyCode: key, modifiers: cmdKey), { [weak self] in self?.chooseItem(at: index) })
        }
        let pinKey = KeyCombo.keyCode(for: "P").map(Int.init) ?? kVK_ANSI_P
        keys.append((KeyCombo(keyCode: pinKey, modifiers: cmdKey), { [weak self] in self?.pinSelected() }))
        keys.append((KeyCombo(keyCode: kVK_Delete, modifiers: cmdKey), { [weak self] in self?.deleteSelected() }))
        keys.append((KeyCombo(keyCode: kVK_Return, modifiers: optionKey), { [weak self] in
            self?.chooseSelected(plainText: true)
        }))
        hotkeys.capture(keys)
    }

    func close() {
        guard panel != nil else { return }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        hotkeys.releaseCaptured()
        state = nil
        guard let panel else { return }
        self.panel = nil // First, because closing also calls windowDidResignKey.
        panel.delegate = nil
        panel.close()
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    private func choose(_ item: ClipItem, plainText: Bool) {
        close()
        guard controller.copy(item, plainText: plainText) else {
            NSSound.beep()
            return
        }
        Task {
            // Gives the other app a moment to get the keyboard back.
            try? await Task.sleep(for: .milliseconds(80))
            ClipboardController.pressPaste()
        }
    }

    private func chooseItem(at index: Int) {
        guard let items = state?.items, items.indices.contains(index) else { return }
        choose(items[index], plainText: false)
    }

    private func chooseSelected(plainText: Bool) {
        if let item = state?.selected { choose(item, plainText: plainText) }
    }

    private func pinSelected() {
        state?.togglePin()
    }

    private func deleteSelected() {
        state?.delete()
    }

    /// Returns true when the key was for us and not for the search box.
    private func handle(_ event: NSEvent) -> Bool {
        guard let state else { return false }
        // Let people finish typing in Japanese, Chinese and similar input methods.
        if (panel?.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch (event.keyCode, flags) {
        case (53, []): close()
        case (126, []): state.move(-1)
        case (125, []): state.move(1)
        case (36, []), (76, []): chooseSelected(plainText: false)
        case (76, .option): chooseSelected(plainText: true)
        default: return false
        }
        return true
    }
}

private struct ClipboardPanelView: View {
    @Bindable var state: ClipSelection
    let controller: ClipboardController
    let canPaste: Bool
    let choose: (ClipItem) -> Void
    @FocusState private var isSearching: Bool

    var body: some View {
        let items = state.items
        let selected = state.selected?.id
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search clipboard history", text: $state.query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($isSearching)
            }
            .padding(14)
            Divider()
            if items.isEmpty {
                ContentUnavailableView(
                    state.query.isEmpty ? "Nothing copied yet" : "No matches", systemImage: "doc.on.clipboard")
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                ClipRow(item: item, controller: controller,
                                        shortcut: index < 9 ? "⌘\(index + 1)" : nil)
                                    .padding(.horizontal, 8)
                                    .background(
                                        item.id == selected ? Color.accentColor.opacity(0.25) : .clear,
                                        in: .rect(cornerRadius: 6))
                                    .contentShape(.rect)
                                    .onTapGesture { choose(item) }
                                    .accessibilityAddTraits(item.id == selected ? [.isButton, .isSelected] : .isButton)
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: selected) { _, id in
                        if let id { scroll.scrollTo(id) }
                    }
                    // Pinning moves the selected item.
                    .onChange(of: state.selectedIndex) {
                        if let id = state.selected?.id { scroll.scrollTo(id) }
                    }
                }
            }
            Divider()
            Text(canPaste
                ? "↩ Paste   ⌥↩ Paste as plain text   ⌘P Pin   ⌘⌫ Delete"
                : "↩ Copy, then press ⌘V yourself. To paste automatically, allow Accessibility in DevTools Hub.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
        }
        .frame(width: 520, height: 440)
        .background(.regularMaterial)
        .ignoresSafeArea()
        .onAppear { isSearching = true }
    }
}

struct ClipRow: View {
    let item: ClipItem
    let controller: ClipboardController
    var shortcut: String?

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let thumbnail = controller.thumbnail(for: item) {
                    Image(nsImage: thumbnail).resizable().scaledToFit().clipShape(.rect(cornerRadius: 4))
                } else if let icon = controller.fileIcon(for: item) {
                    Image(nsImage: icon).resizable().scaledToFit().frame(width: 26, height: 26)
                } else {
                    Image(systemName: symbol).foregroundStyle(.secondary)
                }
            }
            .frame(width: 64, height: item.hasThumbnail ? 48 : 30)
            .overlay(alignment: .bottomTrailing) {
                if item.filePaths.count > 1 {
                    Text("\(item.filePaths.count)")
                        .font(.caption2.bold())
                        .padding(.horizontal, 5)
                        .background(.thickMaterial, in: .capsule)
                        .accessibilityLabel("\(item.filePaths.count) files")
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).lineLimit(1)
                HStack(spacing: 4) {
                    if let source = item.sourceName { Text(source + " ·") }
                    Text(item.lastUsed, format: .relative(presentation: .named))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if item.isPinned {
                Image(systemName: "pin.fill").foregroundStyle(.orange).accessibilityLabel("Pinned")
            }
            if let shortcut { Text(shortcut).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch item.kind {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .files: "doc"
        }
    }
}
