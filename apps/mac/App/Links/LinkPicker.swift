import AppKit
import Carbon.HIToolbox
import Core
import Links
import Observation
import SwiftUI

/// One row in the picker: a browser, or one of its profiles.
struct PickerChoice: Identifiable, Hashable {
    let browser: InstalledBrowser
    let profile: BrowserProfile?
    var id: String { browser.bundleID + "/" + (profile?.id ?? "") }
    var title: String { profile?.name ?? browser.name }
    var subtitle: String? { profile == nil ? nil : browser.name }

    static func all(_ browsers: [InstalledBrowser]) -> [PickerChoice] {
        browsers.flatMap { browser in
            browser.profiles.count > 1
                ? browser.profiles.map { PickerChoice(browser: browser, profile: $0) }
                : [PickerChoice(browser: browser, profile: nil)]
        }
    }
}

@MainActor
@Observable
final class LinkPickerState {
    let url: URL
    let context: LinkContext
    let choices: [PickerChoice]
    var selectedIndex = 0
    var remembers = false

    init(url: URL, context: LinkContext, choices: [PickerChoice]) {
        self.url = url
        self.context = context
        self.choices = choices
    }

    func move(_ step: Int) {
        guard !choices.isEmpty else { return }
        selectedIndex = (selectedIndex + step + choices.count) % choices.count
    }
}

/// A small window by the pointer for choosing where a link opens. Like the clipboard pop-up, it takes
/// keys without making DevTools Hub the active app.
@MainActor
final class LinkPickerController: NSObject, NSWindowDelegate {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    private let links: LinkController
    private let hotkeys: HotkeyCenter
    private var panel: Panel?
    private var state: LinkPickerState?
    private var keyMonitor: Any?

    init(links: LinkController, hotkeys: HotkeyCenter) {
        self.links = links
        self.hotkeys = hotkeys
    }

    func show(_ url: URL, context: LinkContext) {
        close()
        links.refresh()
        let state = LinkPickerState(url: url, context: context, choices: PickerChoice.all(links.browsers))
        let rows = CGFloat(min(max(state.choices.count, 1), 9))
        let size = NSSize(width: 380, height: 118 + rows * 44)
        let panel = Panel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = "Open Link"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.animationBehavior = .utilityWindow
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: LinkPickerView(
            state: state, links: links, choose: { [weak self] in self?.choose($0) }))
        panel.setContentSize(size)
        // Just below the pointer, kept on its screen.
        let mouse = NSEvent.mouseLocation
        if let area = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame {
            let x = min(max(mouse.x - size.width / 2, area.minX + 8), area.maxX - size.width - 8)
            let y = min(max(mouse.y - size.height - 12, area.minY + 8), area.maxY - size.height - 8)
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
        self.state = state
        self.panel = panel
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            return self.handle(event) ? nil : event
        }
        panel.makeKeyAndOrderFront(nil)
        // The app in front is still active and would otherwise get these first.
        hotkeys.capture([
            (KeyCombo(keyCode: KeyCombo.keyCode(for: "C").map(Int.init) ?? kVK_ANSI_C, modifiers: cmdKey),
             { [weak self] in self?.copyLink() }),
            (KeyCombo(keyCode: KeyCombo.keyCode(for: "R").map(Int.init) ?? kVK_ANSI_R, modifiers: cmdKey),
             { [weak self] in self?.state?.remembers.toggle() }),
        ])
    }

    private func close() {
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

    private func choose(_ choice: PickerChoice, background: Bool = false, privateWindow: Bool = false) {
        guard let state else { return }
        let target = BrowserTarget(
            bundleID: choice.browser.bundleID, profile: choice.profile, openInBackground: background,
            privateWindow: privateWindow && choice.browser.family.supportsPrivateWindow)
        close()
        links.open(state.url, with: target, context: state.context, rememberHost: state.remembers && !privateWindow)
    }

    private func chooseSelected(background: Bool = false, privateWindow: Bool = false) {
        guard let state, state.choices.indices.contains(state.selectedIndex) else { return }
        choose(state.choices[state.selectedIndex], background: background, privateWindow: privateWindow)
    }

    private func copyLink() {
        guard let state else { return }
        DevToolsHub.copy(state.url.absoluteString)
        close()
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard let state else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags.isEmpty, let digit = event.charactersIgnoringModifiers.flatMap(Int.init), (1...9).contains(digit) {
            if state.choices.indices.contains(digit - 1) { choose(state.choices[digit - 1]) }
            return true
        }
        switch (Int(event.keyCode), flags) {
        case (kVK_Escape, []): close()
        case (kVK_UpArrow, []): state.move(-1)
        case (kVK_DownArrow, []), (kVK_Tab, []): state.move(1)
        case (kVK_Tab, .shift): state.move(-1)
        case (kVK_Return, []), (kVK_ANSI_KeypadEnter, []): chooseSelected()
        case (kVK_Return, .option): chooseSelected(background: true)
        case (kVK_Return, .shift): chooseSelected(privateWindow: true)
        default: return false
        }
        return true
    }
}

private struct LinkPickerView: View {
    @Bindable var state: LinkPickerState
    let links: LinkController
    let choose: (PickerChoice) -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if let source = state.context.sourceBundleID.flatMap(links.appInfo) {
                        Image(nsImage: source.icon).resizable().frame(width: 16, height: 16)
                            .help("Clicked in \(source.name)")
                    }
                    Text(state.url.host() ?? state.url.absoluteString).font(.headline).lineLimit(1)
                }
                Text(state.url.absoluteString).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 10)
            Divider()
            if state.choices.isEmpty {
                ContentUnavailableView("No browsers found", systemImage: "safari")
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(Array(state.choices.enumerated()), id: \.element.id) { index, choice in
                                row(choice, index: index).id(index)
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: state.selectedIndex) { _, index in scroll.scrollTo(index) }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: $state.remembers) {
                    HStack(spacing: 6) {
                        Text("Always open \(state.url.host()?.replacingOccurrences(of: "www.", with: "") ?? "this site") here")
                        Text("⌘R").foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.checkbox)
                Text("↩ Open   ⌥↩ In background   ⇧↩ Private   ⌘C Copy link   esc Cancel")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(.regularMaterial)
        .ignoresSafeArea()
    }

    private func row(_ choice: PickerChoice, index: Int) -> some View {
        let isSelected = index == state.selectedIndex
        return HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: choice.browser.url.path))
                .resizable().frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(choice.title).lineLimit(1)
                if let subtitle = choice.subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if index < 9 {
                Text("\(index + 1)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .background(.quaternary, in: .rect(cornerRadius: 4))
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 42)
        .background(isSelected ? Color.accentColor.opacity(0.25) : .clear, in: .rect(cornerRadius: 6))
        .contentShape(.rect)
        .onTapGesture { choose(choice) }
        .onHover { if $0 { state.selectedIndex = index } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(index < 9 ? "Press \(index + 1)" : "")
    }
}
