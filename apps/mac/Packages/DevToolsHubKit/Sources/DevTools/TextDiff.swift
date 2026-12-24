import Foundation

public struct DiffOptions: Equatable, Sendable {
    public var ignoresWhitespace = false
    public var ignoresCase = false
    public init() {}
}

/// Part of a line, marked when it differs from the line beside it.
public struct DiffSpan: Equatable, Sendable {
    public let text: String
    public let isChanged: Bool
}

public struct DiffLine: Equatable, Sendable {
    public let number: Int
    public let spans: [DiffSpan]
}

/// A row in the side-by-side view. A side is nil when that text has no matching line.
public struct DiffRow: Equatable, Sendable {
    public let left: DiffLine?
    public let right: DiffLine?
    public let isSame: Bool
}

public enum DiffItem: Equatable, Sendable {
    case row(DiffRow)
    /// This many unchanged lines are hidden here.
    case skipped(Int)
}

public struct TextDiff: Equatable, Sendable {
    public let rows: [DiffRow]
    public let removed: Int
    public let added: Int

    /// Comparing needs many times the text's size in memory.
    public static let sizeLimit = 10_000_000

    public var isIdentical: Bool { removed == 0 && added == 0 }

    /// Stops early if the task is canceled, so ignore the result then.
    public init(_ left: String, _ right: String, options: DiffOptions = DiffOptions()) {
        let left = Self.lines(left), right = Self.lines(right)
        var ids: [String: Int] = [:]
        func identify(_ line: String) -> Int {
            var key = line
            if options.ignoresWhitespace { key = key.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            if options.ignoresCase { key = key.lowercased() }
            if let id = ids[key] { return id }
            ids[key] = ids.count
            return ids.count - 1
        }
        let matches = SequenceMatcher(left.map(identify), right.map(identify)).matches()

        var rows: [DiffRow] = []
        var removed = 0, added = 0, l = 0, r = 0
        for (nextLeft, nextRight) in matches + [(left.count, right.count)] {
            if Task.isCancelled { break }
            removed += nextLeft - l
            added += nextRight - r
            while l < nextLeft || r < nextRight, !Task.isCancelled {
                let old = l < nextLeft ? left[l] : nil
                let new = r < nextRight ? right[r] : nil
                var oldSpans = [DiffSpan(text: old ?? "", isChanged: false)]
                var newSpans = [DiffSpan(text: new ?? "", isChanged: false)]
                if let old, let new { (oldSpans, newSpans) = Self.compareWords(old, new) }
                rows.append(DiffRow(
                    left: old.map { _ in DiffLine(number: l + 1, spans: oldSpans) },
                    right: new.map { _ in DiffLine(number: r + 1, spans: newSpans) }, isSame: false))
                if old != nil { l += 1 }
                if new != nil { r += 1 }
            }
            if l < left.count, r < right.count {
                rows.append(DiffRow(
                    left: DiffLine(number: l + 1, spans: [DiffSpan(text: left[l], isChanged: false)]),
                    right: DiffLine(number: r + 1, spans: [DiffSpan(text: right[r], isChanged: false)]), isSame: true))
                l += 1
                r += 1
            }
        }
        self.rows = rows
        self.removed = removed
        self.added = added
    }

    /// The rows to show. With `context`, unchanged lines further than that from a change are hidden.
    public func items(context: Int? = nil, inline: Bool = false) -> [DiffItem] {
        var items: [DiffItem] = []
        var index = 0
        while index < rows.count {
            let same = rows[index].isSame
            let end = rows[index...].firstIndex { $0.isSame != same } ?? rows.count
            let run = rows[index..<end]
            if same {
                let head = index == 0 ? 0 : context ?? 0, tail = end == rows.count ? 0 : context ?? 0
                if context != nil, run.count > head + tail + 1 {
                    items += run.prefix(head).map(DiffItem.row)
                    items.append(.skipped(run.count - head - tail))
                    items += run.suffix(tail).map(DiffItem.row)
                } else {
                    items += run.map(DiffItem.row)
                }
            } else if inline {
                // Inline shows everything removed, then everything added.
                items += run.filter { $0.left != nil }.map { .row(DiffRow(left: $0.left, right: nil, isSame: false)) }
                items += run.filter { $0.right != nil }.map { .row(DiffRow(left: nil, right: $0.right, isSame: false)) }
            } else {
                items += run.map(DiffItem.row)
            }
            index = end
        }
        return items
    }

    private static func lines(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        return text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    }

    private static func compareWords(_ old: String, _ new: String) -> ([DiffSpan], [DiffSpan]) {
        let plain = ([DiffSpan(text: old, isChanged: false)], [DiffSpan(text: new, isChanged: false)])
        // Checked first, because splitting a line of several MB takes a long time.
        guard old.utf8.count <= 20_000, new.utf8.count <= 20_000 else { return plain }
        let a = words(old), b = words(new)
        guard a.count <= 1000, b.count <= 1000 else { return plain }
        let matches = SequenceMatcher(a, b).matches()
        // Marking nearly the whole line is just noise.
        let shared = matches.reduce(0) { $0 + (a[$1.0].allSatisfy(\.isWhitespace) ? 0 : a[$1.0].count) }
        guard shared * 10 >= max(old.count, new.count) * 3 else { return plain }
        return (spans(a, same: Set(matches.map(\.0))), spans(b, same: Set(matches.map(\.1))))
    }

    private static func spans(_ words: [String], same: Set<Int>) -> [DiffSpan] {
        var result: [DiffSpan] = []
        for (index, word) in words.enumerated() {
            let isChanged = !same.contains(index)
            if let last = result.last, last.isChanged == isChanged {
                result[result.count - 1] = DiffSpan(text: last.text + word, isChanged: isChanged)
            } else {
                result.append(DiffSpan(text: word, isChanged: isChanged))
            }
        }
        return result
    }

    /// Words, runs of spaces, and single punctuation marks.
    private static func words(_ line: String) -> [String] {
        func kind(_ character: Character) -> Int {
            character.isLetter || character.isNumber || character == "_" ? 0 : character.isWhitespace ? 1 : 2
        }
        var result: [String] = []
        var previous = 2
        for character in line {
            let current = kind(character)
            if current == previous, current != 2 {
                result[result.count - 1].append(character)
            } else {
                result.append(String(character))
            }
            previous = current
        }
        return result
    }
}

/// Finds what two lists share, in order. Lines that appear once in both are matched first, which
/// keeps results readable and large files fast.
struct SequenceMatcher<Element: Hashable> {
    private let a: [Element]
    private let b: [Element]
    private static var exactLimit: Int { 4_000_000 }

    init(_ a: [Element], _ b: [Element]) {
        self.a = a
        self.b = b
    }

    func matches() -> [(Int, Int)] {
        var result: [(Int, Int)] = []
        var pending = [(a.indices, b.indices)] // A stack, so the first section is last.
        while let (left, right) = pending.popLast(), !Task.isCancelled {
            var l = left, r = right
            while let x = l.first, let y = r.first, a[x] == b[y] {
                result.append((x, y))
                l = l.dropFirst()
                r = r.dropFirst()
            }
            while let x = l.last, let y = r.last, a[x] == b[y] {
                result.append((x, y))
                l = l.dropLast()
                r = r.dropLast()
            }
            guard !l.isEmpty, !r.isEmpty else { continue }
            let anchors = uniqueMatches(l, r)
            if anchors.isEmpty {
                if l.count * r.count <= Self.exactLimit { result += exactMatches(l, r) }
                continue
            }
            result += anchors
            var startLeft = l.lowerBound, startRight = r.lowerBound
            for (x, y) in anchors + [(l.upperBound, r.upperBound)] {
                pending.append((startLeft..<x, startRight..<y))
                startLeft = x + 1
                startRight = y + 1
            }
        }
        return result.sorted { $0.0 < $1.0 }
    }

    private func uniqueMatches(_ l: Range<Int>, _ r: Range<Int>) -> [(Int, Int)] {
        func positions(_ list: [Element], _ range: Range<Int>) -> [Element: Int] {
            var found: [Element: Int] = [:]
            for index in range { found[list[index]] = found[list[index]] == nil ? index : -1 }
            return found.filter { $0.value >= 0 }
        }
        let inRight = positions(b, r)
        let pairs = positions(a, l).compactMap { item, x in inRight[item].map { (x, $0) } }.sorted { $0.0 < $1.0 }
        // Keep the longest set of pairs that is in order on both sides.
        var tops: [Int] = []
        var previous = [Int?](repeating: nil, count: pairs.count)
        for index in pairs.indices {
            var low = 0, high = tops.count
            while low < high {
                let middle = (low + high) / 2
                if pairs[tops[middle]].1 < pairs[index].1 { low = middle + 1 } else { high = middle }
            }
            previous[index] = low > 0 ? tops[low - 1] : nil
            if low == tops.count { tops.append(index) } else { tops[low] = index }
        }
        var result: [(Int, Int)] = []
        var next = tops.last
        while let index = next {
            result.append(pairs[index])
            next = previous[index]
        }
        return result.reversed()
    }

    private func exactMatches(_ l: Range<Int>, _ r: Range<Int>) -> [(Int, Int)] {
        let difference = b[r].difference(from: a[l])
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        return Array(zip(
            (0..<l.count).filter { !removed.contains($0) }.map { $0 + l.lowerBound },
            (0..<r.count).filter { !inserted.contains($0) }.map { $0 + r.lowerBound }))
    }
}
