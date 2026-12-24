import AppKit
import DevTools
import SwiftUI

/// Keeps what's open in a tree while other tools are shown.
@MainActor
final class JSONTreeState {
    var tree: JSONTree
    var selected: JSONTree.Path = []
    var top = 0.0
    init(_ tree: JSONTree) { self.tree = tree }
}

struct JSONTreeView: NSViewRepresentable {
    let state: JSONTreeState
    var find = FindHighlight()

    func makeNSView(context: Context) -> JSONTreeNSView { JSONTreeNSView(state) }
    func updateNSView(_ view: JSONTreeNSView, context: Context) {
        view.show(state)
        view.find = find
    }
}

final class JSONTreeNSView: VirtualRowsView {
    var find = FindHighlight() {
        didSet {
            guard find != oldValue else { return }
            if find.jump != oldValue.jump, let current = find.current { reveal(current.lowerBound) }
            needsDisplay = true
        }
    }
    private var revealing: Task<Void, Never>?

    private var state: JSONTreeState
    private var opening: [JSONTree.Path: Task<Void, Never>] = [:]
    /// How far the rows are scrolled sideways, and how wide the visible ones are.
    private var left = 0.0
    private var widest = 0.0
    private static let indent = 16.0

    init(_ state: JSONTreeState) {
        self.state = state
        super.init(rowHeight: 20)
        setAccessibilityElement(true)
        setAccessibilityRole(.outline)
        setAccessibilityLabel("JSON tree")
    }

    override var rowCount: Int { state.tree.rowCount }

    func show(_ new: JSONTreeState) {
        guard new !== state else { return }
        cancelOpening()
        state = new
        left = 0
        scroll(to: new.top)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { cancelOpening() }
    }

    private var hasRestored = false
    override func layout() {
        super.layout()
        guard !hasRestored, bounds.height > 0 else { return }
        hasRestored = true
        scroll(to: state.top)
    }

    override func scroll(to newTop: Double) {
        super.scroll(to: newTop)
        if hasRestored { state.top = top }
    }

    private func cancelOpening() {
        revealing?.cancel()
        opening.values.forEach { $0.cancel() }
        opening = [:]
    }

    // MARK: Opening and closing

    private func toggle(_ row: JSONTree.Row) {
        if row.isOpen {
            // Keep the selection visible.
            if state.selected.starts(with: row.path) { state.selected = row.path }
            state.tree.close(row.path)
            rowsChanged()
        } else {
            open(row)
        }
    }

    private func open(_ row: JSONTree.Row) {
        guard row.canOpen, !row.isOpen, opening[row.path] == nil else { return }
        let state = state, tree = state.tree
        opening[row.path] = Task { [weak self] in
            let children = try? await inBackground { try tree.scan(row) }
            guard !Task.isCancelled, let self, self.state === state else { return }
            opening[row.path] = nil
            if let children { state.tree.open(row.path, children) }
            rowsChanged()
        }
        needsDisplay = true
    }

    /// Opens what's around a byte position and selects the item there.
    private func reveal(_ position: Int) {
        revealing?.cancel()
        let state = state, tree = state.tree
        revealing = Task { [weak self] in
            guard let (path, toOpen) = try? await inBackground({ try tree.locate(position) }),
                  !Task.isCancelled, let self, self.state === state else { return }
            for item in toOpen { state.tree.open(item.path, item.children) }
            rowsChanged()
            // If something was closed meanwhile, its row is gone.
            if state.tree.index(of: path) != nil { select(path) }
        }
    }

    // MARK: Drawing

    private func depth(_ row: JSONTree.Row) -> Double { Double(row.path.count) * Self.indent }

    override func draw(_ dirtyRect: NSRect) {
        widest = 0
        super.draw(dirtyRect)
    }

    override func drawRow(_ index: Int, at y: CGFloat) {
        guard let row = state.tree.row(at: index) else { return }
        let isSelected = row.path == state.selected
        if isSelected {
            let isActive = window?.firstResponder === self && window?.isKeyWindow == true
            (isActive ? NSColor.controlAccentColor.withAlphaComponent(0.25) : .unemphasizedSelectedContentBackgroundColor).setFill()
            NSRect(x: 0, y: y, width: contentWidth, height: rowHeight).fill()
        }
        let x = inset.width + depth(row) - left
        if row.canOpen {
            let symbol = opening[row.path] != nil ? "…" : row.isOpen ? "▾" : "▸"
            symbol.draw(at: NSPoint(x: x, y: y + 2), withAttributes: [.font: Self.font, .foregroundColor: NSColor.secondaryLabelColor])
        }
        let text = text(row)
        text.draw(at: NSPoint(x: x + Self.indent, y: y + 2))
        widest = max(widest, depth(row) + Self.indent + text.size().width + inset.width * 2)
    }

    private func text(_ row: JSONTree.Row) -> NSAttributedString {
        let text = NSMutableAttributedString()
        func add(_ part: String, _ color: NSColor) {
            text.append(NSAttributedString(string: part, attributes: [.font: Self.font, .foregroundColor: color]))
        }
        /// For text from the document, which search looks through.
        func addFound(_ part: String, _ color: NSColor) {
            let start = text.length
            add(part, color)
            let source = TextBytes(part), isCurrent = row.path == state.selected
            for match in TextSearch.ranges(of: find.query, in: source, touching: 0..<source.count) {
                let range = NSRange(source.text.range(ofBytes: match), in: source.text)
                text.addAttribute(
                    .backgroundColor, value: isCurrent ? FindColor.current : FindColor.match,
                    range: NSRange(location: start + range.location, length: range.length))
            }
        }
        if let key = row.key {
            addFound(state.tree.preview(key), .labelColor)
            add(": ", .secondaryLabelColor)
        } else if let index = row.arrayIndex {
            add("\(index): ", .secondaryLabelColor)
        }
        switch row.kind {
        case .object, .array:
            let isObject = row.kind == .object
            if let count = row.childCount {
                add("\(isObject ? "{}" : "[]") \(count.formatted()) \(isObject ? count == 1 ? "key" : "keys" : count == 1 ? "item" : "items")",
                    .secondaryLabelColor)
            } else {
                add(isObject ? "{…}" : "[…]", .secondaryLabelColor)
            }
        case .string: addFound(state.tree.valuePreview(row), .systemGreen)
        case .number: addFound(state.tree.valuePreview(row), .systemBlue)
        case .boolean: addFound(state.tree.valuePreview(row), .systemOrange)
        case .null: addFound("null", .systemPink)
        }
        return text
    }

    // MARK: Mouse and keyboard

    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
        guard event.scrollingDeltaX != 0, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else { return }
        left = min(max(0, left - event.scrollingDeltaX), max(0, widest - contentWidth))
        needsDisplay = true
    }

    private func clickedRow(_ event: NSEvent) -> (row: JSONTree.Row, x: CGFloat)? {
        let point = convert(event.locationInWindow, from: nil)
        return state.tree.row(at: row(atY: point.y)).map { ($0, point.x) }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard let (row, x) = clickedRow(event) else { return }
        select(row.path)
        let arrow = inset.width + depth(row) - left
        if row.canOpen, event.clickCount == 2 || (arrow - 4..<arrow + Self.indent).contains(x) { toggle(row) }
    }

    private var selectedRow: JSONTree.Row? {
        state.tree.index(of: state.selected).flatMap { state.tree.row(at: $0) }
    }

    private func select(_ path: JSONTree.Path) {
        state.selected = path
        if let index = state.tree.index(of: path) { scrollToShow(index) }
        needsDisplay = true
        NSAccessibility.post(element: self, notification: .valueChanged)
    }

    private func moveSelection(_ step: Int) {
        let index = (state.tree.index(of: state.selected) ?? 0) + step
        if let row = state.tree.row(at: index) { select(row.path) }
    }

    override func moveUp(_ sender: Any?) { moveSelection(-1) }
    override func moveDown(_ sender: Any?) { moveSelection(1) }

    override func moveRight(_ sender: Any?) {
        guard let row = selectedRow, row.canOpen else { return }
        row.isOpen ? moveSelection(row.childCount == 0 ? 0 : 1) : open(row)
    }

    override func moveLeft(_ sender: Any?) {
        guard let row = selectedRow else { return }
        if row.isOpen { toggle(row) } else if !row.path.isEmpty { select(Array(row.path.dropLast())) }
    }

    override func insertNewline(_ sender: Any?) {
        if let row = selectedRow, row.canOpen { toggle(row) }
    }

    // MARK: Copying

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let (row, _) = clickedRow(event) else { return nil }
        window?.makeFirstResponder(self)
        select(row.path)
        let menu = NSMenu()
        menu.addItem(withTitle: "Copy Value", action: #selector(copy(_:)), keyEquivalent: "")
        if row.key != nil { menu.addItem(withTitle: "Copy Key", action: #selector(copyKey), keyEquivalent: "") }
        menu.addItem(withTitle: "Copy Path", action: #selector(copyPath), keyEquivalent: "")
        return menu
    }

    /// Text is copied without quotes and escapes. Everything else is copied as written.
    @objc func copy(_ sender: Any?) {
        guard let row = selectedRow else { return }
        let tree = state.tree
        Task {
            let text = try? await inBackground {
                let text = try tree.valueText(row)
                return row.kind == .string ? Self.plain(text) : text
            }
            if let text { await copyInBackground(text) }
        }
    }

    @objc private func copyKey() {
        if let key = selectedRow?.key { DevToolsHub.copy(Self.plain(state.tree.source.string(in: key))) }
    }

    @objc private func copyPath() {
        if let row = selectedRow { DevToolsHub.copy(state.tree.pathText(row)) }
    }

    private nonisolated static func plain(_ quoted: String) -> String {
        (try? JSONSerialization.jsonObject(with: Data(quoted.utf8), options: .fragmentsAllowed)) as? String ?? quoted
    }

    override func accessibilityValue() -> Any? { selectedRow.map { text($0).string } }
}
