import AppKit
import ApplicationServices

/// Arranges the window in use, and remembers where it was so it can be put back.
///
/// An actor, so waiting for other apps never blocks our own windows.
public actor WindowMover {
    public struct Options: Sendable {
        /// Pressing the same shortcut again goes through one half, two thirds and one third.
        public var cyclesSizes: Bool
        public var gap: CGFloat

        public init(cyclesSizes: Bool, gap: CGFloat) {
            self.cyclesSizes = cyclesSizes
            self.gap = gap
        }
    }

    public enum Outcome: Equatable, Sendable {
        case moved
        case noWindow
        case fullScreen
        case noDisplay
        case nothingToRestore
        case onlyOneDisplay
        /// The app or macOS refused, with the Accessibility error number.
        case refused(Int32)
    }

    private struct Record {
        /// Where the window was before we first moved it.
        var original: CGRect
        /// Where we left it. If it's somewhere else now, the user has moved it since.
        var placed: CGRect
        var action: WindowAction
        var step = 0
    }

    private var records: [CGWindowID: Record] = [:]

    public init() { AXWindow.limitWaiting() }

    /// The usable part of each display from left to right, measured from the top left of the main one.
    @MainActor
    public static func displayAreas() -> [CGRect] {
        guard let main = NSScreen.screens.first else { return [] }
        return NSScreen.screens
            .map { screen in
                let area = screen.visibleFrame
                return CGRect(x: area.minX, y: main.frame.maxY - area.maxY, width: area.width, height: area.height)
            }
            .sorted { ($0.minX, $0.minY) < ($1.minX, $1.minY) }
    }

    public func perform(_ action: WindowAction, app pid: pid_t, areas: [CGRect], options: Options) -> Outcome {
        let found = AXWindow.reach(pid) {
            AXWindow.focused(in: pid).flatMap { window in
                window.frame.map { (window: window, frame: $0, isFullScreen: window.isFullScreen, id: window.id) }
            }
        }
        guard let (window, current, isFullScreen, id) = found else { return .noWindow }
        guard !isFullScreen else { return .fullScreen }
        guard let display = WindowGeometry.display(of: current, in: areas) else { return .noDisplay }
        let area = areas[display]
        // Forget what we did if the window has been moved since.
        let record = id.flatMap { records[$0] }.flatMap { WindowGeometry.isClose($0.placed, current) ? $0 : nil }

        var step = 0
        var destination = area
        let target: CGRect
        switch action {
        case .restore:
            guard let record else { return .nothingToRestore }
            target = record.original
            destination = WindowGeometry.display(of: target, in: areas).map { areas[$0] } ?? area
        case .nextDisplay, .previousDisplay:
            guard areas.count > 1 else { return .onlyOneDisplay }
            destination = areas[(display + (action == .nextDisplay ? 1 : areas.count - 1)) % areas.count]
            target = WindowGeometry.move(current, from: area, to: destination)
        default:
            if options.cyclesSizes, let record, record.action == action { step = record.step + 1 }
            guard let frame = WindowGeometry.frame(
                for: action, window: current, area: area, step: step, gap: options.gap) else { return .noDisplay }
            target = frame
        }

        let placed: CGRect
        let finalArea = destination
        switch AXWindow.reach(pid, { window.move(to: target, in: finalArea, of: pid) }) {
        case .success(let frame): placed = frame
        case .failure(let error): return .refused(error.code.rawValue)
        }
        if let id {
            records[id] = action == .restore ? nil : Record(
                original: record?.original ?? current, placed: placed, action: action, step: step)
        }
        return .moved
    }
}

struct MoveError: Error { let code: AXError }

extension AXWindow {
    /// The window being used in an app. Sheets count as the window they're attached to.
    static func focused(in pid: pid_t) -> AXWindow? {
        let app = AXUIElementCreateApplication(pid)
        for name in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            guard let element = element(name, of: app) else { continue }
            let window = AXWindow(element: element)
            if window.value(kAXRoleAttribute) as? String == kAXWindowRole { return window }
        }
        return nil
    }

    var isFullScreen: Bool { value("AXFullScreen") as? Bool ?? false }

    var frame: CGRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let position = axValue(kAXPositionAttribute), AXValueGetValue(position, .cgPoint, &origin),
              let dimensions = axValue(kAXSizeAttribute), AXValueGetValue(dimensions, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// Returns where the window ended up, since apps can limit their size.
    func move(to target: CGRect, in area: CGRect, of pid: pid_t) -> Result<CGRect, MoveError> {
        // With this on, some apps animate every change and end up in the wrong place.
        let app = AXUIElementCreateApplication(pid)
        let enhanced = "AXEnhancedUserInterface" as CFString
        var wasEnhanced: CFTypeRef?
        AXUIElementCopyAttributeValue(app, enhanced, &wasEnhanced)
        let needsReset = wasEnhanced as? Bool == true
        if needsReset { AXUIElementSetAttributeValue(app, enhanced, kCFBooleanFalse) }
        defer { if needsReset { AXUIElementSetAttributeValue(app, enhanced, kCFBooleanTrue) } }

        // macOS limits a window's size to the display it's on, so size it again after moving.
        set(size: target.size)
        let error = set(position: target.origin)
        guard error == .success else { return .failure(MoveError(code: error)) }
        set(size: target.size)

        guard let result = frame else { return .success(target) }
        let origin = WindowGeometry.settle(result.size, target: target, area: area)
        if abs(origin.x - result.minX) > 1 || abs(origin.y - result.minY) > 1 { set(position: origin) }
        return .success(frame ?? result)
    }

    @discardableResult
    private func set(position: CGPoint) -> AXError {
        var position = position
        guard let value = AXValueCreate(.cgPoint, &position) else { return .failure }
        return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value)
    }

    private func set(size: CGSize) {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return }
        AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value)
    }

    private func value(_ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return value
    }

    private func axValue(_ name: String) -> AXValue? {
        guard let value = value(name), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return (value as! AXValue)
    }

    private static func element(_ name: String, of parent: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(parent, name as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
}
