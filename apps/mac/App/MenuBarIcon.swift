import AppKit

/// A one-color version of the app icon: a nut with a prompt cut out of it.
enum MenuBarIcon {
    /// With `awake`, a dot in the top corner shows Keep Awake is on.
    static func make(awake: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let center = NSPoint(x: 9, y: 9)
            let nut = NSBezierPath()
            for corner in 0..<6 {
                let angle = (Double(corner) * 60 + 30) * .pi / 180
                let point = NSPoint(x: center.x + 7.4 * cos(angle), y: center.y + 7.4 * sin(angle))
                corner == 0 ? nut.move(to: point) : nut.line(to: point)
            }
            nut.close()
            nut.lineJoinStyle = .round
            nut.lineWidth = 1.6
            NSColor.black.set()
            nut.fill()
            nut.stroke()

            // Cut the prompt out of the nut.
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            let prompt = NSBezierPath()
            prompt.move(to: NSPoint(x: 5.6, y: 12))
            prompt.line(to: NSPoint(x: 8.6, y: 9))
            prompt.line(to: NSPoint(x: 5.6, y: 6))
            prompt.move(to: NSPoint(x: 10, y: 6))
            prompt.line(to: NSPoint(x: 12.6, y: 6))
            prompt.lineWidth = 1.7
            prompt.lineCapStyle = .round
            prompt.lineJoinStyle = .round
            prompt.stroke()

            if awake {
                // Clear a ring around the dot so it stands apart from the nut.
                NSBezierPath(ovalIn: NSRect(x: 11.4, y: 11.4, width: 7.2, height: 7.2)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                NSBezierPath(ovalIn: NSRect(x: 12.9, y: 12.9, width: 4.6, height: 4.6)).fill()
            }
            return true
        }
        image.isTemplate = true // macOS picks black or white to suit the menu bar.
        image.accessibilityDescription = awake ? "DevTools Hub, Keep Awake is on" : "DevTools Hub"
        return image
    }
}
