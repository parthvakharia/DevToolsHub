import AppKit
import Spaces

extension SpaceColor {
    /// macOS's own color, which changes with light and dark mode.
    private var systemColor: NSColor {
        switch self {
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .teal: .systemTeal
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .pink: .systemPink
        }
    }

    /// The system colors are meant for shapes. For text they're made darker on light backgrounds and
    /// lighter on dark ones, since yellow on white and purple on gray are hard to read.
    var textColor: NSColor {
        let base = systemColor
        let darkening = self == .yellow ? 0.62 : 0.54
        return NSColor(name: nil) { appearance in
            var color = base
            appearance.performAsCurrentDrawingAppearance {
                let isDark = appearance.isDark
                color = base.usingColorSpace(.sRGB)?
                    .blended(withFraction: isDark ? 0.45 : darkening, of: isDark ? .white : .black) ?? base
            }
            return color
        }
    }

    /// A dot for menus, which only show pictures in color when they're images.
    var swatch: NSImage { Self.dot(systemColor) }
    static let defaultSwatch = dot(.labelColor)

    private static func dot(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
    }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}
