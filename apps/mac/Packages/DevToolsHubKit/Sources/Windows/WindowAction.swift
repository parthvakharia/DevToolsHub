import CoreGraphics

/// A way to arrange the window in use.
public enum WindowAction: String, CaseIterable, Identifiable, Sendable {
    case leftHalf, rightHalf, topHalf, bottomHalf
    case topLeft, topRight, bottomLeft, bottomRight
    case firstThird, centerThird, lastThird, firstTwoThirds, lastTwoThirds
    case maximize, maximizeHeight, center, wider, narrower, larger, smaller, restore
    case nextDisplay, previousDisplay

    public enum Group: String, CaseIterable, Sendable {
        case halves = "Halves", quarters = "Quarters", thirds = "Thirds", size = "Size and position", displays = "Displays"
    }

    public var id: String { rawValue }

    public var group: Group {
        switch self {
        case .leftHalf, .rightHalf, .topHalf, .bottomHalf: .halves
        case .topLeft, .topRight, .bottomLeft, .bottomRight: .quarters
        case .firstThird, .centerThird, .lastThird, .firstTwoThirds, .lastTwoThirds: .thirds
        case .maximize, .maximizeHeight, .center, .wider, .narrower, .larger, .smaller, .restore: .size
        case .nextDisplay, .previousDisplay: .displays
        }
    }

    public var title: String {
        switch self {
        case .leftHalf: "Left half"
        case .rightHalf: "Right half"
        case .topHalf: "Top half"
        case .bottomHalf: "Bottom half"
        case .topLeft: "Top left"
        case .topRight: "Top right"
        case .bottomLeft: "Bottom left"
        case .bottomRight: "Bottom right"
        case .firstThird: "First third"
        case .centerThird: "Center third"
        case .lastThird: "Last third"
        case .firstTwoThirds: "First two thirds"
        case .lastTwoThirds: "Last two thirds"
        case .maximize: "Maximize"
        case .maximizeHeight: "Maximize height"
        case .center: "Center"
        case .wider: "Make wider"
        case .narrower: "Make narrower"
        case .larger: "Make larger on all sides"
        case .smaller: "Make smaller on all sides"
        case .restore: "Restore"
        case .nextDisplay: "Next display"
        case .previousDisplay: "Previous display"
        }
    }

    /// The widths (or heights) that pressing the same shortcut again goes through.
    static let cycle: [CGFloat] = [1 / 2, 2 / 3, 1 / 3]

    /// The part of the screen to fill, from 0 to 1 with the origin at the top left.
    /// Nil for actions that depend on where the window is now.
    public func portion(step: Int = 0) -> CGRect? {
        let size = Self.cycle[step % Self.cycle.count]
        let third: CGFloat = 1 / 3 // Written inside CGRect(…), 1 / 3 would be a whole number: 0.
        return switch self {
        case .leftHalf: CGRect(x: 0, y: 0, width: size, height: 1)
        case .rightHalf: CGRect(x: 1 - size, y: 0, width: size, height: 1)
        case .topHalf: CGRect(x: 0, y: 0, width: 1, height: size)
        case .bottomHalf: CGRect(x: 0, y: 1 - size, width: 1, height: size)
        case .topLeft: CGRect(x: 0, y: 0, width: size, height: 0.5)
        case .topRight: CGRect(x: 1 - size, y: 0, width: size, height: 0.5)
        case .bottomLeft: CGRect(x: 0, y: 0.5, width: size, height: 0.5)
        case .bottomRight: CGRect(x: 1 - size, y: 0.5, width: size, height: 0.5)
        case .firstThird: CGRect(x: 0, y: 0, width: third, height: 1)
        case .centerThird: CGRect(x: third, y: 0, width: third, height: 1)
        case .lastThird: CGRect(x: 2 * third, y: 0, width: third, height: 1)
        case .firstTwoThirds: CGRect(x: 0, y: 0, width: 2 * third, height: 1)
        case .lastTwoThirds: CGRect(x: third, y: 0, width: 2 * third, height: 1)
        case .maximize: CGRect(x: 0, y: 0, width: 1, height: 1)
        case .maximizeHeight, .center, .wider, .narrower, .larger, .smaller, .restore, .nextDisplay, .previousDisplay: nil
        }
    }
}

/// Works out where windows go. Everything here is measured from the top left of the main display, like
/// Accessibility does, and `area` is the part of a display not covered by the menu bar or Dock.
enum WindowGeometry {
    /// Nil for actions that need more than the window and its display.
    static func frame(
        for action: WindowAction, window: CGRect, area: CGRect, step: Int = 0, gap: CGFloat = 0
    ) -> CGRect? {
        if let portion = action.portion(step: step) { return fill(portion, of: area, gap: gap) }
        switch action {
        case .maximizeHeight:
            return CGRect(x: window.minX, y: area.minY + gap, width: window.width, height: area.height - 2 * gap)
        case .center:
            return CGRect(
                x: (area.midX - window.width / 2).rounded(), y: (area.midY - window.height / 2).rounded(),
                width: window.width, height: window.height)
        case .wider, .narrower:
            return widened(window, by: action == .wider ? 60 : -60, in: area.insetBy(dx: gap, dy: gap))
        case .larger, .smaller:
            return resized(window, by: action == .larger ? 60 : -60, in: area.insetBy(dx: gap, dy: gap))
        default:
            return nil
        }
    }

    /// Leaves the full gap at the edges of the screen and between windows next to each other.
    private static func fill(_ portion: CGRect, of area: CGRect, gap: CGFloat) -> CGRect {
        let nearlyOne = 0.999
        let left = area.minX + (portion.minX * area.width).rounded() + (portion.minX > 0.001 ? gap / 2 : gap)
        let top = area.minY + (portion.minY * area.height).rounded() + (portion.minY > 0.001 ? gap / 2 : gap)
        let right = area.minX + (portion.maxX * area.width).rounded() - (portion.maxX < nearlyOne ? gap / 2 : gap)
        let bottom = area.minY + (portion.maxY * area.height).rounded() - (portion.maxY < nearlyOne ? gap / 2 : gap)
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// Never longer than the screen, or shorter than a quarter of it unless it already was.
    private static func length(_ current: CGFloat, plus amount: CGFloat, limit: CGFloat) -> CGFloat {
        max(min(current + amount, limit), min(current, limit / 4))
    }

    /// Changes only the width. A side against the edge of the screen stays there and the other one moves.
    /// Away from the edges, both sides move.
    private static func widened(_ window: CGRect, by amount: CGFloat, in area: CGRect) -> CGRect {
        let width = length(window.width, plus: amount, limit: area.width).rounded()
        let tolerance: CGFloat = 2
        let x = if window.minX <= area.minX + tolerance {
            area.minX
        } else if window.maxX >= area.maxX - tolerance {
            area.maxX - width
        } else {
            max(area.minX, min((window.midX - width / 2).rounded(), area.maxX - width))
        }
        return CGRect(x: x, y: window.minY, width: width, height: window.height)
    }

    private static func resized(_ window: CGRect, by amount: CGFloat, in area: CGRect) -> CGRect {
        let size = CGSize(
            width: length(window.width, plus: amount, limit: area.width),
            height: length(window.height, plus: amount, limit: area.height))
        let frame = CGRect(
            x: window.midX - size.width / 2, y: window.midY - size.height / 2, width: size.width, height: size.height)
        return keepInside(frame.integral, area)
    }

    /// Keeps the same relative place and size on another display.
    static func move(_ window: CGRect, from old: CGRect, to new: CGRect) -> CGRect {
        let frame = CGRect(
            x: new.minX + (window.minX - old.minX) / old.width * new.width,
            y: new.minY + (window.minY - old.minY) / old.height * new.height,
            width: min(window.width / old.width, 1) * new.width, height: min(window.height / old.height, 1) * new.height)
        return keepInside(frame.integral, new)
    }

    /// Some windows can't be the size we asked for. This keeps them against the same edge, and on screen.
    static func settle(_ size: CGSize, target: CGRect, area: CGRect) -> CGPoint {
        let touchesRight = area.maxX - target.maxX < target.minX - area.minX
        let touchesBottom = area.maxY - target.maxY < target.minY - area.minY
        let frame = CGRect(
            x: touchesRight ? target.maxX - size.width : target.minX,
            y: touchesBottom ? target.maxY - size.height : target.minY, width: size.width, height: size.height)
        return keepInside(frame, area).origin
    }

    /// Windows too big for the area line up with its top left, so the title bar can be reached.
    private static func keepInside(_ frame: CGRect, _ area: CGRect) -> CGRect {
        var frame = frame
        frame.origin.x = max(area.minX, min(frame.minX, area.maxX - frame.width))
        frame.origin.y = max(area.minY, min(frame.minY, area.maxY - frame.height))
        return frame
    }

    /// The display that shows most of the window, or the nearest one if it's off screen.
    static func display(of window: CGRect, in areas: [CGRect]) -> Int? {
        func overlap(_ area: CGRect) -> CGFloat {
            let shared = area.intersection(window)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        func distance(_ area: CGRect) -> CGFloat { hypot(area.midX - window.midX, area.midY - window.midY) }
        return areas.indices.max {
            (overlap(areas[$0]), -distance(areas[$0])) < (overlap(areas[$1]), -distance(areas[$1]))
        }
    }

    static func isClose(_ first: CGRect, _ second: CGRect) -> Bool {
        abs(first.minX - second.minX) <= 2 && abs(first.minY - second.minY) <= 2
            && abs(first.width - second.width) <= 2 && abs(first.height - second.height) <= 2
    }
}
