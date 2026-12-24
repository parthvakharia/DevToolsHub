import Foundation

/// Changes only the whitespace between tags. Elements that contain text are copied as they are.
///
/// Works straight on the text's bytes. Besides the result, it keeps only the open tags and one bit
/// for each element.
enum XMLText {
    static func format(_ text: String, indent: String) throws -> String { try rewrite(text, indent: Array(indent.utf8)) }
    static func minify(_ text: String) throws -> String { try rewrite(text, indent: nil) }

    private static func rewrite(_ text: String, indent: [UInt8]?) throws -> String {
        try TextBytes(text).withBytes { bytes in
            try XMLChecker.check(bytes)
            let plan = try plan(bytes)
            // Measure first, so the result is allocated once at its exact size.
            let size = try write(bytes, plan, indent: indent, to: nil)
            return try String(unsafeUninitializedCapacity: size) { try write(bytes, plan, indent: indent, to: $0.baseAddress) }
        }
    }

    // MARK: Finding which elements can be rearranged

    /// One bit for each element that has a closing tag, in order.
    private struct Bits {
        private var words: [UInt64] = []
        private(set) var count = 0

        mutating func append() {
            if count % 64 == 0 { words.append(0) }
            count += 1
        }
        mutating func set(_ index: Int) { words[index / 64] |= 1 << UInt64(index % 64) }
        func isSet(_ index: Int) -> Bool { words[index / 64] >> UInt64(index % 64) & 1 == 1 }
    }

    /// Whitespace can change only inside elements that contain other things but no text. That isn't
    /// known until the element ends, so this has to happen before writing.
    private static func plan(_ bytes: UnsafeBufferPointer<UInt8>) throws -> Bits {
        struct Open { let number: Int; var hasChildren = false; var isFixed: Bool }
        var bits = Bits()
        var open: [Open] = []
        var index = 0
        var pause = Pause()
        while index < bytes.count {
            try pause.check(index)
            let start = index
            let kind = nextPart(bytes, &index)
            let parent = open.count - 1
            switch kind {
            case .open:
                if parent >= 0 { open[parent].hasChildren = true }
                open.append(Open(number: bits.count, isFixed: keepsSpace(bytes, start..<index)))
                bits.append()
            case .close:
                guard let element = open.popLast() else { throw ToolError("Invalid XML.") }
                if element.hasChildren, !element.isFixed { bits.set(element.number) }
            case .text:
                if parent >= 0, !open[parent].isFixed, bytes[start..<index].contains(where: { !$0.isSpace }) {
                    open[parent].isFixed = true
                }
            case .characterData: if parent >= 0 { open[parent].isFixed = true }
            case .empty, .comment, .other: if parent >= 0 { open[parent].hasChildren = true }
            }
        }
        return bits
    }

    /// Whether a tag has xml:space="preserve".
    private static func keepsSpace(_ bytes: UnsafeBufferPointer<UInt8>, _ tag: Range<Int>) -> Bool {
        guard tag.count > 21 else { return false } // Too short to have it.
        let name: StaticString = "xml:space", value: StaticString = "preserve"
        var start = tag.lowerBound
        while let found = memmem(bytes.baseAddress! + start, tag.upperBound - start, name.utf8Start, 9) {
            let position = UnsafeRawPointer(found) - UnsafeRawPointer(bytes.baseAddress!)
            start = position + 9
            var index = start
            func skipSpace() { while index < tag.upperBound, bytes[index].isSpace { index += 1 } }
            guard bytes[position - 1].isSpace else { continue }
            skipSpace()
            guard index < tag.upperBound, bytes[index] == UInt8(ascii: "=") else { continue }
            index += 1
            skipSpace()
            guard index + 9 < tag.upperBound, bytes[index].isQuote, bytes[index + 9].isQuote,
                  has(value, bytes, at: index + 1) else { continue }
            return true
        }
        return false
    }

    // MARK: Writing

    /// Writes to `output` and returns the size. Without an output, it only measures.
    private static func write(
        _ bytes: UnsafeBufferPointer<UInt8>, _ plan: Bits, indent: [UInt8]?, to output: UnsafeMutablePointer<UInt8>?
    ) throws -> Int {
        var size = 0
        var depth = 0
        var element = 0
        var index = 0
        var pause = Pause()

        func put(_ byte: UInt8) {
            if let output { output[size] = byte }
            size += 1
        }
        func copy(_ range: Range<Int>) {
            if let output { (output + size).update(from: bytes.baseAddress! + range.lowerBound, count: range.count) }
            size += range.count
        }
        func newLine() {
            guard let indent, size > 0 else { return }
            put(UInt8(ascii: "\n"))
            for _ in 0..<depth { for byte in indent { put(byte) } }
        }
        /// Reduces the space inside a tag to single spaces. Quoted values are untouched.
        func tidy(_ range: Range<Int>) {
            var quote: UInt8?
            var hasSpace = false
            for position in range {
                let byte = bytes[position]
                if let open = quote {
                    put(byte)
                    if byte == open { quote = nil }
                } else if byte.isSpace {
                    hasSpace = true
                } else {
                    if hasSpace, byte != UInt8(ascii: ">") { put(0x20) }
                    hasSpace = false
                    if byte.isQuote { quote = byte }
                    put(byte)
                }
            }
        }

        while index < bytes.count {
            try pause.check(index)
            let start = index
            switch nextPart(bytes, &index) {
            case .text: break // Only whitespace gets here.
            case .open:
                newLine()
                let canRearrange = plan.isSet(element)
                element += 1
                if canRearrange {
                    tidy(start..<index)
                    depth += 1
                } else {
                    var level = 1
                    while level > 0, index < bytes.count {
                        try pause.check(index)
                        switch nextPart(bytes, &index) {
                        case .open:
                            level += 1
                            element += 1
                        case .close: level -= 1
                        default: break
                        }
                    }
                    copy(start..<index)
                }
            case .close:
                depth -= 1
                newLine()
                tidy(start..<index)
            case .empty:
                newLine()
                tidy(start..<index)
            case .comment:
                guard indent != nil else { break } // Minifying removes these.
                newLine()
                copy(start..<index)
            case .characterData, .other:
                newLine()
                copy(start..<index)
            }
        }
        if indent != nil { put(UInt8(ascii: "\n")) }
        return size
    }

    // MARK: Reading checked XML

    private enum Part { case open, close, empty, comment, characterData, text, other }

    /// Moves `index` past the next tag, comment or piece of text.
    @inline(__always)
    private static func nextPart(_ bytes: UnsafeBufferPointer<UInt8>, _ index: inout Int) -> Part {
        let start = index
        guard bytes[start] == UInt8(ascii: "<") else {
            let next = memchr(bytes.baseAddress! + start, Int32(UInt8(ascii: "<")), bytes.count - start)
            index = next.map { UnsafeRawPointer($0) - UnsafeRawPointer(bytes.baseAddress!) } ?? bytes.count
            return .text
        }
        switch start + 1 < bytes.count ? bytes[start + 1] : 0 {
        case UInt8(ascii: "/"):
            index = endOfTag(bytes, from: start)
            return .close
        case UInt8(ascii: "?"):
            index = end(of: "?>", bytes, from: start)
            return .other
        case UInt8(ascii: "!"):
            if has("<!--", bytes, at: start) {
                index = end(of: "-->", bytes, from: start + 4)
                return .comment
            }
            if has("<![CDATA[", bytes, at: start) {
                index = end(of: "]]>", bytes, from: start)
                return .characterData
            }
            index = endOfDoctype(bytes, from: start)
            return .other
        default:
            index = endOfTag(bytes, from: start)
            return bytes[index - 2] == UInt8(ascii: "/") ? .empty : .open
        }
    }

    private static func has(_ text: StaticString, _ bytes: UnsafeBufferPointer<UInt8>, at index: Int) -> Bool {
        let count = text.utf8CodeUnitCount
        return index + count <= bytes.count && memcmp(bytes.baseAddress! + index, text.utf8Start, count) == 0
    }

    private static func end(of text: StaticString, _ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int {
        let count = text.utf8CodeUnitCount
        guard let found = memmem(bytes.baseAddress! + start, bytes.count - start, text.utf8Start, count) else { return bytes.count }
        return UnsafeRawPointer(found) - UnsafeRawPointer(bytes.baseAddress!) + count
    }

    /// Ignores any > inside quotes.
    @inline(__always)
    private static func endOfTag(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int {
        var quote: UInt8 = 0
        var index = start
        while index < bytes.count {
            let byte = bytes[index]
            index += 1
            if quote != 0 {
                if byte == quote { quote = 0 }
            } else if byte == UInt8(ascii: ">") {
                return index
            } else if byte.isQuote {
                quote = byte
            }
        }
        return index
    }

    /// A DOCTYPE can contain its own declarations inside [ ].
    private static func endOfDoctype(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int {
        var index = start
        var quote: UInt8?
        var brackets = 0
        while index < bytes.count {
            let byte = bytes[index]
            if let open = quote {
                if byte == open { quote = nil }
            } else if has("<!--", bytes, at: index) {
                index = end(of: "-->", bytes, from: index + 4)
                continue
            } else if byte.isQuote {
                quote = byte
            } else if byte == UInt8(ascii: "[") {
                brackets += 1
            } else if byte == UInt8(ascii: "]") {
                brackets -= 1
            } else if byte == UInt8(ascii: ">"), brackets <= 0 {
                return index + 1
            }
            index += 1
        }
        return index
    }
}

/// Checks about every megabyte whether the work was canceled.
struct Pause {
    private var next = 0
    mutating func check(_ position: Int) throws {
        guard position >= next else { return }
        try Task.checkCancellation()
        next = position + 1 << 20
    }
}
