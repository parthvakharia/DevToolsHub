import AppKit
import DevTools
import SwiftUI

/// Shows text of any size without editing. Long lines wrap on screen only, so copies are exact.
struct LargeTextView: NSViewRepresentable {
    let label: String
    let text: String
    var find = FindHighlight()
    var onFile: ((URL) -> Void)?

    func makeNSView(context: Context) -> LargeTextNSView {
        let view = LargeTextNSView()
        view.setAccessibilityLabel(label)
        return view
    }

    func updateNSView(_ view: LargeTextNSView, context: Context) {
        view.onFile = onFile
        view.show(text)
        view.find = find
    }
}

final class LargeTextNSView: VirtualRowsView {
    var onFile: ((URL) -> Void)? {
        didSet { onFile == nil ? unregisterDraggedTypes() : registerForDraggedTypes([.fileURL]) }
    }

    var find = FindHighlight() {
        didSet {
            guard find != oldValue else { return }
            if find.jump != oldValue.jump { needsJump = true }
            jumpIfReady()
            needsDisplay = true
        }
    }
    private var needsJump = false
    /// Whether `rows` covers the whole text.
    private var isComplete = false

    private var source = TextBytes("")
    private var rows: TextRows?
    private var work: Task<Void, Never>?
    /// The width being worked out, or already used.
    private var columns = 0
    /// Byte positions. The first is where the drag began.
    private var selection = (anchor: 0, head: 0)
    private var dragTimer: Timer?

    private static let cellWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
    private static let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.textColor]

    init() {
        super.init(rowHeight: (Self.font.ascender - Self.font.descender + Self.font.leading).rounded(.up) + 1)
        setAccessibilityElement(true)
        setAccessibilityRole(.textArea)
    }

    override var rowCount: Int { rows?.count ?? 0 }
    private var selected: Range<Int> { min(selection.anchor, selection.head)..<max(selection.anchor, selection.head) }

    func show(_ text: String) {
        guard text != source.text else { return }
        source = TextBytes(text)
        rows = nil
        isComplete = false
        columns = 0
        selection = (0, 0)
        scroll(to: 0)
        wrap()
    }

    override func layout() {
        super.layout()
        wrap()
    }

    /// Splits the text into rows for the current width, in the background.
    private func wrap() {
        let columns = Int((contentWidth - inset.width * 2) / Self.cellWidth)
        guard columns > 0, columns != self.columns else { return }
        self.columns = columns
        work?.cancel()
        let isResizing = rows != nil
        // Show the start right away.
        if !isResizing { rows = try? TextRows(source, columns: columns, limit: 200) }
        work = Task { [weak self, source] in
            if isResizing { try? await Task.sleep(for: .milliseconds(80)) }
            guard !Task.isCancelled,
                  let rows = try? await inBackground({ try TextRows(source, columns: columns) }),
                  !Task.isCancelled, let self else { return }
            let firstByte = self.rows?.rows(from: Int(top), count: 1).first?.range.lowerBound ?? 0
            self.rows = rows
            isComplete = true
            rowsChanged()
            if isResizing { scroll(to: Double(rows.row(containing: firstByte))) }
            jumpIfReady()
        }
        rowsChanged()
    }

    private func jumpIfReady() {
        guard needsJump, isComplete, let rows, let current = find.current, current.upperBound <= source.count else { return }
        needsJump = false
        let row = rows.row(containing: current.lowerBound)
        // Stay put if it's already visible. Otherwise leave some rows above it.
        if !visibleRange.dropFirst().dropLast(2).contains(row) { scroll(to: Double(row) - Double(visibleRange.count) / 3) }
    }

    // MARK: Drawing

    /// A row as drawn, and the byte position of each UTF-16 unit in it.
    @MainActor
    private struct Line {
        var text = ""
        var positions: [Int] = []
        let row: TextRows.Row

        init(_ row: TextRows.Row, _ source: TextBytes) {
            self.row = row
            var position = row.range.lowerBound
            for scalar in source.string(in: row.range).unicodeScalars {
                let shown: String
                switch scalar.value {
                case 0x09: shown = String(repeating: " ", count: TextRows.tabWidth - positions.count % TextRows.tabWidth)
                case ..<0x20, 0x7F: shown = " "
                default: shown = String(scalar)
                }
                text += shown
                positions += repeatElement(position, count: shown.utf16.count)
                position += scalar.utf8.count
            }
            positions.append(position)
        }

        var layout: CTLine {
            CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: LargeTextNSView.attributes))
        }

        func x(of position: Int) -> CGFloat {
            let index = positions.firstIndex { $0 >= position } ?? positions.count - 1
            return CTLineGetOffsetForStringIndex(layout, index, nil)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let rows else { return }
        let first = visibleRange.lowerBound
        let visible = rows.rows(from: first, count: visibleRange.count)
        guard let start = visible.first?.range.lowerBound, let end = visible.last?.range.upperBound else { return }
        let matches = TextSearch.ranges(of: find.query, in: rows.source, touching: start..<end)
        for (offset, row) in visible.enumerated() {
            let line = Line(row, rows.source), y = y(ofRow: first + offset)
            for match in matches where match.overlaps(row.range) {
                let part = match.clamped(to: row.range), x = line.x(of: part.lowerBound)
                (match == find.current ? FindColor.current : FindColor.match).setFill()
                NSRect(x: inset.width + x, y: y, width: line.x(of: part.upperBound) - x, height: rowHeight).fill()
            }
            let marked = selected.clamped(to: row.range.lowerBound..<max(row.next, row.range.lowerBound))
            if !marked.isEmpty {
                let start = line.x(of: marked.lowerBound)
                // A selected line break shows as a little extra.
                let end = line.x(of: min(marked.upperBound, row.range.upperBound))
                    + (marked.upperBound > row.range.upperBound ? Self.cellWidth / 2 : 0)
                (window?.firstResponder === self && window?.isKeyWindow == true
                    ? NSColor.selectedTextBackgroundColor : .unemphasizedSelectedTextBackgroundColor).setFill()
                NSRect(x: inset.width + start, y: y, width: end - start, height: rowHeight).fill()
            }
            (line.text as NSString).draw(at: NSPoint(x: inset.width, y: y), withAttributes: Self.attributes)
        }
    }

    // MARK: Selecting

    private func position(at point: NSPoint) -> Int {
        guard let rows, rows.count > 0 else { return 0 }
        let index = row(atY: point.y)
        if index < 0 { return 0 }
        guard let row = rows.rows(from: index, count: 1).first else { return source.count }
        let line = Line(row, rows.source)
        let character = CTLineGetStringIndexForPosition(line.layout, CGPoint(x: point.x - inset.width, y: 0))
        return character == kCFNotFound ? row.range.lowerBound : line.positions[min(character, line.positions.count - 1)]
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let position = position(at: convert(event.locationInWindow, from: nil))
        if event.clickCount == 2 {
            selectWord(at: position)
        } else {
            selection = event.modifierFlags.contains(.shift) ? (selection.anchor, position) : (position, position)
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        extendSelection()
        guard dragTimer == nil else { return }
        // Keeps scrolling while the pointer is held outside.
        let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.extendSelection() }
        }
        RunLoop.main.add(timer, forMode: .common)
        dragTimer = timer
    }

    override func mouseUp(with event: NSEvent) { stopDragging() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopDragging()
            work?.cancel()
            columns = 0
        } else {
            needsLayout = true
        }
    }

    private func stopDragging() {
        dragTimer?.invalidate()
        dragTimer = nil
    }

    private func extendSelection() {
        guard let window else { return }
        var point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if point.y < 0 || point.y > bounds.height {
            let distance = point.y < 0 ? point.y : point.y - bounds.height
            scroll(to: top + distance / rowHeight)
            point.y = min(max(point.y, inset.height), bounds.height - inset.height)
        }
        selection.head = position(at: point)
        needsDisplay = true
    }

    private func selectWord(at position: Int) {
        selection = source.withBytes { bytes in
            func isWord(_ index: Int) -> Bool {
                let byte = bytes[index]
                return byte >= 0x80 || byte == 0x5F || (0x30...0x39).contains(byte) || (0x41...0x5A).contains(byte & 0xDF)
            }
            var start = position, end = position
            let limit = 10_000
            while start > 0, position - start < limit, isWord(start - 1) { start -= 1 }
            while end < bytes.count, end - position < limit, isWord(end) { end += 1 }
            while start < end, bytes[start] & 0xC0 == 0x80 { start += 1 } // Whole characters only.
            while end < bytes.count, end > start, bytes[end] & 0xC0 == 0x80 { end += 1 }
            return (start, end)
        }
    }

    override func selectAll(_ sender: Any?) {
        selection = (0, source.count)
        needsDisplay = true
    }

    @objc func copy(_ sender: Any?) {
        guard !selected.isEmpty else { return }
        let range = selected, source = source
        Task {
            if let text = try? await inBackground({ range.count == source.count ? source.text : source.string(in: range) }) {
                await copyInBackground(text)
            }
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        let menu = NSMenu()
        menu.addItem(withTitle: "Copy", action: #selector(copy(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Select All", action: #selector(selectAll(_:)), keyEquivalent: "")
        return menu
    }

    override func resetCursorRects() {
        addCursorRect(NSRect(x: 0, y: 0, width: contentWidth, height: bounds.height), cursor: .iBeam)
    }

    /// Only what's on screen: reading out the whole text could take minutes.
    override func accessibilityValue() -> Any? {
        guard let rows else { return nil }
        return rows.rows(from: visibleRange.lowerBound, count: visibleRange.count)
            .map { rows.source.string(in: $0.range) }.joined(separator: "\n")
    }

    // MARK: Dropping files

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        droppedFile(sender) == nil ? [] : .copy
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let file = droppedFile(sender) else { return false }
        onFile?(file)
        return true
    }
}

extension LargeTextNSView: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool { item.action != #selector(copy(_:)) || !selected.isEmpty }
}

@MainActor
func droppedFile(_ sender: any NSDraggingInfo) -> URL? {
    sender.draggingPasteboard.readObjects(
        forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])?.first as? URL
}
