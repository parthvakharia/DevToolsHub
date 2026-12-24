import CoreGraphics

/// How big the switcher and its tiles are.
public struct SwitcherLayout: Equatable, Sendable {
    public static let spacing: CGFloat = 8
    public static let padding: CGFloat = 16

    public let tile: CGSize
    public let columns: Int
    public let size: CGSize

    /// Automatic uses the largest tiles that fit. If they don't all fit, the list scrolls.
    public init(count: Int, style: SwitcherStyle, size: SwitcherSize = .automatic, available: CGSize) {
        let count = max(count, 1)
        let room = available.width - 2 * Self.padding
        func layout(_ tile: CGSize) -> (tile: CGSize, columns: Int, height: CGFloat) {
            let fitting = max(1, Int((room + Self.spacing) / (tile.width + Self.spacing)))
            let columns = style == .titles ? 1 : min(count, fitting)
            let rows = (count + columns - 1) / columns
            let spacing = Self.spacing(style)
            return (tile, columns, CGFloat(rows) * (tile.height + spacing) - spacing + 2 * Self.padding)
        }
        let options = Self.tiles(style, size).map { layout(CGSize(width: min($0.width, room), height: $0.height)) }
        let best = options.first { $0.height <= available.height } ?? options[options.count - 1]
        tile = best.tile
        columns = best.columns
        self.size = CGSize(
            width: CGFloat(columns) * (tile.width + Self.spacing) - Self.spacing + 2 * Self.padding,
            height: min(best.height, available.height))
    }

    /// Between rows. Titles sit closer together, like a menu.
    public static func spacing(_ style: SwitcherStyle) -> CGFloat { style == .titles ? 2 : spacing }

    /// Largest first.
    private static func tiles(_ style: SwitcherStyle, _ size: SwitcherSize) -> [CGSize] {
        switch style {
        case .previews:
            let widths: [CGFloat] = switch size {
            case .automatic: [320, 240, 200, 168, 140]
            case .small: [168]
            case .medium: [240]
            case .large: [320]
            }
            return widths.map { CGSize(width: $0, height: ($0 * 0.62).rounded() + 40) }
        case .icons:
            let widths: [CGFloat] = switch size {
            case .automatic: [140, 120]
            case .small: [110]
            case .medium: [140]
            case .large: [180]
            }
            return widths.map { CGSize(width: $0, height: ($0 * 0.7).rounded() + 40) }
        case .titles:
            let heights: [CGFloat] = switch size {
            case .automatic: [40, 34, 28]
            case .small: [28]
            case .medium: [34]
            case .large: [40]
            }
            return heights.map { CGSize(width: 320 + $0 * 8, height: $0) }
        }
    }
}
