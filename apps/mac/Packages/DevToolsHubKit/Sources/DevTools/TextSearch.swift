import Foundation

/// Finds text in very large text. Upper and lower case match for A to Z; other characters must be the same.
///
/// Remembers only the total and where a match is about every 64 KB, and finds the others when asked.
public struct TextSearch: Sendable {
    public struct Match: Equatable, Sendable {
        /// Counted from 0.
        public let number: Int
        public let range: Range<Int>
    }

    private struct Mark { let number: Int, offset: Int }
    private static let markDistance = 1 << 16

    public let source: TextBytes
    public let query: String
    public private(set) var count = 0
    private var marks: [Mark] = []
    private let pattern: [UInt8]

    /// Reads the whole text, so call it away from the main thread.
    public init(_ query: String, in source: TextBytes) throws {
        self.source = source
        self.query = query
        pattern = Self.pattern(query)
        let pattern = pattern
        (count, marks) = try source.withBytes { bytes in
            var count = 0
            var marks: [Mark] = []
            var pieceStart = 0
            while pieceStart < bytes.count {
                try Task.checkCancellation()
                var offset = pieceStart
                let pieceEnd = min(bytes.count, pieceStart + 1 << 20)
                while let found = Self.next(bytes, pattern, from: offset, startingBefore: pieceEnd) {
                    if marks.isEmpty || found - marks[marks.count - 1].offset >= Self.markDistance {
                        marks.append(Mark(number: count, offset: found))
                    }
                    count += 1
                    offset = found + pattern.count
                }
                pieceStart = max(pieceEnd, offset)
            }
            return (count, marks)
        }
    }

    public func match(_ number: Int) -> Match? {
        guard number >= 0, number < count else { return nil }
        return walk(from: lastMark { $0.number <= number }) { $0.number == number }
    }

    /// The first match at or after a position, or the first of all if there are none after it.
    public func match(from position: Int) -> Match? {
        guard count > 0 else { return nil }
        return walk(from: lastMark { $0.offset <= position }) { $0.range.lowerBound >= position } ?? match(0)
    }

    private func walk(from mark: Mark, until isWanted: (Match) -> Bool) -> Match? {
        source.withBytes { bytes in
            var number = mark.number
            var offset = mark.offset
            while let found = Self.next(bytes, pattern, from: offset, startingBefore: bytes.count) {
                let match = Match(number: number, range: found..<found + pattern.count)
                if isWanted(match) { return match }
                number += 1
                offset = match.range.upperBound
            }
            return nil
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

    /// Matches that touch part of a text, for highlighting what's on screen.
    public static func ranges(of query: String, in source: TextBytes, touching range: Range<Int>, limit: Int = 2000) -> [Range<Int>] {
        let pattern = pattern(query)
        guard !pattern.isEmpty else { return [] }
        return source.withBytes { bytes in
            var result: [Range<Int>] = []
            var offset = max(0, range.lowerBound - pattern.count + 1)
            while result.count < limit, let found = next(bytes, pattern, from: offset, startingBefore: min(range.upperBound, bytes.count)) {
                result.append(found..<found + pattern.count)
                offset = found + pattern.count
            }
            return result
        }
    }

    private static func pattern(_ query: String) -> [UInt8] { query.utf8.map(lowercase) }

    @inline(__always)
    private static func lowercase(_ byte: UInt8) -> UInt8 { byte &- 0x41 < 26 ? byte | 0x20 : byte }

    @inline(__always)
    private static func next(
        _ bytes: UnsafeBufferPointer<UInt8>, _ pattern: [UInt8], from start: Int, startingBefore limit: Int
    ) -> Int? {
        guard let first = pattern.first else { return nil }
        let last = min(limit, bytes.count - pattern.count + 1)
        var index = start
        while index < last {
            if lowercase(bytes[index]) == first {
                var length = 1
                while length < pattern.count, lowercase(bytes[index + length]) == pattern[length] { length += 1 }
                if length == pattern.count { return index }
            }
            index += 1
        }
        return nil
    }
}
