import AppKit
import Spaces

/// Puts the names you gave your Spaces over macOS's "Desktop 1" labels while Mission Control is open.
/// Spaces with neither a name nor a color keep macOS's label.
@MainActor
final class MissionControlNames {
    private let spaces: SpaceNames
    private let watcher = MissionControlWatcher()
    private var panels: [NSPanel] = []

    init(spaces: SpaceNames) {
        self.spaces = spaces
        watcher.onChange = { [weak self] in self?.show($0) }
    }

    /// Starts or stops to match the setting. Also call when the permission may have been allowed.
    func update() {
        if spaces.showsInMissionControl { watcher.start() } else { watcher.stop() }
    }

    private func show(_ bars: [MissionControlBar]) {
        // Spaces may have been added or moved since the last look.
        if !bars.isEmpty { spaces.refresh(announces: false) }
        var used = 0
        for bar in bars {
            guard let display = display(for: bar), display.spaces.count == bar.spaces.count else { continue }
            for (index, space) in display.spaces.enumerated() {
                let color = spaces.color(for: space)
                let hasName = !spaces.customName(for: space).isEmpty
                // macOS knows the names of full-screen apps better, so a color alone doesn't replace those.
                guard hasName || (color != nil && !space.isFullScreen), let spot = bar.spot(at: index, isFullScreen: space.isFullScreen) else { continue }
                if used == panels.count { panels.append(Self.makePanel()) }
                place(panels[used], name: spaces.name(for: space), color: color, at: spot, isCurrent: space.uuid == display.currentUUID)
                used += 1
            }
        }
        for panel in panels[used...] { panel.orderOut(nil) }
        if bars.isEmpty { panels = [] }
    }

    private func display(for bar: MissionControlBar) -> DisplaySpaces? {
        // All displays share the same Spaces when "Displays have separate Spaces" is off.
        if spaces.displays.count == 1 { return spaces.displays[0] }
        let center = Self.flipped(CGPoint(x: bar.displayFrame.midX, y: bar.displayFrame.midY))
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }),
              let uuid = SpaceOverlayController.uuid(of: screen) else { return nil }
        return spaces.displays.first { $0.displayID == uuid }
    }

    private func place(_ panel: NSPanel, name: String, color: SpaceColor?, at spot: MissionControlBar.Spot,
                       isCurrent: Bool) {
        guard let label = panel.contentView as? NameLabel else { return }
        label.name = name
        label.color = color
        label.isCurrent = isCurrent
        let width = min(max(label.textWidth + 20, spot.minWidth), spot.maxWidth).rounded(.up)
        let center = Self.flipped(spot.center)
        panel.setFrame(NSRect(x: (center.x - width / 2).rounded(), y: (center.y - spot.height / 2).rounded(),
                              width: width, height: spot.height), display: true)
        panel.orderFrontRegardless()
    }

    /// Accessibility measures down from the top of the first screen; AppKit measures up from its bottom.
    private static func flipped(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.level = .statusBar
        // Clicks go through to Mission Control.
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        // Stationary keeps Mission Control from treating it as one of your windows.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = NameLabel()
        return panel
    }
}

/// Solid, since macOS's label is underneath.
private final class NameLabel: NSView {
    var name = "" { didSet { if name != oldValue { needsDisplay = true } } }
    var color: SpaceColor? { didSet { if color != oldValue { needsDisplay = true } } }
    var isCurrent = false { didSet { if isCurrent != oldValue { needsDisplay = true } } }

    private var text: NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        return NSAttributedString(string: name, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: isCurrent ? .semibold : .regular),
            .foregroundColor: color?.textColor ?? .labelColor, .paragraphStyle: style,
        ])
    }

    private static let background = NSColor(name: nil) { NSColor(white: $0.isDark ? 0.2 : 0.97, alpha: 1) }
    private static let currentBackground = NSColor(name: nil) { NSColor(white: $0.isDark ? 0.27 : 0.88, alpha: 1) }

    var textWidth: CGFloat { text.size().width.rounded(.up) }

    override func draw(_ dirtyRect: NSRect) {
        (isCurrent ? Self.currentBackground : Self.background).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        let text = text
        let height = text.size().height
        text.draw(with: NSRect(x: 8, y: (bounds.height - height) / 2, width: bounds.width - 16, height: height),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
