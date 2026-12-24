/// Checks JSON against the standard (RFC 8259) without building any objects.
enum JSONChecker {
    static let depthLimit = 512

    private enum Expected { case value, valueOrEnd, key, keyOrEnd, colon, commaOrEnd, nothing }

    /// Skips the invisible mark some Windows apps put at the start of a file.
    static func start(of bytes: UnsafeBufferPointer<UInt8>) -> Int {
        bytes.count >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF ? 3 : 0
    }

    static func check(_ bytes: UnsafeBufferPointer<UInt8>) throws {
        var index = start(of: bytes)
        var nextPause = index
        var expected = Expected.value
        var isObject: [Bool] = [] // One entry for each open { or [.

        while index < bytes.count {
            if index >= nextPause {
                try Task.checkCancellation()
                nextPause = index + 1 << 20
            }
            let byte = bytes[index]
            if byte.isJSONSpace {
                index += 1
                continue
            }
            switch expected {
            case .value, .valueOrEnd:
                if byte == UInt8(ascii: "]") {
                    guard expected == .valueOrEnd else { throw error("Remove the comma before ].", bytes, index) }
                    isObject.removeLast()
                    expected = isObject.isEmpty ? .nothing : .commaOrEnd
                    index += 1
                } else if byte == UInt8(ascii: "{") || byte == UInt8(ascii: "[") {
                    guard isObject.count < depthLimit else {
                        throw error("It’s nested more than \(depthLimit) levels deep.", bytes, index)
                    }
                    isObject.append(byte == UInt8(ascii: "{"))
                    expected = byte == UInt8(ascii: "{") ? .keyOrEnd : .valueOrEnd
                    index += 1
                } else {
                    index = try checkSimpleValue(bytes, from: index)
                    expected = isObject.isEmpty ? .nothing : .commaOrEnd
                }
            case .key, .keyOrEnd:
                if byte == UInt8(ascii: "}") {
                    guard expected == .keyOrEnd else { throw error("Remove the comma before }.", bytes, index) }
                    isObject.removeLast()
                    expected = isObject.isEmpty ? .nothing : .commaOrEnd
                    index += 1
                } else {
                    guard byte == UInt8(ascii: "\"") else { throw error("A key in double quotes should be here.", bytes, index) }
                    index = try checkString(bytes, from: index)
                    expected = .colon
                }
            case .colon:
                guard byte == UInt8(ascii: ":") else { throw error("A : is missing after the key.", bytes, index) }
                expected = .value
                index += 1
            case .commaOrEnd:
                let isInObject = isObject[isObject.count - 1]
                if byte == UInt8(ascii: ",") {
                    expected = isInObject ? .key : .value
                } else if byte == (isInObject ? UInt8(ascii: "}") : UInt8(ascii: "]")) {
                    isObject.removeLast()
                    if isObject.isEmpty { expected = .nothing }
                } else {
                    throw error("A comma or \(isInObject ? "}" : "]") should be here.", bytes, index)
                }
                index += 1
            case .nothing:
                throw error("There’s extra text after the end.", bytes, index)
            }
        }
        guard expected == .nothing else { throw error("It ends too early.", bytes, index) }
    }

    /// The position after a string's closing quote. Only for JSON that's already checked.
    @inline(__always)
    static func endOfString(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int {
        var index = start + 1
        while index < bytes.count, bytes[index] != UInt8(ascii: "\"") {
            index += bytes[index] == UInt8(ascii: "\\") ? 2 : 1
        }
        return min(index + 1, bytes.count)
    }

    private static func checkString(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) throws -> Int {
        var index = start + 1
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "\"") { return index + 1 }
            if byte < 0x20 { throw error("Line breaks and tabs in text must be written as \\n and \\t.", bytes, index) }
            if byte == UInt8(ascii: "\\") {
                index += 1
                guard index < bytes.count else { break }
                switch bytes[index] {
                case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"), UInt8(ascii: "b"),
                     UInt8(ascii: "f"), UInt8(ascii: "n"), UInt8(ascii: "r"), UInt8(ascii: "t"): break
                case UInt8(ascii: "u"):
                    guard index + 4 < bytes.count, (1...4).allSatisfy({ bytes[index + $0].isHexDigit }) else {
                        throw error("\\u needs four hex digits after it.", bytes, index)
                    }
                    index += 4
                default: throw error("This \\ isn’t followed by a valid escape.", bytes, index)
                }
            }
            index += 1
        }
        throw error("This text has no closing quote.", bytes, start)
    }

    private static func checkSimpleValue(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) throws -> Int {
        func has(_ word: StaticString) -> Bool {
            let count = word.utf8CodeUnitCount
            return start + count <= bytes.count && (0..<count).allSatisfy { bytes[start + $0] == word.utf8Start[$0] }
        }
        switch bytes[start] {
        case UInt8(ascii: "\""): return try checkString(bytes, from: start)
        case UInt8(ascii: "t") where has("true"): return start + 4
        case UInt8(ascii: "n") where has("null"): return start + 4
        case UInt8(ascii: "f") where has("false"): return start + 5
        case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"): break
        default: throw error("A value should be here.", bytes, start)
        }

        var index = start
        func skipDigits() throws {
            let first = index
            while index < bytes.count, bytes[index].isDigit { index += 1 }
            if index == first { throw error("This number isn’t complete.", bytes, start) }
        }
        if bytes[index] == UInt8(ascii: "-") { index += 1 }
        let firstDigit = index
        try skipDigits()
        if bytes[firstDigit] == UInt8(ascii: "0"), index > firstDigit + 1 {
            throw error("Numbers can’t start with an extra 0.", bytes, start)
        }
        if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
            index += 1
            try skipDigits()
        }
        if index < bytes.count, bytes[index] | 0x20 == UInt8(ascii: "e") {
            index += 1
            if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") { index += 1 }
            try skipDigits()
        }
        return index
    }

    private static func error(_ reason: String, _ bytes: UnsafeBufferPointer<UInt8>, _ position: Int) -> ToolError {
        var line = 1, column = 1
        for index in start(of: bytes)..<max(start(of: bytes), position) {
            if bytes[index] == UInt8(ascii: "\n") {
                line += 1
                column = 1
            } else if bytes[index] & 0xC0 != 0x80 { // Count characters, not bytes.
                column += 1
            }
        }
        return ToolError("Invalid JSON near line \(line), column \(column). \(reason)")
    }
}

extension UInt8 {
    var isJSONSpace: Bool { self == 0x20 || self == 0x0A || self == 0x0D || self == 0x09 }
    var isDigit: Bool { (0x30...0x39).contains(self) }
    var isHexDigit: Bool { isDigit || (0x41...0x46).contains(self & 0xDF) }
}
