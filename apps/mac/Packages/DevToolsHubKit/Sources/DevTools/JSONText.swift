import Foundation

/// Reformats JSON without rebuilding it, so key order, large numbers and escapes stay as written.
/// Works straight on the text's bytes: apart from the result, it needs almost no extra memory.
public enum JSONText {
    public static func format(_ text: String, indent: String = "  ") throws -> String {
        try rewrite(text, indent: indent)
    }

    public static func minify(_ text: String) throws -> String {
        try rewrite(text, indent: nil)
    }

    private static func rewrite(_ text: String, indent: String?) throws -> String {
        let source = TextBytes(text)
        return try source.withBytes { bytes in
            try JSONChecker.check(bytes)
            let indent = indent.map { Array($0.utf8) }
            // Measure first, so the result is allocated once at its exact size.
            let size = try write(bytes, indent: indent, to: nil)
            return try String(unsafeUninitializedCapacity: size) { try write(bytes, indent: indent, to: $0.baseAddress) }
        }
    }

    /// Writes checked JSON to `output` and returns its size. Without an output, it only measures.
    private static func write(
        _ bytes: UnsafeBufferPointer<UInt8>, indent: [UInt8]?, to output: UnsafeMutablePointer<UInt8>?
    ) throws -> Int {
        var size = 0
        var depth = 0
        var justOpened = false

        func put(_ byte: UInt8) {
            if let output { output[size] = byte }
            size += 1
        }
        func newLine() {
            guard let indent else { return }
            put(UInt8(ascii: "\n"))
            for _ in 0..<depth { for byte in indent { put(byte) } }
        }

        var index = JSONChecker.start(of: bytes)
        var nextPause = index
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
            if byte == UInt8(ascii: "}") || byte == UInt8(ascii: "]") {
                depth -= 1
                if !justOpened { newLine() } // Keeps {} and [] on one line.
                justOpened = false
                put(byte)
                index += 1
                continue
            }
            if justOpened { newLine() }
            justOpened = false
            switch byte {
            case UInt8(ascii: "\""):
                let end = JSONChecker.endOfString(bytes, from: index)
                if let output { (output + size).update(from: bytes.baseAddress! + index, count: end - index) }
                size += end - index
                index = end
                continue
            case UInt8(ascii: "{"), UInt8(ascii: "["):
                put(byte)
                depth += 1
                justOpened = true
            case UInt8(ascii: ","):
                put(byte)
                newLine()
            case UInt8(ascii: ":"):
                put(byte)
                if indent != nil { put(0x20) }
            default: put(byte)
            }
            index += 1
        }
        return size
    }
}
