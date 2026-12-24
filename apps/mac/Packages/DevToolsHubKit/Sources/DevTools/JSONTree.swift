/// The rows of a JSON tree, for very large documents.
///
/// Reads straight from the text. Nothing is stored for a closed item. For an open one, only its
/// number of children and where about every 1 KB of them starts are kept.
public struct JSONTree: Sendable {
    public enum Kind: Sendable { case object, array, string, number, boolean, null }

    /// Where an item is: its number within each parent, from the top. The whole document is [].
    public typealias Path = [Int]

    public struct Row: Equatable, Sendable {
        public let path: Path
        /// As written, with its quotes. Nil for array items and the whole document.
        public let key: Range<Int>?
        /// The item's number, when its parent is an array.
        public let arrayIndex: Int?
        /// Where the value starts.
        public let value: Int
        public let kind: Kind
        /// Nil while closed.
        public let childCount: Int?

        public var canOpen: Bool { kind == .object || kind == .array }
        public var isOpen: Bool { childCount != nil }
    }

    /// The children of an open item. Made by `scan`, away from the main thread.
    public struct Children: Sendable {
        fileprivate struct Mark { let child: Int, offset: Int }
        fileprivate static let markDistance = 1024
        fileprivate let start: Int
        fileprivate let isObject: Bool
        fileprivate let count: Int
        fileprivate let marks: [Mark]
    }

    private struct Open: Sendable {
        let children: Children
        /// In order. Only people open these, so there are few.
        var open: [(child: Int, node: Open)] = []
        var rowCount: Int

        init(_ children: Children) {
            self.children = children
            rowCount = children.count
        }
    }

    public let source: TextBytes
    private let rootStart: Int
    private var root: Open?

    public var rowCount: Int { 1 + (root?.rowCount ?? 0) }

    /// Checks the text and opens the first level. Reads all of it, so call it away from the main thread.
    public init(_ text: String) throws {
        source = TextBytes(text)
        rootStart = try source.withBytes { bytes in
            try JSONChecker.check(bytes)
            return Self.skipSpace(bytes, from: JSONChecker.start(of: bytes))
        }
        if let children = try scan(rootRow) { root = Open(children) }
    }

    // MARK: Opening and closing

    /// Finds an item's children. Can read a lot of text, so call it away from the main thread.
    public func scan(_ row: Row) throws -> Children? {
        guard row.canOpen else { return nil }
        return try source.withBytes { bytes in
            let isObject = row.kind == .object
            var marks: [Children.Mark] = []
            var count = 0
            var index = Self.skipSpace(bytes, from: row.value + 1)
            var nextPause = index
            while index < bytes.count, bytes[index] != UInt8(ascii: "}"), bytes[index] != UInt8(ascii: "]") {
                if index >= nextPause {
                    try Task.checkCancellation()
                    nextPause = index + 1 << 20
                }
                if marks.isEmpty || index - marks[marks.count - 1].offset >= Children.markDistance {
                    marks.append(Children.Mark(child: count, offset: index))
                }
                count += 1
                index = try Self.nextChild(bytes, after: index, isObject: isObject)
            }
            return Children(start: row.value, isObject: isObject, count: count, marks: marks)
        }
    }

    public mutating func open(_ path: Path, _ children: Children) {
        if path.isEmpty {
            if root == nil { root = Open(children) }
            return
        }
        guard root != nil else { return }
        _ = Self.change(&root!, path[...]) { parent, child in
            guard !parent.open.contains(where: { $0.child == child }) else { return 0 }
            let position = parent.open.firstIndex { $0.child > child } ?? parent.open.count
            parent.open.insert((child, Open(children)), at: position)
            return children.count
        }
    }

    /// Also closes everything inside.
    public mutating func close(_ path: Path) {
        if path.isEmpty {
            root = nil
            return
        }
        guard root != nil else { return }
        _ = Self.change(&root!, path[...]) { parent, child in
            guard let position = parent.open.firstIndex(where: { $0.child == child }) else { return 0 }
            return -parent.open.remove(at: position).node.rowCount
        }
    }

    /// Finds the item at a byte position, and the children of everything around it that's closed.
    /// Can read a lot of text, so call it away from the main thread.
    public func locate(_ position: Int) throws -> (path: Path, toOpen: [(path: Path, children: Children)]) {
        var path: Path = []
        var toOpen: [(Path, Children)] = []
        var row = rootRow
        var node = root
        while row.canOpen {
            let children: Children
            if let node {
                children = node.children
            } else if let found = try scan(row) {
                children = found
                toOpen.append((path, found))
            } else { break }
            guard let child = try source.withBytes({ try Self.child(at: position, of: children, $0) }) else { break }
            path.append(child)
            node = node?.open.first { $0.child == child }?.node
            row = source.withBytes { makeRow($0, parent: Open(children), path: path, childCount: nil) }
            if position < row.value { break } // In the key.
        }
        return (path, toOpen)
    }

    /// Nil when the position isn't in any child, such as at the closing bracket.
    private static func child(at position: Int, of children: Children, _ bytes: UnsafeBufferPointer<UInt8>) throws -> Int? {
        guard let first = children.marks.first, position >= first.offset else { return nil }
        var low = 0, high = children.marks.count
        while low < high {
            let middle = (low + high) / 2
            if children.marks[middle].offset <= position { low = middle + 1 } else { high = middle }
        }
        var child = children.marks[low - 1].child, offset = children.marks[low - 1].offset
        while true {
            let next = try nextChild(bytes, after: offset, isObject: children.isObject)
            if child + 1 == children.count { return position < next ? child : nil }
            if position < next { return child }
            child += 1
            offset = next
        }
    }

    /// Makes a change to the last item in `path` and updates the row count of everything around it.
    private static func change(_ node: inout Open, _ path: ArraySlice<Int>, _ edit: (inout Open, Int) -> Int) -> Int {
        guard let child = path.first else { return 0 }
        let difference: Int
        if path.count == 1 {
            difference = edit(&node, child)
        } else if let position = node.open.firstIndex(where: { $0.child == child }) {
            difference = change(&node.open[position].node, path.dropFirst(), edit)
        } else {
            difference = 0
        }
        node.rowCount += difference
        return difference
    }

    // MARK: Rows

    public func row(at index: Int) -> Row? {
        guard index >= 0, index < rowCount else { return nil }
        guard index > 0, let root else { return rootRow }
        return source.withBytes { bytes in
            var node = root
            var path: Path = []
            var rest = index - 1 // Rows still to pass inside `node`.
            while true {
                var child = rest // Right if nothing before it is open.
                var inside: Open?
                var passed = 0
                for (position, open) in node.open {
                    let row = position + passed
                    if rest <= row { break }
                    if rest <= row + open.rowCount {
                        inside = open
                        child = position
                        rest -= row + 1
                        break
                    }
                    passed += open.rowCount
                    child = rest - passed
                }
                path.append(child)
                guard let inside else {
                    return makeRow(bytes, parent: node, path: path, childCount: node.open.first { $0.child == child }?.node.children.count)
                }
                node = inside
            }
        }
    }

    /// The row an item is on. Nil if something around it is closed.
    public func index(of path: Path) -> Int? {
        guard var node = root else { return path.isEmpty ? 0 : nil }
        var index = 0
        for (level, child) in path.enumerated() {
            index += 1 + child + node.open.prefix { $0.child < child }.reduce(0) { $0 + $1.node.rowCount }
            guard level < path.count - 1 else { break }
            guard let next = node.open.first(where: { $0.child == child }) else { return nil }
            node = next.node
        }
        return index
    }

    private var rootRow: Row {
        Row(path: [], key: nil, arrayIndex: nil, value: rootStart,
            kind: source.withBytes { Self.kind($0[rootStart]) }, childCount: root?.children.count)
    }

    private func makeRow(_ bytes: UnsafeBufferPointer<UInt8>, parent: Open, path: Path, childCount: Int?) -> Row {
        let children = parent.children, child = path[path.count - 1]
        var low = 0, high = children.marks.count
        while low < high {
            let middle = (low + high) / 2
            if children.marks[middle].child <= child { low = middle + 1 } else { high = middle }
        }
        let mark = children.marks[low - 1]
        var offset = mark.offset
        for _ in mark.child..<child {
            offset = (try? Self.nextChild(bytes, after: offset, isObject: children.isObject)) ?? offset
        }
        let keyEnd = children.isObject ? JSONChecker.endOfString(bytes, from: offset) : offset
        let value = children.isObject ? Self.valueStart(bytes, afterKey: keyEnd) : offset
        return Row(
            path: path, key: children.isObject ? offset..<keyEnd : nil, arrayIndex: children.isObject ? nil : child,
            value: value, kind: Self.kind(bytes[value]), childCount: childCount)
    }

    // MARK: Text

    /// The start of a key or simple value, as written. Long ones are cut short.
    public func preview(_ range: Range<Int>, limit: Int = 600) -> String {
        guard range.count > limit else { return source.string(in: range) }
        let end = source.withBytes { bytes in
            var end = range.lowerBound + limit
            while bytes[end] & 0xC0 == 0x80 { end -= 1 } // Don't cut a character in half.
            return end
        }
        return source.string(in: range.lowerBound..<end) + "…"
    }

    /// The start of a simple value, reading no more than needed.
    public func valuePreview(_ row: Row, limit: Int = 600) -> String {
        let end = source.withBytes { bytes in
            var end = row.value
            let last = min(bytes.count, row.value + limit + 1)
            if row.kind == .string {
                end += 1
                while end < last, bytes[end] != UInt8(ascii: "\"") { end += bytes[end] == UInt8(ascii: "\\") ? 2 : 1 }
                end = min(end + 1, bytes.count)
            } else {
                while end < last, !Self.endsValue(bytes[end]) { end += 1 }
            }
            return end
        }
        return preview(row.value..<end, limit: limit)
    }

    /// The whole value as written. Can be most of the document, so call it away from the main thread.
    public func valueText(_ row: Row) throws -> String {
        let end = try source.withBytes { try Self.endOfValue($0, from: row.value) }
        return source.string(in: row.value..<end)
    }

    /// Where the row is, in the form many tools use: $.users[0]["first name"].
    public func pathText(_ row: Row) -> String {
        var text = "$"
        for length in 1..<max(row.path.count + 1, 1) {
            guard let index = index(of: Array(row.path.prefix(length))), let part = self.row(at: index) else { break }
            if let key = part.key {
                let quoted = source.string(in: key)
                let name = quoted.dropFirst().dropLast()
                let isPlain = name.unicodeScalars.first.map { !("0"..."9").contains($0) } ?? false
                    && name.unicodeScalars.allSatisfy { $0 == "_" || $0.isASCII && $0.properties.isAlphabetic || ("0"..."9").contains($0) }
                text += isPlain ? ".\(name)" : "[\(quoted)]"
            } else if let number = part.arrayIndex {
                text += "[\(number)]"
            }
        }
        return text
    }

    // MARK: Reading checked JSON

    private static func kind(_ byte: UInt8) -> Kind {
        switch byte {
        case UInt8(ascii: "{"): .object
        case UInt8(ascii: "["): .array
        case UInt8(ascii: "\""): .string
        case UInt8(ascii: "t"), UInt8(ascii: "f"): .boolean
        case UInt8(ascii: "n"): .null
        default: .number
        }
    }

    private static func endsValue(_ byte: UInt8) -> Bool {
        byte.isJSONSpace || byte == UInt8(ascii: ",") || byte == UInt8(ascii: "}") || byte == UInt8(ascii: "]")
    }

    @inline(__always)
    private static func skipSpace(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int {
        var index = start
        while index < bytes.count, bytes[index].isJSONSpace { index += 1 }
        return index
    }

    private static func valueStart(_ bytes: UnsafeBufferPointer<UInt8>, afterKey end: Int) -> Int {
        skipSpace(bytes, from: skipSpace(bytes, from: end) + 1) // + 1 for the colon.
    }

    /// Where the next child starts, or the parent's closing bracket.
    private static func nextChild(_ bytes: UnsafeBufferPointer<UInt8>, after start: Int, isObject: Bool) throws -> Int {
        let value = isObject ? valueStart(bytes, afterKey: JSONChecker.endOfString(bytes, from: start)) : start
        let end = skipSpace(bytes, from: try endOfValue(bytes, from: value))
        return end < bytes.count && bytes[end] == UInt8(ascii: ",") ? skipSpace(bytes, from: end + 1) : end
    }

    private static func endOfValue(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) throws -> Int {
        var index = start
        switch kind(bytes[start]) {
        case .string: return JSONChecker.endOfString(bytes, from: start)
        case .object, .array:
            var depth = 0
            var nextPause = start + 1 << 20
            repeat {
                if index >= nextPause {
                    try Task.checkCancellation()
                    nextPause = index + 1 << 20
                }
                switch bytes[index] {
                case UInt8(ascii: "\""):
                    index = JSONChecker.endOfString(bytes, from: index)
                    continue
                case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
                case UInt8(ascii: "}"), UInt8(ascii: "]"): depth -= 1
                default: break
                }
                index += 1
            } while depth > 0 && index < bytes.count
            return index
        default:
            while index < bytes.count, !endsValue(bytes[index]) { index += 1 }
            return index
        }
    }
}
