import AppKit
import Spaces
import SwiftUI

/// A small box to rename the Space you're on. Like the command palette, it takes typing without
/// bringing the app forward, which could otherwise switch you to the Space with the app's window.
@MainActor
final class SpaceRenamePanel: NSObject, NSWindowDelegate {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    private var panel: Panel?
    private var keyMonitor: Any?

    func show(current: String, placeholder: String, title: String, on screen: NSScreen?, save: @escaping (String) -> Void) {
        close()
        let size = NSSize(width: 380, height: 112)
        let panel = Panel(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView], backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.delegate = self
        let view = RenameView(title: title, placeholder: placeholder, text: current) { [weak self] result in
            self?.close()
            if let result { save(result) }
        }
        let content = NSHostingView(rootView: view)
        content.safeAreaRegions = []
        panel.contentView = content
        panel.setContentSize(size)
        if let area = (screen ?? NSScreen.main)?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2 + area.height * 0.12))
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel, event.keyCode == 53 else { return event }
            self.close()
            return nil
        }
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        guard let panel else { return }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        self.panel = nil // First, because closing also calls windowDidResignKey.
        panel.delegate = nil
        panel.close()
    }

    func windowDidResignKey(_ notification: Notification) { close() }
}

private struct RenameView: View {
    let title: String
    let placeholder: String
    @State var text: String
    /// Nil to cancel.
    let finish: (String?) -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            TextField("Name", text: $text, prompt: Text(placeholder))
                .textFieldStyle(.roundedBorder)
                .font(.title3)
                .focused($isFocused)
                .onSubmit { finish(text) }
            Text("↩ Save   esc Cancel   Leave empty for the default name")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 380, height: 112, alignment: .topLeading)
        .background(.regularMaterial)
        .ignoresSafeArea()
        .onAppear { isFocused = true }
    }
}
