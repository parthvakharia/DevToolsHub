import AppKit
import Spaces

/// Shows a Space's name for a moment when you arrive on it.
@MainActor
final class SpaceOverlayController {
    private var panel: NSPanel?
    private var hide: Task<Void, Never>?

    func show(_ name: String, color: SpaceColor?, on displayID: String?, position: OverlayPosition, size: OverlaySize,
              duration: Double) {
        hide?.cancel()
        panel?.close()
        panel = nil

        let label = NSTextField(labelWithString: name)
        label.font = .systemFont(ofSize: size.fontSize, weight: .semibold)
        label.textColor = color?.textColor ?? .labelColor
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        let padding = NSEdgeInsets(top: size.fontSize * 0.45, left: size.fontSize * 0.8,
                                   bottom: size.fontSize * 0.45, right: size.fontSize * 0.8)
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = size.fontSize * 0.5
        effect.addSubview(label)
        label.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: padding.left),
            label.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -padding.right),
            label.topAnchor.constraint(equalTo: effect.topAnchor, constant: padding.top),
            label.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -padding.bottom),
        ])
        let screen = Self.screen(for: displayID)
        let area = screen?.visibleFrame ?? .zero
        var fitting = effect.fittingSize
        // Long names are cut off rather than running past the screen.
        fitting.width = min(fitting.width, max(area.width - 48, 100))

        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: fitting), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        // Shown on whichever Space you're on, and over full-screen apps.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = effect
        panel.setFrameOrigin(position.origin(for: fitting, in: area))
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }
        NSAccessibility.post(element: label, notification: .announcementRequested,
                             userInfo: [.announcement: name, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        self.panel = panel
        hide = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            await NSAnimationContext.runAnimationGroup { $0.duration = 0.3; panel.animator().alphaValue = 0 }
            guard !Task.isCancelled else { return }
            panel.close()
            if self?.panel === panel { self?.panel = nil }
        }
    }

    /// The screen macOS calls this display. "Main" is what it uses when all displays share Spaces.
    static func screen(for displayID: String?) -> NSScreen? {
        guard let displayID, displayID != "Main" else { return NSScreen.main ?? NSScreen.screens.first }
        return NSScreen.screens.first { uuid(of: $0) == displayID } ?? NSScreen.main
    }

    static func uuid(of screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        return SystemSpaceReader.uuid(ofDisplay: number.uint32Value)
    }
}
