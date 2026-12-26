import AppKit

extension NSScreen {
    /// The screen the pointer is on, where pop-ups open.
    ///
    /// Not `frame.contains`, which misses a pointer pushed against the top edge: there it is exactly at
    /// `maxY`, which `contains` counts as outside.
    static var withPointer: NSScreen? {
        let pointer = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? main
    }
}
