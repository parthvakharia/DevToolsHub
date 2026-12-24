import CoreGraphics
import Foundation

/// Where the name appears when you arrive on a Space.
public enum OverlayPosition: String, CaseIterable, Codable, Sendable, Identifiable {
    case topLeft, topCenter, topRight, center, bottomLeft, bottomCenter, bottomRight

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .topLeft: "Top left"
        case .topCenter: "Top center"
        case .topRight: "Top right"
        case .center: "Center"
        case .bottomLeft: "Bottom left"
        case .bottomCenter: "Bottom center"
        case .bottomRight: "Bottom right"
        }
    }

    /// The bottom-left corner for a box of this size, inside `frame`, in screen coordinates (y goes up).
    /// Kept inside the frame even when the box is bigger than the margin allows.
    public func origin(for size: CGSize, in frame: CGRect, margin: CGFloat = 24) -> CGPoint {
        let left = frame.minX + margin
        let right = frame.maxX - margin - size.width
        let middleX = frame.midX - size.width / 2
        let top = frame.maxY - margin - size.height
        let bottom = frame.minY + margin
        let middleY = frame.midY - size.height / 2
        let point: CGPoint = switch self {
        case .topLeft: CGPoint(x: left, y: top)
        case .topCenter: CGPoint(x: middleX, y: top)
        case .topRight: CGPoint(x: right, y: top)
        case .center: CGPoint(x: middleX, y: middleY)
        case .bottomLeft: CGPoint(x: left, y: bottom)
        case .bottomCenter: CGPoint(x: middleX, y: bottom)
        case .bottomRight: CGPoint(x: right, y: bottom)
        }
        return CGPoint(
            x: min(max(point.x, frame.minX), max(frame.minX, frame.maxX - size.width)),
            y: min(max(point.y, frame.minY), max(frame.minY, frame.maxY - size.height)))
    }
}

public enum OverlaySize: String, CaseIterable, Codable, Sendable, Identifiable {
    case small, medium, large
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
    public var fontSize: CGFloat {
        switch self {
        case .small: 22
        case .medium: 36
        case .large: 56
        }
    }
}
