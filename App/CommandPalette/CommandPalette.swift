import AppKit
import Core
import Observation
import SwiftUI

/// Something the palette can do.
struct PaletteCommand: Identifiable {
    let id: String
    let title: String
    var subtitle = ""
    let symbol: String
    var keywords: [String] = []
    /// Shown first, because it fits what is on the clipboard.
    var isSuggestion = false
    let run: @MainActor () -> Void
}

@MainActor
@Observable
final class PaletteState {
    let commands: [PaletteCommand]
    var query = "" { didSet { if query != oldValue { selectedIndex = 0 } } }
    private(set) var selectedIndex = 0

    init(commands: [PaletteCommand]) { self.commands = commands }

    var shown: [PaletteCommand] {
        FuzzyMatch.rank(commands, query: query, title: \.title, keywords: \.keywords, boost: { $0.isSuggestion ? 6 : 0 })
    }

    var selected: PaletteCommand? {
        let shown = shown
        return shown.indices.contains(selectedIndex) ? shown[selectedIndex] : shown.first
    }

    func move(_ step: Int) {
        let count = shown.count
        guard count > 0 else { return }
        selectedIndex = (min(selectedIndex, count - 1) + step + count) % count
    }

    func select(_ id: PaletteCommand.ID) {
        if let index = shown.firstIndex(where: { $0.id == id }) { selectedIndex = index }
    }
}

/// A search field over other apps, like Spotlight. It doesn't make this app active, so copying
/// something leaves you where you were.
@MainActor
final class CommandPaletteController: NSObject, NSWindowDelegate {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    private var panel: Panel?
    private var state: PaletteState?
    private var keyMonitor: Any?
    private let makeCommands: @MainActor () -> [PaletteCommand]

    init(makeCommands: @escaping @MainActor () -> [PaletteCommand]) {
        self.makeCommands = makeCommands
    }

    var isOpen: Bool { panel != nil }

    func toggle() { panel == nil ? show() : close() }

    func show() {
        guard panel == nil else { return }
        let state = PaletteState(commands: makeCommands())
        let size = NSSize(width: 600, height: 400)
        let panel = Panel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = "Command Palette"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.animationBehavior = .utilityWindow
        panel.delegate = self
        let content = NSHostingView(rootView: PaletteView(state: state) { [weak self] in self?.run($0) })
        content.safeAreaRegions = []
        panel.contentView = content
        panel.setContentSize(size)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2 + area.height * 0.12))
        }
        self.state = state
        self.panel = panel
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            return self.handle(event) ? nil : event
        }
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        guard let panel else { return }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        state = nil
        self.panel = nil // First, because closing also calls windowDidResignKey.
        panel.delegate = nil
        panel.close()
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    private func run(_ command: PaletteCommand) {
        close()
        command.run()
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard let state else { return false }
        if (panel?.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch (event.keyCode, flags) {
        case (53, []): close()
        case (126, []): state.move(-1)
        case (125, []): state.move(1)
        case (36, []), (76, []):
            if let command = state.selected { run(command) } else { NSSound.beep() }
        default: return false
        }
        return true
    }
}

private struct PaletteView: View {
    @Bindable var state: PaletteState
    let run: (PaletteCommand) -> Void
    @FocusState private var isSearching: Bool

    var body: some View {
        let shown = state.shown
        let selected = state.selected?.id
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "command").foregroundStyle(.secondary)
                TextField("Type a command, such as uuid, jwt or awake", text: $state.query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($isSearching)
            }
            .padding(14)
            Divider()
            if shown.isEmpty {
                ContentUnavailableView.search(text: state.query)
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(shown) { command in
                                PaletteRow(command: command, isSelected: command.id == selected)
                                    .id(command.id)
                                    .contentShape(.rect)
                                    .onTapGesture { run(command) }
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: selected) { _, id in
                        if let id { scroll.scrollTo(id) }
                    }
                }
            }
            Divider()
            Text("↩ Run   ↑↓ Move   esc Close")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
        }
        .frame(width: 600, height: 400)
        .background(.regularMaterial)
        .ignoresSafeArea()
        .onAppear { isSearching = true }
    }
}

private struct PaletteRow: View {
    let command: PaletteCommand
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: command.symbol)
                .frame(width: 22)
                .foregroundStyle(command.isSuggestion ? Color.accentColor : .secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(command.title).lineLimit(1)
                if !command.subtitle.isEmpty {
                    Text(command.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 0)
            if command.isSuggestion {
                Text("Clipboard").font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.2), in: .capsule)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(isSelected ? Color.accentColor.opacity(0.25) : .clear, in: .rect(cornerRadius: 6))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
