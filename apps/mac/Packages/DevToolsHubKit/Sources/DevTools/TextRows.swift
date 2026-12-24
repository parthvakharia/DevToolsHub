/// Splits text into rows that fit a width, for showing very large text. The text itself isn't changed.
///
/// Remembers only where about every 4 KB starts, and works out the rows in between when asked.
public struct TextRows: Sendable {
    public struct Row: Equatable, Sendable {
        /// Byte positions, without the line break.
        public let range: Range<Int>
        public let next: Int
    }

    private struct Mark { let row: Int, offset: Int }
    private static let markDistance = 4096
    public static let tabWidth = 4

    public let source: TextBytes
    public let columns: Int
    public private(set) var count = 0
    private var marks: [Mark] = []

    /// Reads the whole text unless `limit` is given, so call it away from the main thread.
    public init(_ source: TextBytes, columns: Int, limit: Int = .max) throws {
        self.source = source
        self.columns = max(columns, 4)
        let width = self.columns
        (marks, count) = try source.withBytes { bytes in
            var marks = [Mark(row: 0, offset: 0)]
            var row = 0, offset = 0
            var nextPause = 1 << 20
            while row < limit {
                if offset - marks[marks.count - 1].offset >= Self.markDistance { marks.append(Mark(row: row, offset: offset)) }
                if offset >= nextPause {
                    try Task.checkCancellation()
                    nextPause = offset + 1 << 20
                }
                let (_, next) = Self.endOfRow(bytes, from: offset, columns: width)
                row += 1
                guard let next else { break }
                offset = next
            }
            return (marks, row)
        }
    }

    /// Rows one after another, starting at `first`.
    public func rows(from first: Int, count wanted: Int) -> [Row] {
        guard first >= 0, first < count else { return [] }
        let mark = lastMark { $0.row <= first }
        return source.withBytes { bytes in
            var result: [Row] = []
            var row = mark.row, offset = mark.offset
            while row < min(count, first + wanted) {
                let (end, next) = Self.endOfRow(bytes, from: offset, columns: columns)
                if row >= first { result.append(Row(range: offset..<end, next: next ?? end)) }
                guard let next else { break }
                offset = next
                row += 1
            }
            return result
        }
    }

    /// The row that contains a byte position.
    public func row(containing position: Int) -> Int {
        let mark = lastMark { $0.offset <= position }
        return source.withBytes { bytes in
            var row = mark.row, offset = mark.offset
            while let next = Self.endOfRow(bytes, from: offset, columns: columns).next, next <= position, row + 1 < count {
                offset = next
                row += 1
            }
            return row
        }
    }

    private func lastMark(where matches: (Mark) -> Bool) -> Mark {
        var low = 0, high = marks.count
        while low < high {
            let middle = (low + high) / 2
            if matches(marks[middle]) { low = middle + 1 } else { high = middle }
        }
        return marks[max(low - 1, 0)]
    }

    /// `next` is nil for the last row.
    private static func endOfRow(
        _ bytes: UnsafeBufferPointer<UInt8>, from start: Int, columns: Int
    ) -> (end: Int, next: Int?) {
        var index = start
        var used = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0x0A { return (index, index + 1) }
            if byte == 0x0D, index + 1 < bytes.count, bytes[index + 1] == 0x0A { return (index, index + 2) }
            let (cells, length) = width(of: bytes, at: index, column: used)
            if used + cells > columns, used > 0 { return (index, index) }
            used += cells
            index += length
        }
        return (index, nil)
    }

    /// How many columns a character takes and how many bytes it is.
    @inline(__always)
    private static func width(of bytes: UnsafeBufferPointer<UInt8>, at index: Int, column: Int) -> (cells: Int, length: Int) {
        let byte = bytes[index]
        if byte < 0x80 { return (byte == 0x09 ? tabWidth - column % tabWidth : 1, 1) }
        let length = min(byte >= 0xF0 ? 4 : byte >= 0xE0 ? 3 : 2, bytes.count - index)
        // Accents belong to the letter before them, so they take no space of their own.
        if byte == 0xCC || byte == 0xCD && length == 2 && bytes[index + 1] < 0xB0 { return (0, length) }
        // Chinese, Japanese, Korean, symbols and emoji are up to twice as wide.
        return (length >= 3 ? 2 : 1, length)
    }
}
