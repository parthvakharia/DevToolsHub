/// Helpers shared by the XML, HTML and CSS code, which all work on raw UTF-8 for speed.
typealias Bytes = [UInt8]

extension UInt8 {
    var isSpace: Bool { self == 0x20 || (0x09...0x0D).contains(self) }
    var isQuote: Bool { self == UInt8(ascii: "\"") || self == UInt8(ascii: "'") }
    var isLetter: Bool { (0x41...0x5A).contains(self) || (0x61...0x7A).contains(self) }
}

extension Array where Element == UInt8 {
    func has(_ text: StaticString, at index: Int) -> Bool {
        let count = text.utf8CodeUnitCount
        guard index >= 0, index + count <= self.count else { return false }
        return (0..<count).allSatisfy { self[index + $0] == text.utf8Start[$0] }
    }

    /// The position just after the next `text`, or the end if there isn't one.
    func end(of text: StaticString, from start: Int) -> Int {
        var index = start
        while index < count {
            if has(text, at: index) { return index + text.utf8CodeUnitCount }
            index += 1
        }
        return count
    }

    /// The position just after a tag's closing >, ignoring any > inside quotes.
    func endOfTag(from start: Int) -> Int {
        var quote: UInt8?
        for index in start..<count {
            let byte = self[index]
            if let open = quote {
                if byte == open { quote = nil }
            } else if byte.isQuote {
                quote = byte
            } else if byte == UInt8(ascii: ">") {
                return index + 1
            }
        }
        return count
    }

    /// A tag with its inner whitespace reduced to single spaces. Quoted values are untouched.
    func tidyTag(_ range: Range<Int>) -> Bytes {
        var output = Bytes()
        var quote: UInt8?
        for index in range {
            let byte = self[index]
            if let open = quote {
                output.append(byte)
                if byte == open { quote = nil }
            } else if byte.isSpace {
                if output.last != 0x20 { output.append(0x20) }
            } else {
                if byte.isQuote { quote = byte }
                if byte == UInt8(ascii: ">"), output.last == 0x20 { output.removeLast() }
                output.append(byte)
            }
        }
        return output
    }

    /// The lowercase tag name starting at `index`.
    func tagName(at index: Int) -> String {
        let name = self[index...].prefix { !$0.isSpace && $0 != UInt8(ascii: ">") && $0 != UInt8(ascii: "/") }
        return String(decoding: name, as: UTF8.self).lowercased()
    }
}
