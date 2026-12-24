import AppKit

/// Base for views with millions of equal-height rows. Only the visible ones are ever worked out or drawn.
///
/// `NSScrollView` isn't used because positions get imprecise in views tens of millions of points tall.
@MainActor
class VirtualRowsView: NSView {
    static let font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    let rowHeight: CGFloat
    let inset = NSSize(width: 8, height: 6)

    /// The first visible row. The fraction is how much of it has scrolled away.
    private(set) var top = 0.0
    private let scroller = NSScroller(frame: NSRect(x: 0, y: 0, width: 16, height: 100))

    var rowCount: Int { 0 }

    init(rowHeight: CGFloat) {
        self.rowHeight = rowHeight
        super.init(frame: .zero)
        clipsToBounds = true
        scroller.scrollerStyle = .legacy
        scroller.target = self
        scroller.action = #selector(scrollerMoved)
        addSubview(scroller)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return true
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return true
    }

    /// The part that shows rows, without the scroll bar.
    var contentWidth: CGFloat { max(0, bounds.width - scroller.frame.width) }
    private var visibleRows: Double { max(1, (bounds.height - inset.height * 2) / rowHeight) }
    private var maxTop: Double { max(0, Double(rowCount) - visibleRows) }

    var visibleRange: Range<Int> {
        let first = min(Int(top), rowCount)
        return first..<min(rowCount, first + Int(visibleRows) + 2)
    }

    func y(ofRow row: Int) -> CGFloat { inset.height + (Double(row) - top) * rowHeight }
    func row(atY y: CGFloat) -> Int { Int(((y - inset.height) / rowHeight + top).rounded(.down)) }

    override func layout() {
        super.layout()
        let width = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
        scroller.frame = NSRect(x: bounds.width - width, y: 0, width: width, height: bounds.height)
        rowsChanged()
    }

    /// Call after the number of rows changes.
    func rowsChanged() { scroll(to: top) }

    func scroll(to newTop: Double) {
        top = min(max(0, newTop), maxTop)
        scroller.isEnabled = maxTop > 0
        scroller.knobProportion = min(1, visibleRows / Double(max(rowCount, 1)))
        scroller.doubleValue = maxTop > 0 ? top / maxTop : 0
        needsDisplay = true
    }

    func scrollToShow(_ row: Int) {
        if Double(row) < top {
            scroll(to: Double(row))
        } else if Double(row + 1) > top + visibleRows {
            scroll(to: Double(row + 1) - visibleRows)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let distance = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / rowHeight : event.scrollingDeltaY * 3
        if distance != 0 { scroll(to: top - distance) }
    }

    @objc private func scrollerMoved() {
        switch scroller.hitPart {
        case .decrementPage: scroll(to: top - visibleRows)
        case .incrementPage: scroll(to: top + visibleRows)
        default: scroll(to: scroller.doubleValue * maxTop)
        }
    }

    override func keyDown(with event: NSEvent) { interpretKeyEvents([event]) }
    override func scrollPageUp(_ sender: Any?) { scroll(to: top - visibleRows) }
    override func scrollPageDown(_ sender: Any?) { scroll(to: top + visibleRows) }
    override func pageUp(_ sender: Any?) { scrollPageUp(sender) }
    override func pageDown(_ sender: Any?) { scrollPageDown(sender) }
    override func scrollToBeginningOfDocument(_ sender: Any?) { scroll(to: 0) }
    override func scrollToEndOfDocument(_ sender: Any?) { scroll(to: maxTop) }
    override func moveToBeginningOfDocument(_ sender: Any?) { scroll(to: 0) }
    override func moveToEndOfDocument(_ sender: Any?) { scroll(to: maxTop) }
    override func moveUp(_ sender: Any?) { scroll(to: top - 1) }
    override func moveDown(_ sender: Any?) { scroll(to: top + 1) }

    /// Called for each visible row.
    func drawRow(_ row: Int, at y: CGFloat) {}

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        for row in visibleRange { drawRow(row, at: y(ofRow: row)) }
    }
}
