import Foundation

/// Direct access to a text's UTF-8 bytes. Shares the text's storage instead of copying it.
public struct TextBytes: Sendable {
    public let text: String

    public init(_ text: String) {
        var text = text
        text.makeContiguousUTF8() // Does nothing unless the text came from an older macOS API.
        self.text = text
    }

    public var count: Int { text.utf8.count }

    /// Whether a normal text box would be slow. macOS lays out a whole line at once, so one very long
    /// line is as bad as a lot of text.
    public var isLarge: Bool {
        guard count > Self.longLine else { return false }
        guard count <= Self.largeText else { return true }
        return withBytes { bytes in
            guard let base = bytes.baseAddress else { return false }
            var start = 0
            while bytes.count - start > Self.longLine {
                guard let end = memchr(base + start, 0x0A, bytes.count - start) else { return true }
                let next = UnsafeRawPointer(end) - UnsafeRawPointer(base) + 1
                if next - start > Self.longLine { return true }
                start = next
            }
            return false
        }
    }

    private static let longLine = 100_000
    public static let largeText = 1_000_000

    public func withBytes<Result>(_ body: (UnsafeBufferPointer<UInt8>) throws -> Result) rethrows -> Result {
        try text.utf8.withContiguousStorageIfAvailable(body)! // Always available: see init.
    }

    public func string(in range: Range<Int>) -> String {
        withBytes { String(decoding: UnsafeBufferPointer(rebasing: $0[range]), as: UTF8.self) }
    }
}

extension String {
    /// Converts UTF-8 positions in this text.
    public func range(ofBytes range: Range<Int>) -> Range<String.Index> {
        utf8.index(utf8.startIndex, offsetBy: range.lowerBound)..<utf8.index(utf8.startIndex, offsetBy: range.upperBound)
    }
}
